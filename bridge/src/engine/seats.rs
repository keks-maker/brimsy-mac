//! Jede laufende Sitzung eines Helfers hat ihren Platz, und mit ihm ihre Figur
//! und ihren Namen: das rechnet `core` (`seats.rs`), geführt in `st.seats`, wo
//! es auch die Seiten der Vorlage lesen. Hier steht, was der Mac dazu weiß:
//! eine Sitzung bleibt, solange ihr Programm läuft; dafür steht sie auch in
//! `sessions.json` (Ordner und Platz, nie Inhalte oder Titel).

use crate::clock;
use crate::events::AppEvent;
use crate::helper::{Mark, Origin, Pane};
use crate::proc::Proc;
use notchi_core::agent_hooks::Helper;
use crate::gfx::{TextStyle, Weight};
use crate::state::AppState;
use crate::ui::{wid, wid_n, PillStyle, Ui};
use crate::icons::Icon;
use crate::pages::agents::AgentsUi;
use notchi_core::agent::{hash, Act, Agents, Signal, Who};
use notchi_core::seats::Seats as Places;
use notchi_core::geom::{palette, Point, Rect};
use notchi_core::i18n::percent;
use notchi_core::mascot::Pose;
use notchi_core::settings::{AgentMascot, AgentSettings, MascotLook};
use notchi_core::t;
use notchi_core::usage::{claude_turn, codex_turn, Context, Tally, Usage};
use notchi_core::seats::SessionNames;
use std::collections::HashMap;
use std::io::{BufRead, BufReader};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

/// Wie lange eine stumme Sitzung zählt (`LOST_S` in `notchi_core::agent`).
const LOST_S: f64 = 20.0 * 60.0;
const MAX: usize = 32;
/// Nur bei diesen hat jede Sitzung ihr eigenes Programm, das den Hook selbst
/// startet. Editoren (Cursor, Antigravity, Hermes) führen viele Gespräche in
/// einem Prozess, eigene Helfer melden sich aus kurzlebigen Skripten.
fn own_program(who: Who) -> bool {
    matches!(who, Who::Built(Helper::Claude | Helper::Codex | Helper::Qwen | Helper::Junie | Helper::Droid))
}

/// So weit zurück gilt ein Stempel als vertauscht angekommen (ms); mehr kann
/// nur eine verstellte Uhr sein.
const STALE_MS: u64 = 60_000;

#[derive(Clone, Debug)]
pub struct Seat {
    pub session: u64,
    pub who: Who,
    /// Platz laut `core`, hier gespiegelt.
    pub slot: usize,
    /// Der Platz, den sie haben soll, wenn sie neu zu `core` kommt (nach einem
    /// Neustart oder als Nachfolgerin im selben Programm).
    want: Option<usize>,
    pub folder: String,
    last: f64,
    /// Beendet: der Platz ist frei; kommt die Sitzung wieder und er ist es
    /// noch (ein Abbruch meldet sich wie ein Ende), bekommt sie ihn zurück.
    gone: bool,
    /// Was sie tut; `None`: sie ruht (fertig oder unterbrochen).
    pub act: Option<Act>,
    /// Unteragenten arbeiten nach dem `Stop` noch.
    background: bool,
    /// Wann der letzte Schritt ausging (ms), 0 unbekannt.
    at: u64,
    /// Nach einem Neustart gilt „arbeitet“ ohne neuen Schritt nur so lange.
    lapses: Option<f64>,
    /// Ihr Programm, solange es läuft.
    pub proc: Option<Proc>,
    /// Das Rex-Terminal, in dem sie läuft.
    pub pane: Option<Pane>,
    /// Die Prozesse vom Helfer aufwärts, für „zum Fenster“.
    pub chain: Vec<Proc>,
    /// Sein Gespräch in der App des Helfers, wenn es eines gibt (`talk`).
    pub talk: String,
}

#[derive(Default)]
pub struct Seats {
    list: Vec<Seat>,
    /// Die Sitzung der gezeigten Meldung.
    pub peek: Option<u64>,
    pub contexts: Vec<(u64, Context)>,
    /// Die auf der Agenten-Seite aufgeschlagene Sitzung.
    pub detail: Option<u64>,
    pub page: usize,
    /// Wann der Kontext zuletzt gelesen wurde.
    pub asked: Option<f64>,
    /// Je Sitzung der Zustand, wie ihn die Vorlage je Helfer führt.
    states: Vec<(u64, Who, Agents)>,
    /// Heute und in fünf Stunden verbrauchte Tokens der aufgeschlagenen Sitzung.
    pub tokens: Option<(u64, u64, u64)>,
    /// Die Seite der aufgeschlagenen Sitzung.
    ui: (u64, AgentsUi),
    /// Wie sich jeder Helfer gemeldet hat, für die Schritte an `core`.
    said: Vec<(Who, String)>,
}

