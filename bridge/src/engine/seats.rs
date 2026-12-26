//! Jede laufende Sitzung eines Helfers bekommt ihre eigene Figur: die erste die
//! eingestellte, die nächsten der Reihe nach die übrigen, ab der fünften
//! dieselbe Folge in der nächsten Farbe. Läuft keine andere Sitzung desselben
//! Helfers, beginnt die neue wieder mit der eingestellten. Nur im Speicher.

use crate::clock;
use crate::events::AppEvent;
use crate::helper::Pane;
use notchi_core::agent_hooks::Helper;
use crate::gfx::{TextStyle, Weight};
use crate::state::AppState;
use crate::ui::{wid, wid_n, PillStyle, Ui};
use crate::pages::agents::AgentsUi;
use notchi_core::agent::{hash, Act, Agents, Notice, Signal, Who};
use notchi_core::geom::{palette, Point, Rect};
use notchi_core::i18n::percent;
use notchi_core::mascot::Pose;
use notchi_core::settings::{AgentMascot, AgentSettings, MascotKind, MascotLook, MascotTint};
use notchi_core::t;
use notchi_core::usage::{claude_turn, codex_turn, Context, Tally, Usage};
use std::collections::HashMap;
use std::io::{BufRead, BufReader};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

/// Wie lange eine stumme Sitzung zählt (`LOST_S` in `notchi_core::agent`).
const LOST_S: f64 = 20.0 * 60.0;
const MAX: usize = 32;
const KINDS: [MascotKind; 4] = [MascotKind::Bolitas, MascotKind::Michi, MascotKind::Pixel, MascotKind::Buh];
/// Die Farben ab der fünften Figur, die am deutlichsten anderen zuerst. Weiß
/// fehlt: es sieht wie die eigenen Farben mancher Figuren aus.
const TINTS: [MascotTint; 6] = [MascotTint::Blue, MascotTint::Green, MascotTint::Pink, MascotTint::Purple,
    MascotTint::Yellow, MascotTint::Orange];

/// Ob das Programm der Sitzung noch läuft.
fn running(p: &Pane) -> bool {
    // SAFETY: Signal 0 schickt nichts, es fragt nur.
    p.pids.first().is_some_and(|pid| unsafe { libc::kill(*pid, 0) } == 0)
}

/// Die Figur auf dem Platz `slot` neben der eingestellten `base`.
pub fn look_of(base: MascotLook, slot: usize) -> MascotLook {
    let kind = KINDS.iter().position(|k| *k == base.kind).unwrap_or(0);
    let others: Vec<MascotTint> = TINTS.into_iter().filter(|c| *c != base.tint).collect();
    let tint = match slot / KINDS.len() {
        0 => base.tint,
        round => others[(round - 1) % others.len()],
    };
    MascotLook {
        kind: KINDS[(kind + slot) % KINDS.len()],
        tint,
        name: base.name,
    }
}

#[derive(Clone, Debug)]
pub struct Seat {
    pub session: u64,
    pub who: Who,
    pub slot: usize,
    pub folder: String,
    last: f64,
    /// Beendet: der Platz ist frei; kommt die Sitzung wieder und er ist es
    /// noch (ein Abbruch meldet sich wie ein Ende), bekommt sie ihn zurück.
    gone: bool,
    /// Zuletzt fertig geworden.
    done: bool,
    /// Das Rex-Terminal, in dem sie läuft.
    pub pane: Option<Pane>,
}

#[derive(Default)]
pub struct Seats {
    list: Vec<Seat>,
    /// Zurückgehaltene Meldungen und ihre Sitzung.
    notices: Vec<(Notice, u64)>,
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
    /// Eine Sitzung im Terminal zählt, solange ihr Programm läuft, auch wenn
    /// sie länger nichts meldet.
    pub keep_alive: bool,
}