impl Seats {
    /// Ein Schritt. `None`: er ändert nichts (auch nicht für die Vorlage).
    /// Sonst die Sitzungen, die diese im selben Programm oder Block ablöst.
    pub fn on(&mut self, s: &Signal, from: &Origin, now_ui: f64, cfg: &AgentSettings) -> Option<Vec<(u64, Who)>> {
        let now = clock::mono();
        let who = Who::of(&s.who);
        let proc = from.proc.filter(|p| own_program(who) && p.alive());
        let at = self.list.iter().position(|x| x.session == s.session && x.who == who);
        let resting = from.mark == Mark::Idle || from.mark == Mark::Halt;
        // Vertauscht angekommen: älter als das zuletzt Verarbeitete dieser
        // Sitzung oder ihres Programms (verspätetes Ende, alte Frage).
        let newest = self.list.iter()
            .filter(|x| x.who == who && (x.session == s.session || proc.is_some() && x.proc == proc))
            .map(|x| x.at)
            .max();
        if s.at > 0 && newest.is_some_and(|n| (1..STALE_MS).contains(&n.saturating_sub(s.at))) {
            return None;
        }
        if let Some(x) = at.map(|i| &self.list[i]).filter(|x| !x.gone) {
            // Sie fragt oder ihre Unteragenten arbeiten: nur still ist sie nicht fertig.
            let busy = x.act == Some(Act::Wait) || x.background;
            if from.mark == Mark::Idle && busy {
                return None;
            }
        }
        self.note_name(who, &s.who);
        self.follow(s, who, now_ui, cfg);
        // Ein ruhender Schritt ohne bekanntes Programm beendet sie wie bisher.
        let keeps = resting && (proc.is_some() || at.is_some_and(|i| self.list[i].proc.is_some()));
        if s.act == Act::Gone && !keeps {
            if let Some(i) = at {
                self.end(i, now);
            }
            return Some(Vec::new());
        }
        // Verstummt: ihr Platz gilt nicht mehr als belegt.
        let silent = |x: &Seat| x.proc.is_none() && now - x.last >= LOST_S;
        let mut replaced = Vec::new();
        let i = match at {
            Some(i) => {
                self.list[i].gone = false;
                i
            }
            None => {
                let seat = |want| Seat { session: s.session, who, slot: 0, want, folder: String::new(), last: now,
                    gone: false, act: None, background: false, at: 0, lapses: None, proc: None, pane: None,
                    chain: Vec::new(), talk: String::new() };
                match self.former(who, proc, from.rex.as_ref()) {
                    // `/clear`, `resume`, neu im selben Block: an ihre Stelle.
                    Some(i) => {
                        replaced.push((self.list[i].session, self.list[i].who));
                        self.list[i] = seat(Some(self.list[i].slot));
                        i
                    }
                    None => {
                        if self.list.len() >= MAX {
                            let key = |x: &Seat| (!x.gone && !silent(x), x.last);
                            let oldest = (0..self.list.len()).min_by(|a, b| {
                                let (a, b) = (key(&self.list[*a]), key(&self.list[*b]));
                                a.0.cmp(&b.0).then(a.1.total_cmp(&b.1))
                            });
                            self.list.remove(oldest.unwrap_or(0));
                        }
                        self.list.push(seat(None));
                        self.list.len() - 1
                    }
                }
            }
        };
        // Je Programm höchstens eine Sitzung: die zuletzt gemeldete.
        if proc.is_some() {
            for j in 0..self.list.len() {
                let x = &self.list[j];
                if j != i && !x.gone && x.proc == proc {
                    replaced.push((x.session, x.who));
                    self.end(j, now);
                }
            }
        }
        let seat = &mut self.list[i];
        seat.last = now;
        seat.lapses = None;
        seat.act = is_work(s.act).then_some(s.act);
        seat.background = from.mark == Mark::Background || seat.background && is_work(s.act) && s.act != Act::Wait && !s.asked;
        if s.at > 0 {
            seat.at = s.at;
        }
        if proc.is_some() {
            seat.proc = proc;
        }
        if !from.chain.is_empty() {
            seat.chain.clone_from(&from.chain);
        }
        if !s.talk.is_empty() {
            seat.talk.clone_from(&s.talk);
        }
        if !s.folder.is_empty() {
            seat.folder.clone_from(&s.folder);
        }
        for (id, w) in &replaced {
            self.states.retain(|(i, x, _)| i != id || x != w);
        }
        Some(replaced)
    }

    fn note_name(&mut self, who: Who, name: &str) {
        self.said.retain(|(w, _)| *w != who);
        self.said.push((who, name.to_string()));
    }

    pub(super) fn name_of(&self, who: Who) -> Option<&str> {
        self.said.iter().find(|(w, _)| *w == who).map(|(_, n)| n.as_str())
    }

    /// Gleicht `places` (die Sitzungen nach `core`) mit den laufenden ab und
    /// übernimmt von dort die Plätze. Jeder Aufruf hält sie dort wach, auch die
    /// lange stillen, deren Programm läuft.
    pub fn sync(&mut self, places: &mut Places) {
        let now = clock::mono();
        let live: Vec<(u64, Who)> = self.live().map(|x| (x.session, x.who)).collect();
        let over: Vec<(u64, Who)> = places.live(now).map(|x| (x.session, x.who))
            .filter(|x| !live.contains(x))
            .collect();
        for (session, who) in over {
            if let Some(name) = self.name_of(who) {
                places.on(&step(name, session, Act::Gone, ""), now);
            }
        }
        for i in 0..self.list.len() {
            let x = &self.list[i];
            let (session, who) = (x.session, x.who);
            if !live.contains(&(session, who)) {
                continue;
            }
            let Some(name) = self.name_of(who).map(str::to_string) else { continue };
            // `core` gibt den niedrigsten freien Platz: die darunter füllen
            // Platzhalter, die gleich wieder gehen.
            let mut fill = Vec::new();
            if let Some(want) = self.list[i].want.take() {
                for n in 0..want {
                    let dummy = hash(&format!("platz/{session}/{n}"));
                    places.on(&step(&name, dummy, Act::Think, ""), now);
                    fill.push(dummy);
                    if places.slot(dummy, who) >= want {
                        break;
                    }
                }
                if let Some(last) = fill.pop_if(|d| places.slot(*d, who) >= want) {
                    places.on(&step(&name, last, Act::Gone, ""), now);
                }
            }
            places.on(&step(&name, session, Act::Think, &self.list[i].folder), now);
            for dummy in fill {
                places.on(&step(&name, dummy, Act::Gone, ""), now);
            }
            self.list[i].slot = places.slot(session, who);
        }
    }

    /// Die Sitzung, die eine neue ablöst: bei Claude die im selben Programm;
    /// sonst eine ruhende ohne bekanntes Programm im selben Block.
    fn former(&self, who: Who, proc: Option<Proc>, pane: Option<&Pane>) -> Option<usize> {
        let claude = who == Who::Built(Helper::Claude);
        let block = |x: &Seat| {
            pane.is_some_and(|p| x.pane.as_ref().is_some_and(|q| q.block == p.block && q.server == p.server))
        };
        self.list.iter().position(|x| {
            !x.gone && x.who == who && (claude && proc.is_some() && x.proc == proc || x.proc.is_none() && x.act.is_none() && block(x))
        })
    }

    fn end(&mut self, i: usize, now: f64) {
        let x = &mut self.list[i];
        (x.gone, x.last, x.proc, x.act) = (true, now, None, None);
    }

    /// Beendet die Sitzungen, deren Programm `over` ist.
    pub fn bury(&mut self, over: impl Fn(Proc) -> bool) -> Vec<(u64, Who)> {
        let now = clock::mono();
        let mut out = Vec::new();
        for i in 0..self.list.len() {
            let x = &self.list[i];
            if !x.gone && x.proc.is_some_and(&over) {
                out.push((x.session, x.who));
                self.end(i, now);
            }
        }
        out
    }