impl Seats {
    pub fn on(&mut self, s: &Signal, now_ui: f64, cfg: &AgentSettings) {
        let now = clock::mono();
        let who = Who::of(&s.who);
        self.follow(s, who, now_ui, cfg);
        let at = self.list.iter().position(|x| x.session == s.session && x.who == who);
        if s.act == Act::Gone {
            if let Some(i) = at {
                self.list[i].gone = true;
                self.list[i].last = now;
            }
            return;
        }
        // Belegt ist ein Platz, solange seine Sitzung läuft. Neben laufenden
        // meidet ein Neuzugang auch die verstummter Sitzungen: sie melden sich
        // vielleicht wieder. Allein bekommt er die eingestellte Figur (Platz 0),
        // sonst bliebe sie nach einem Abschuss ohne Ende für immer belegt.
        let silent = |x: &Seat| now - x.last >= LOST_S;
        let held = |list: &[Seat], slot: usize, stale: bool| {
            list.iter().any(|x| !x.gone && (stale || !silent(x)) && x.who == who && x.slot == slot)
        };
        let free = |list: &[Seat]| (0..).find(|n| !held(list, *n, true)).unwrap_or(0);
        let i = match at {
            Some(i) => {
                // Zurück: die alte Figur, wenn gerade keine andere sie trägt.
                if self.list[i].gone || silent(&self.list[i]) {
                    let slot = self.list[i].slot;
                    let others: Vec<Seat> = self.list.iter().filter(|x| x.session != s.session).cloned().collect();
                    if held(&others, slot, false) {
                        self.list[i].slot = free(&others);
                    }
                    self.list[i].gone = false;
                }
                i
            }
            None => {
                if self.list.len() >= MAX {
                    let oldest = (0..self.list.len()).min_by(|a, b| self.list[*a].last.total_cmp(&self.list[*b].last));
                    self.list.remove(oldest.unwrap_or(0));
                }
                let alone = !self.list.iter().any(|x| !x.gone && !silent(x) && x.who == who);
                let slot = if alone { 0 } else { free(&self.list) };
                self.list.push(Seat { session: s.session, who, slot, folder: String::new(), last: now, gone: false, done: false, pane: None });
                self.list.len() - 1
            }
        };
        let seat = &mut self.list[i];
        seat.last = now;
        seat.done = s.act == Act::Done;
        if !s.folder.is_empty() {
            seat.folder.clone_from(&s.folder);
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
        self.notices.retain(|(n, _)| n.from != who);
    }

    /// Die laufenden Sitzungen in der Reihenfolge ihres Beginns.
    pub fn live(&self) -> impl Iterator<Item = &Seat> {
        let now = clock::mono();
        let keep = self.keep_alive;
        self.list.iter().filter(move |x| !x.gone && (now - x.last < LOST_S || keep && x.pane.as_ref().is_some_and(running)))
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

    pub fn keep_notice(&mut self, n: &Notice, session: u64) {
        if self.notices.len() >= MAX {
            self.notices.remove(0);
        }
        self.notices.push((n.clone(), session));
    }

    pub fn take_notice(&mut self, n: &Notice) -> Option<u64> {
        let i = self.notices.iter().position(|(k, _)| k == n)?;
        Some(self.notices.remove(i).1)
    }

    pub fn is_done(seat: &Seat) -> bool {
        seat.done
    }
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
    look: MascotLook,
    state: Agents,
    usage: Option<Usage>,
    ui: AgentsUi,
}

impl Seats {
    /// `account`: was die Vorlage über das Konto des Helfers weiß (Limits);
    /// Kontext, Tokens und Ordner kommen von der Sitzung.
    pub fn open_detail(&mut self, session: u64, look: MascotLook, account: &[(Helper, Usage)]) -> Option<Detail> {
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
        Some(Detail { session, who, look, state, usage, ui })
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
    std::mem::swap(&mut st.agents, &mut d.state);
    std::mem::swap(&mut st.ui.agents, &mut d.ui);
    with_look(st, d.who, d.look.clone(), f);
    std::mem::swap(&mut st.ui.agents, &mut d.ui);
    std::mem::swap(&mut st.agents, &mut d.state);
    st.usage = account;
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
    pub look: MascotLook,
    pub folder: String,
    pub act: Option<Act>,
    pub done: bool,
    pub context: Option<f32>,
}

const CARD_W: f32 = 92.0;
const GAP: f32 = 6.0;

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
/// nächsten Seite. `Some(session)`: angeklickt. Blättern ändert `page`.
pub fn draw_cards(ui: &mut Ui, area: Rect, cards: &[Card], page: &mut usize) -> Option<u64> {
    let fits = |w: f32| (((w + GAP) / (CARD_W + GAP)) as usize).max(1);
    let paged = cards.len() > fits(area.w);
    let inner = if paged { Rect::new(area.x + 20.0, area.y, area.w - 40.0, area.h) } else { area };
    let per = fits(inner.w);
    let pages = cards.len().div_ceil(per);
    *page = (*page).min(pages - 1);
    let shown: Vec<&Card> = cards.iter().skip(*page * per).take(per).collect();
    let used = shown.len() as f32 * (CARD_W + GAP) - GAP;
    let mut x = inner.x + (inner.w - used) / 2.0;
    let mut picked = None;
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
            ui.c.text(&doing(c), line(48.0), &TextStyle::new(10.0).color(ink).center());
            if let Some(share) = c.context {
                let bar = Rect::new(r.x + 8.0, r.y + 70.0, r.w - 46.0, 4.0);
                ui.c.fill_rrect(bar, 2.0, palette::TRACK);
                ui.c.fill_rrect(Rect::new(bar.x, bar.y, (bar.w * share).max(4.0), bar.h), 2.0, palette::TEXT);
                let at = Rect::new(r.right() - 36.0, bar.center().y - 7.0, 30.0, 14.0);
                ui.c.text(&percent((share * 100.0).round() as u32), at, &TextStyle::new(9.5).color(palette::TEXT_DIM).tabular().right());
            }
        });
        if resp.clicked {
            picked = Some(c.session);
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
    picked
}