    /// Die Programme, auf deren Ende zu warten ist.
    pub fn procs(&self) -> impl Iterator<Item = Proc> + '_ {
        self.list.iter().filter(|x| !x.gone).filter_map(|x| x.proc)
    }

    /// Was eine Sitzung ohne neue Schritte noch tut.
    pub fn working(seat: &Seat) -> Option<Act> {
        let lapsed = seat.lapses.is_some_and(|t| clock::mono() >= t);
        seat.act.filter(|a| !lapsed || *a == Act::Wait)
    }

    /// Ruht sie, obwohl ihr Programm läuft.
    pub fn rests(seat: &Seat) -> bool {
        seat.proc.is_some() && Self::working(seat).is_none()
    }

    /// Was über einen Neustart hinaus bleibt: nur Sitzungen mit bekanntem
    /// Programm.
    pub fn saved(&self) -> String {
        let kept = self.live().filter_map(|x| {
            let Who::Built(h) = x.who else { return None };
            let proc = x.proc?;
            // Vor dem Programm stehen nur die Shells dieses einen Hooks: nach
            // einem Neustart sind sie beendet, hier änderten sie jedes Mal die Datei.
            let from = x.chain.iter().position(|p| *p == proc).unwrap_or(0);
            Some(Saved { session: x.session, helper: h.id().to_string(), slot: x.slot, folder: x.folder.clone(),
                act: x.act, background: x.background, proc, rex: x.pane.clone(), chain: x.chain[from..].to_vec(),
                talk: x.talk.clone() })
        });
        serde_json::to_string(&SavedFile { sessions: kept.collect() }).unwrap_or_default()
    }

    /// Holt zurück, was noch läuft; alles Unlesbare gilt als nichts.
    pub fn restore(&mut self, json: &[u8]) {
        let now = clock::mono();
        let Ok(file) = serde_json::from_slice::<SavedFile>(json) else { return };
        for x in file.sessions.into_iter().take(MAX) {
            let Some(h) = Helper::of(&x.helper).filter(|h| own_program(Who::Built(*h))) else { continue };
            if !x.proc.alive() || self.list.iter().any(|y| y.session == x.session) {
                continue;
            }
            // Ein Programm, eine Sitzung (ältere Dateien führen zwei): die
            // arbeitende, sonst die erste.
            if let Some(i) = self.list.iter().position(|y| y.proc == Some(x.proc)) {
                if self.list[i].act.is_some() || !x.act.is_some_and(is_work) {
                    continue;
                }
                self.list.remove(i);
            }
            self.note_name(Who::Built(h), h.id());
            self.list.push(Seat {
                session: x.session,
                who: Who::Built(h),
                slot: x.slot.min(MAX),
                want: Some(x.slot.min(MAX)),
                folder: x.folder.chars().filter(|c| !c.is_control()).take(40).collect(),
                last: now,
                gone: false,
                act: x.act.filter(|a| is_work(*a)),
                background: x.background,
                at: 0,
                lapses: Some(now + LOST_S),
                proc: Some(x.proc),
                pane: x.rex.filter(Pane::valid),
                chain: x.chain.into_iter().filter(|p| p.pid > 1).take(crate::proc::CHAIN_MAX).collect(),
                talk: notchi_core::agent::talk_id(Who::Built(h), &x.talk),
            });
        }
    }

    /// Die Sitzung läuft in diesem Block; eine frühere dort hat ihn verlassen.
    pub fn place(&mut self, session: u64, pane: &Pane) {
        if !self.list.iter().any(|x| x.session == session && !x.gone) {
            return;
        }
        for x in &mut self.list {
            if x.session == session {
                x.pane = Some(pane.clone());
            } else if x.pane.as_ref().is_some_and(|p| p.block == pane.block) {
                x.pane = None;
            }
        }
    }

    /// Beginn des Programms `pid`, in dem `session` läuft.
    pub fn start_of(&self, session: u64, pid: Option<i32>) -> Option<u64> {
        self.of(session)?.proc.filter(|p| Some(p.pid) == pid).map(|p| p.start)
    }

    /// Das Terminal der laufenden Sitzung `session`.
    pub fn pane_of(&self, session: u64) -> Option<&Pane> {
        self.live().find(|x| x.session == session)?.pane.as_ref()
    }

    pub fn unplace(&mut self, session: u64) {
        for x in self.list.iter_mut().filter(|x| x.session == session) {
            x.pane = None;
        }
    }

    fn follow(&mut self, s: &Signal, who: Who, now: f64, cfg: &AgentSettings) {
        let i = match self.states.iter().position(|(id, w, _)| *id == s.session && *w == who) {
            Some(i) => i,
            None => {
                if self.states.len() >= MAX {
                    self.states.remove(0);
                }
                self.states.push((s.session, who, Agents::default()));
                self.states.len() - 1
            }
        };
        self.states[i].2.on(s, now, cfg);
    }

    /// Alle bekannten, auch beendete, deren Figur noch abgehen kann.
    pub fn all(&self) -> impl Iterator<Item = &Seat> {
        self.list.iter()
    }

    pub fn forget(&mut self, who: Who) {
        self.list.retain(|x| x.who != who);
        self.states.retain(|(_, w, _)| *w != who);
    }

    /// Die laufenden Sitzungen in der Reihenfolge ihres Beginns.
    pub fn live(&self) -> impl Iterator<Item = &Seat> {
        let now = clock::mono();
        self.list.iter().filter(move |x| !x.gone && (x.proc.is_some() || now - x.last < LOST_S))
    }

    pub fn of(&self, session: u64) -> Option<&Seat> {
        self.list.iter().find(|x| x.session == session)
    }

    /// Die zuletzt bewegte Sitzung von `who`.
    pub fn latest(&self, who: Who, among: impl Fn(u64) -> bool) -> Option<&Seat> {
        self.live().filter(|x| x.who == who && among(x.session)).max_by(|a, b| a.last.total_cmp(&b.last))
    }

    /// Unter diesem Namen läuft die Figur einer Sitzung durch Notch und
    /// Besuche.
    pub fn code(session: u64) -> Who {
        Who::Own(hash(&format!("seat/{session}")))
    }

    pub fn by_code(&self, who: Who) -> Option<&Seat> {
        matches!(who, Who::Own(_)).then(|| self.list.iter().find(|x| Self::code(x.session) == who))?
    }

    pub fn is_done(seat: &Seat) -> bool {
        seat.act.is_none()
    }
}

#[derive(serde::Serialize, serde::Deserialize)]
struct Saved {
    session: u64,
    helper: String,
    slot: usize,
    folder: String,
    act: Option<Act>,
    #[serde(default)]
    background: bool,
    proc: Proc,
    rex: Option<Pane>,
    #[serde(default)]
    chain: Vec<Proc>,
    #[serde(default)]
    talk: String,
}

#[derive(serde::Serialize, serde::Deserialize)]
struct SavedFile {
    sessions: Vec<Saved>,
}

/// Ein Schritt, wie `core` ihn für Platz und Name braucht.
fn step(who: &str, session: u64, act: Act, folder: &str) -> Signal {
    Signal { who: who.to_string(), session, act, folder: folder.to_string(), at: 0, asked: false, window: 0,
        progress: None, detail: None, talk: String::new() }
}

fn is_work(a: Act) -> bool {
    !matches!(a, Act::Done | Act::Fail | Act::Gone)
}

/// Gibt `who` für `f` die Figur `look`, für die Dateien der Vorlage, die sie in
/// den Einstellungen nachschlagen.
pub fn with_look<R>(st: &mut AppState, who: Who, look: MascotLook, f: impl FnOnce(&mut AppState) -> R) -> R {
    let own = Some(AgentMascot { on: true, look });
    match who {
        Who::Built(h) => {
            let before = std::mem::replace(st.settings.agent_mascots.at(h), own);
            let r = f(st);
            *st.settings.agent_mascots.at(h) = before;
            r
        }
        Who::Own(_) => match st.settings.custom_helpers.iter().position(|c| c.who() == who) {
            Some(i) => {
                let before = std::mem::replace(&mut st.settings.custom_helpers[i].mascot, own);
                let r = f(st);
                st.settings.custom_helpers[i].mascot = before;
                r
            }
            None => f(st),
        },
    }
}

// ---- Eine Sitzung für sich ----

/// Was die Seite der Vorlage zeigen soll, solange eine Karte aufgeschlagen ist.
pub struct Detail {
    session: u64,
    who: Who,
    said: String,
    folder: String,
    /// Ihr Name, wenn er gesagt wird.
    name: Option<String>,
    look: MascotLook,
    state: Agents,
    usage: Option<Usage>,
    ui: AgentsUi,
}

impl Seats {
    /// `account`: was die Vorlage über das Konto des Helfers weiß (Limits);
    /// Kontext, Tokens und Ordner kommen von der Sitzung.
    pub fn open_detail(&mut self, session: u64, look: MascotLook, name: Option<String>, account: &[(Helper, Usage)]) -> Option<Detail> {
        let seat = self.of(session)?;
        let (who, folder) = (seat.who, seat.folder.clone());
        let tokens = self.tokens.filter(|t| t.0 == session);
        let usage = match (who, tokens) {
            (Who::Built(h), Some((_, today, recent))) => {
                let mut u = account.iter().find(|(k, _)| *k == h).map(|(_, u)| u.clone()).unwrap_or_default();
                u.context = self.contexts.iter().find(|(id, _)| *id == session).map(|(_, c)| *c);
                (u.today, u.recent, u.folder, u.at) = (today, recent, folder, 0);
                Some(u)
            }
            _ => None,
        };
        let state = match self.states.iter().position(|(id, w, _)| *id == session && *w == who) {
            Some(i) => self.states.swap_remove(i).2,
            None => Agents::default(),
        };
        let (shown, ui) = std::mem::take(&mut self.ui);
        let ui = if shown == session { ui } else { AgentsUi::default() };
        let said = self.name_of(who)?.to_string();
        let folder = self.of(session)?.folder.clone();
        Some(Detail { session, who, said, folder, name, look, state, usage, ui })
    }

    pub fn close_detail(&mut self, d: Detail) {
        self.states.push((d.session, d.who, d.state));
        self.ui = (d.session, d.ui);
    }
}

/// Zeichnet `f` (die Agenten-Seite) so, als liefe nur diese Sitzung: dann zeigt
/// die Vorlage von selbst deren Einzelansicht.
pub fn with_session(st: &mut AppState, d: &mut Detail, f: impl FnOnce(&mut AppState)) {
    let links = std::mem::take(&mut st.settings.agent_links);
    let own: Vec<bool> = st.settings.custom_helpers.iter().map(|c| c.on).collect();
    for c in &mut st.settings.custom_helpers {
        c.on = c.who() == d.who;
    }
    if let Who::Built(h) = d.who {
        *st.settings.agent_links.at(h) = true;
    }
    let account = match (d.who, &d.usage) {
        (Who::Built(h), Some(u)) => vec![(h, u.clone())],
        _ => Vec::new(),
    };
    let account = std::mem::replace(&mut st.usage, account);
    // Nur diese, mit ihrem Namen an der Stelle des Ordners.
    let mut one = Places::default();
    let folder = d.name.as_deref().unwrap_or(&d.folder);
    one.on(&step(&d.said, d.session, Act::Think, folder), clock::mono());
    let places = std::mem::replace(&mut st.seats, one);
    let names = st.settings.agent_sessions.names;
    st.settings.agent_sessions.names = if d.name.is_some() { SessionNames::Always } else { SessionNames::Never };
    std::mem::swap(&mut st.agents, &mut d.state);
    std::mem::swap(&mut st.ui.agents, &mut d.ui);
    with_look(st, d.who, d.look.clone(), f);
    std::mem::swap(&mut st.ui.agents, &mut d.ui);
    std::mem::swap(&mut st.agents, &mut d.state);
    st.usage = account;
    st.seats = places;
    st.settings.agent_sessions.names = names;
    st.settings.agent_links = links;
    for (c, on) in st.settings.custom_helpers.iter_mut().zip(own) {
        c.on = on;
    }
}

// ---- Tokens der aufgeschlagenen Sitzung ----

/// Fünf Stunden, wie im Original.
const RECENT_S: i64 = 5 * 3600;

/// Bis wohin die Protokolle der aufgeschlagenen Sitzung gelesen sind.
#[derive(Default)]
pub struct Count {
    key: (u64, i64),
    read: HashMap<PathBuf, u64>,
    tally: Tally,
}

/// Das eigene Protokoll und die der Unteragenten im Ordner der Sitzung.
fn belongs(path: &Path, session: u64) -> bool {
    let folder = |p: &Path| p.file_name().and_then(|s| s.to_str()).is_some_and(|s| hash(s) == session);
    sessions_of(path).contains(&session) || path.ancestors().skip(1).any(folder)
}

impl Count {
    /// Heute und in den letzten fünf Stunden verbraucht; liest nur, was seit
    /// dem letzten Mal dazukam.
    pub fn update(&mut self, roots: &[PathBuf], session: u64, midnight: i64, now: i64) -> (u64, u64) {
        if self.key != (session, midnight) {
            *self = Count { key: (session, midnight), ..Count::default() };
        }
        let mut all = Vec::new();
        for r in roots {
            files(r, 4, &mut all);
        }
        for path in all.into_iter().filter(|p| belongs(p, session)) {
            let pos = self.read.entry(path.clone()).or_default();
            let Ok(mut file) = std::fs::File::open(&path) else { continue };
            if file.seek(SeekFrom::Start(*pos)).is_err() {
                continue;
            }
            let mut r = BufReader::new(file);
            let mut line = Vec::new();
            loop {
                line.clear();
                match r.read_until(b'\n', &mut line) {
                    // Ohne Ende wird noch geschrieben: beim nächsten Mal.
                    Ok(n) if n > 0 && line.ends_with(b"\n") => *pos += n as u64,
                    _ => break,
                }
                let text = String::from_utf8_lossy(&line);
                if let Some(t) = claude_turn(&text).or_else(|| codex_turn(&text, session)) {
                    if t.at >= midnight.min(now - RECENT_S) {
                        self.tally.add(&t);
                    }
                }
            }
        }
        (self.tally.since(midnight), self.tally.since(now - RECENT_S))
    }
}

// ---- Kontext je Sitzung ----

/// So viel vom Ende eines Protokolls reicht für den letzten Stand.
const TAIL: u64 = 512 * 1024;

fn files(dir: &Path, depth: usize, out: &mut Vec<PathBuf>) {
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let path = e.path();
        if path.is_dir() && depth > 0 {
            files(&path, depth - 1, out);
        } else if path.extension().is_some_and(|x| x == "jsonl") && out.len() < 4000 {
            out.push(path);
        }
    }
}

/// Die Sitzung eines Protokolls: Claude nennt die Datei nach ihr, Codex hängt
/// sie an den Namen.
fn sessions_of(path: &Path) -> [u64; 2] {
    let stem = path.file_stem().and_then(|s| s.to_str()).unwrap_or("");
    let tail = stem.len().checked_sub(36).and_then(|i| stem.get(i..)).unwrap_or(stem);
    [hash(stem), hash(tail)]
}

fn context_in(path: &Path, session: u64) -> Option<Context> {
    let mut file = std::fs::File::open(path).ok()?;
    let len = file.metadata().ok()?.len();
    file.seek(SeekFrom::Start(len.saturating_sub(TAIL))).ok()?;
    let mut bytes = Vec::new();
    file.take(TAIL).read_to_end(&mut bytes).ok()?;
    let text = String::from_utf8_lossy(&bytes);
    text.lines().rev().find_map(|l| claude_turn(l).or_else(|| codex_turn(l, session)).and_then(|t| t.context))
}

/// Der Füllstand jeder der `sessions`, aus den Protokollen unter `roots`.
pub fn contexts(roots: &[PathBuf], sessions: &[u64]) -> Vec<(u64, Context)> {
    let mut all = Vec::new();
    for r in roots {
        files(r, 4, &mut all);
    }
    let found = |s: &u64| {
        let path = all.iter().find(|p| sessions_of(p).contains(s))?;
        Some((*s, context_in(path, *s)?))
    };
    sessions.iter().filter_map(found).collect()
}

impl crate::engine::Engine {
    /// Liest nebenher den Kontext der laufenden Sitzungen.
    pub(super) fn read_contexts(&mut self) {
        let sessions: Vec<u64> = self.seats.live().map(|s| s.session).collect();
        if sessions.is_empty() || (sessions.len() < 2 && !self.has_terminals()) {
            return;
        }
        let roots: Vec<PathBuf> = [(Helper::Claude, "projects"), (Helper::Codex, "sessions")]
            .into_iter()
            .filter_map(|(h, sub)| crate::link::folder(h).map(|f| f.join(sub)))
            .collect();
        let sink = self.sink();
        let detail = self.seats.detail;
        let t = &self.st.local;
        let now = clock::unix_now();
        let midnight = now - (i64::from(t.hour) * 3600 + i64::from(t.minute) * 60 + i64::from(t.second));
        std::thread::spawn(move || {
            sink.send(AppEvent::SessionContext(contexts(&roots, &sessions)));
            if let Some(s) = detail {
                static COUNT: std::sync::LazyLock<std::sync::Mutex<Count>> = std::sync::LazyLock::new(Default::default);
                let mut count = COUNT.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
                let (today, recent) = count.update(&roots, s, midnight, now);
                sink.send(AppEvent::SessionTokens(s, today, recent));
            }
        });
    }
}

// ---- Die Karten der Agenten-Seite ----

pub struct Card {
    pub session: u64,
    /// Ob der Knopf zum Fenster zu sehen ist.
    pub door: bool,
    pub look: MascotLook,
    pub folder: String,
    pub act: Option<Act>,
    pub done: bool,
    pub context: Option<f32>,
    /// Wie weit ein eigenes Werkzeug ist (`--progress`).
    pub progress: Option<u8>,
    /// Womit, in seinen Worten (`--detail`).
    pub detail: String,
}

const CARD_W: f32 = 92.0;
const GAP: f32 = 6.0;

/// Was auf der Karte steht: seine eigenen Worte, wenn es welche gab und es
/// nicht wartet (`brief` in `agents.rs` der Vorlage).
pub(super) fn brief(c: &Card) -> String {
    if c.detail.is_empty() || c.act == Some(Act::Wait) {
        doing(c)
    } else {
        c.detail.clone()
    }
}

pub(super) fn doing(c: &Card) -> String {
    let Some(act) = c.act else {
        return if c.done { super::draw::own("Fertig", "Done").into() } else { t!("Inactivo", "Idle").into() };
    };
    match act {
        Act::Read => t!("Lee", "Reading"),
        Act::Write => t!("Escribe", "Writing"),
        Act::Run => t!("Ejecuta", "Running"),
        Act::Web => t!("Busca", "Searching"),
        Act::Wait => t!("Le espera", "Needs you"),
        _ => t!("Piensa", "Thinking"),
    }
    .into()
}

/// Je Sitzung eine Karte, nebeneinander; was nicht passt, steht auf der
/// nächsten Seite. Gibt die angeklickte Sitzung und die, zu deren Fenster der
/// Knopf führen soll. Blättern ändert `page`.
pub fn draw_cards(ui: &mut Ui, area: Rect, cards: &[Card], page: &mut usize) -> (Option<u64>, Option<u64>) {
    let fits = |w: f32| (((w + GAP) / (CARD_W + GAP)) as usize).max(1);
    let paged = cards.len() > fits(area.w);
    let inner = if paged { Rect::new(area.x + 20.0, area.y, area.w - 40.0, area.h) } else { area };
    let per = fits(inner.w);
    let pages = cards.len().div_ceil(per);
    *page = (*page).min(pages - 1);
    let shown: Vec<&Card> = cards.iter().skip(*page * per).take(per).collect();
    let used = shown.len() as f32 * (CARD_W + GAP) - GAP;
    let mut x = inner.x + (inner.w - used) / 2.0;
    let (mut picked, mut go) = (None, None);
    for c in shown {
        let r = Rect::new(x, inner.y, CARD_W, inner.h);
        x += CARD_W + GAP;
        let resp = ui.tile(wid_n("mac.seat", c.session), r, 10.0, palette::SURFACE, |ui, _| {
            let pose = match c.act {
                Some(_) => Pose::awake(),
                None if c.done => Pose::happy(),
                None => Pose { asleep: 1.0, ..Pose::awake() },
            };
            let at = Point::new(r.center().x, r.y + 17.0);
            let outer = ui.c.save_transform();
            ui.c.scale_about(at, 0.82);
            crate::mascot::draw_look(ui, Rect::from_center(at, 150.0, 30.0), pose, c.look.kind, c.look.tint);
            ui.c.restore_transform(outer);
            let line = |y: f32| Rect::new(r.x + 5.0, r.y + y, r.w - 10.0, 15.0);
            let name = TextStyle::new(11.0).weight(Weight::Semibold).color(palette::TEXT).center();
            ui.c.text(&c.folder, line(33.0), &name);
            let ink = if c.act == Some(Act::Wait) { palette::ORANGE } else { palette::TEXT_DIM };
            ui.c.text(&brief(c), line(48.0), &TextStyle::new(10.0).color(ink).center());
            // Wie auf der Kachel der Vorlage: der Fortschritt vor dem Kontext.
            if let Some(share) = c.progress.map(|p| f32::from(p) / 100.0).or(c.context) {
                let least = if c.progress.is_some() && share == 0.0 { 0.0 } else { 4.0 };
                let ink = if c.progress.is_some() { notchi_core::geom::Color::white(0.85) } else { palette::TEXT };
                let bar = Rect::new(r.x + 8.0, r.y + 70.0, r.w - 46.0, 4.0);
                ui.c.fill_rrect(bar, 2.0, palette::TRACK);
                ui.c.fill_rrect(Rect::new(bar.x, bar.y, (bar.w * share).max(least), bar.h), 2.0, ink);
                let at = Rect::new(r.right() - 36.0, bar.center().y - 7.0, 30.0, 14.0);
                ui.c.text(&percent((share * 100.0).round() as u32), at, &TextStyle::new(9.5).color(palette::TEXT_DIM).tabular().right());
            }
        });
        if resp.clicked {
            picked = Some(c.session);
        }
        // Nach der Karte: der Klick darauf ist seiner.
        if c.door {
            let id = wid_n("agent.door", c.session);
            let at = Rect::new(r.right() - 20.0, r.y + 3.0, 17.0, 17.0);
            if ui.icon_button(id, at, Icon::Open, palette::TEXT_DIM, 10.0).clicked {
                go = Some(c.session);
            }
            crate::tips::tip(ui, id, at, || notchi_core::t!("Ir a su ventana", "Go to its window").into());
        }
    }
    if paged {
        let arrow = |x: f32| Rect::new(x, area.center().y - 12.0, 16.0, 24.0);
        if *page > 0 && ui.pill(wid("mac.seats_back"), arrow(area.x), "‹", None, PillStyle::Neutral).clicked {
            *page -= 1;
            ui.request_repaint();
        }
        if *page + 1 < pages && ui.pill(wid("mac.seats_next"), arrow(area.right() - 16.0), "›", None, PillStyle::Neutral).clicked {
            *page += 1;
            ui.request_repaint();
        }
    }
    (picked, go)
}
