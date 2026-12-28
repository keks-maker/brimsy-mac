//! KI-Helfer und die Figuren: Besuche, Ruhe, Mitspielen.

use super::Engine;
use crate::clock;
use crate::state::PeekKind;
use crate::helper::Origin;
use crate::pages::{self, PageKind};
use serde_json::json;
use notchi_core::agent::{Act, NoticeKind, Signal, Who};
use notchi_core::crowd::Doing;
use notchi_core::mascot::{can_rest, sleep_after_at, Mascot, RestBlockers, SLEEP_AFTER_S};
use notchi_core::settings::{AgentShow, MascotLook, MascotMood, Several};
use notchi_core::visit::Moment;

const SESSIONS_FILE: &str = "sessions.json";
const SWEEP_S: f64 = 5.0;

/// Ganz oder gar nicht, und nur für diesen Nutzer lesbar.
fn write_private(path: &std::path::Path, bytes: &[u8]) -> std::io::Result<()> {
    use std::io::Write;
    use std::os::unix::fs::OpenOptionsExt;
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let part = path.with_extension("json.part");
    let _ = std::fs::remove_file(&part);
    let mut file = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(&part)?;
    file.write_all(bytes)?;
    file.sync_all()?;
    std::fs::rename(&part, path)
}

impl Engine {
    pub(super) fn on_agent(&mut self, s: &Signal, origin: &Origin) {
        let now = clock::mono();
        let from = Who::of(&s.who);
        let tool = self.st.settings.custom(from);
        if tool.is_some_and(|c| !c.on) {
            return;
        }
        let name = tool.map(|c| c.shown_name().to_string());
        let Some(replaced) = self.seats.on(s, origin, now, &self.st.settings.agents) else { return };
        for (session, who) in replaced {
            self.forget_work(session, who, now);
        }
        // Je Schritt neu: außerhalb von Rex fortgesetzt, gilt kein Block mehr.
        match &origin.rex {
            Some(p) => self.seats.place(s.session, p),
            None => self.seats.unplace(s.session),
        }
        self.watch_programs();
        let notice = self.st.agents.on(s, now, &self.st.settings.agents);
        self.play_along();
        if let Some(mut n) = notice {
            if let Some(name) = name {
                n.who = name;
            }
            // Die Meldung trägt ihre Sitzung selbst, auch durch die Warteschlange
            // der Vorlage; auf dem Mac führt `chain` zum Fenster.
            n.window = s.session as i64;
            let proud = matches!(n.kind, NoticeKind::Done(_));
            if self.expanded {
                self.st.agents.later(n, s.session, now);
            } else {
                self.show_agent(n);
            }
            if proud && self.st.settings.agents.show != AgentShow::Never {
                let who = self.figure_who(s.session, &s.who);
                self.offer_visit(who, Moment::Proud);
            }
        }
        self.keep_sessions();
    }

    /// Klick auf die Meldung eines Helfers: sein Fenster nach vorn
    /// (`go_to_agent` der Vorlage), das Suchen macht Swift. Mit Rex-Terminals
    /// in der Notch geht für eine Sitzung in Rex ihr Terminal auf, wie beim
    /// Klick auf ihre Karte. `false`: hier bleibt es bei der Agentenseite.
    pub(super) fn go_to_agent(&mut self, kind: NoticeKind, folder: &str) -> bool {
        if matches!(kind, NoticeKind::NotFound | NoticeKind::Unreadable) {
            return false;
        }
        let Some(seat) = self.seats.peek.and_then(|s| self.seats.of(s)) else { return false };
        if seat.pane.is_some() && self.rex {
            self.open_from_notice(seat.session);
            return true;
        }
        if seat.chain.is_empty() && seat.pane.is_none() {
            return false;
        }
        let pane = seat.pane.as_ref().map(|p| json!({ "block": p.block, "server": p.server }));
        let request = json!({ "do": "agent_window", "chain": seat.chain, "rex": pane, "folder": folder });
        self.request(request);
        self.end_peek();
        self.hover.force_close();
        true
    }

    /// Das Terminal genau der Sitzung der Meldung; auch bei ausgeschalteter
    /// Agentenseite, wie beim Zeiger auf der Notch.
    fn open_from_notice(&mut self, session: u64) {
        self.set_page(PageKind::Agents);
        self.hover.open_now();
        self.expand();
        if !self.open_terminal(session) {
            self.seats.detail = Some(session);
        }
    }

    pub(super) fn open_agents_page(&mut self) {
        if pages::page_on(PageKind::Agents, &self.st.settings.pages) {
            self.set_page(PageKind::Agents);
        }
        self.hover.open_now();
        self.expand();
    }

    /// Die Vorlage vergisst die Arbeit dieser Sitzung.
    fn forget_work(&mut self, session: u64, who: Who, now: f64) {
        // So, wie sie ihn beim Melden bekam.
        let working = self.st.agents.all(now).find(|w| w.0 == session).map(|w| w.1.to_string());
        let Some(name) = working.or_else(|| match who {
            Who::Built(h) => Some(h.id().to_string()),
            Who::Own(_) => None,
        }) else {
            return;
        };
        let gone = Signal { who: name, session, act: Act::Gone, folder: String::new(), at: 0, asked: false, window: 0 };
        self.st.agents.on(&gone, now, &self.st.settings.agents);
    }

    /// Sitzungen, deren Programm `over` ist, sind weg.
    fn bury(&mut self, over: impl Fn(crate::proc::Proc) -> bool) {
        let dead = self.seats.bury(over);
        if dead.is_empty() {
            return;
        }
        let now = clock::mono();
        for (session, who) in dead {
            self.forget_work(session, who, now);
        }
        self.play_along();
        self.keep_sessions();
    }

    pub(super) fn program_ended(&mut self, pid: i32) {
        self.watch.ended(pid);
        self.bury(|p| p.ended_as(pid));
    }

    /// Sieht nach, falls ein Ende nicht gemeldet wurde; nur bei Bildern und
    /// höchstens alle paar Sekunden.
    pub(super) fn sweep(&mut self, now: f64) {
        if now - self.swept >= SWEEP_S && self.seats.procs().next().is_some() {
            self.swept = now;
            self.bury(|p| !p.alive());
        }
    }

    fn watch_programs(&mut self) {
        let pids: Vec<i32> = self.seats.procs().map(|p| p.pid).collect();
        pids.into_iter().for_each(|pid| self.watch.add(pid));
    }

    /// Schreibt `sessions.json`, wenn sich daran etwas geändert hat.
    pub(super) fn keep_sessions(&mut self) {
        let now = self.seats.saved();
        if now == self.saved_sessions {
            return;
        }
        match write_private(&self.data_dir.join(SESSIONS_FILE), now.as_bytes()) {
            Ok(()) => self.saved_sessions = now,
            Err(e) => crate::pwarn!("sessions not saved: {e}"),
        }
    }

    /// Nach einem Neustart: was noch läuft, ist sofort wieder da.
    pub(super) fn restore_sessions(&mut self) {
        let Ok(bytes) = std::fs::read(self.data_dir.join(SESSIONS_FILE)) else { return };
        self.seats.restore(&bytes);
        if self.seats.procs().next().is_some() {
            self.watch_programs();
            self.play_along();
        }
    }

    /// Was jede Sitzung gerade tut: was die Vorlage weiß, dazu die, die lange
    /// nichts gemeldet haben, aber noch nicht fertig sind.
    pub(super) fn doing_now(&self, now: f64) -> Vec<(u64, String, Act)> {
        let mut all: Vec<(u64, String, Act)> = self.st.agents.all(now).map(|(s, w, a)| (s, w.to_string(), a)).collect();
        for x in self.seats.live().filter(|x| x.proc.is_some()) {
            let (Who::Built(h), Some(act)) = (x.who, super::seats::Seats::working(x)) else { continue };
            if !all.iter().any(|w| w.0 == x.session) {
                all.push((x.session, h.id().to_string(), act));
            }
        }
        all
    }

    pub(super) fn show_agent(&mut self, n: notchi_core::agent::Notice) {
        let sound = self.st.settings.agents.sound;
        self.seats.peek = Some(n.window as u64);
        self.show_peek(PeekKind::Agent(n), false);
        if sound {
            self.chime(notchi_core::chime::Chime::Note);
        }
    }

    fn with_own_mascot(&self, who: &str) -> Option<Who> {
        Some(Who::of(who)).filter(|w| self.st.settings.own_mascot(*w).is_some())
    }

    /// Unter welchem Namen die Figur einer Sitzung läuft: die erste eines
    /// Helfers wie bisher, die weiteren unter ihrer eigenen.
    fn figure_who(&self, session: u64, who: &str) -> Option<Who> {
        match self.seats.of(session) {
            Some(s) if self.per_session && s.slot > 0 => Some(super::seats::Seats::code(session)),
            _ => self.with_own_mascot(who),
        }
    }

    /// Die Figur der Sitzung `session`; `None`, wenn alles bleibt wie im
    /// Original.
    pub(super) fn seat_look(&self, session: u64) -> Option<(Who, MascotLook)> {
        let seat = self.seats.of(session).filter(|_| self.per_session)?;
        let several = self.seats.live().filter(|s| s.who == seat.who).count() > 1;
        (seat.slot > 0 || several).then(|| {
            let base = self.st.settings.mascot_look(Some(seat.who));
            (seat.who, super::seats::look_of(base, seat.slot))
        })
    }

    /// Die Figuren der Sitzungen, die unter eigenem Namen laufen.
    pub(super) fn figures(&self) -> Vec<(Who, MascotLook)> {
        if !self.per_session {
            return Vec::new();
        }
        let all = self.seats.all().filter(|s| s.slot > 0);
        all.map(|s| {
            let base = self.st.settings.mascot_look(Some(s.who));
            (super::seats::Seats::code(s.session), super::seats::look_of(base, s.slot))
        })
        .collect()
    }

    pub(super) fn set_per_session(&mut self, on: bool) {
        self.per_session = on;
        self.save_own();
        self.crowd.clear();
        self.st.visits.clear();
        self.play_along();
    }

    pub(super) fn set_keep_done(&mut self, on: bool) {
        self.keep_done = on;
        self.save_own();
        self.play_along();
    }

    pub(super) fn save_own(&self) {
        let (per_session, rex, rex_zoom, keep_done) = (self.per_session, self.rex, self.rex_zoom, self.keep_done);
        let classic_line = self.classic_line;
        let prefs = super::OwnPrefs { per_session, rex, rex_zoom, keep_done, classic_line };
        if let Err(e) = notchi_core::store::save_json_atomic(&self.data_dir.join("bridge.json"), &prefs) {
            crate::pwarn!("bridge.json not saved: {e}");
        }
    }

    /// Die Karten der Agenten-Seite: ab zwei Sitzungen (mit einem Terminal aus
    /// Rex schon ab einer), in der Reihenfolge ihres Beginns.
    pub(super) fn cards(&self) -> Vec<super::seats::Card> {
        let now = clock::mono();
        // Die Seite der Vorlage zeigt eine arbeitende allein; sonst die Karten.
        let plain = self.seats.live().all(|x| x.proc.is_none() || self.st.agents.all(now).any(|w| w.0 == x.session));
        if self.seats.live().count() < 2 && !self.has_terminals() && plain {
            return Vec::new();
        }
        self.all_cards()
    }

    /// Eine Karte je laufender Sitzung, auch bei nur einer.
    pub(super) fn all_cards(&self) -> Vec<super::seats::Card> {
        let now = clock::mono();
        let doing: Vec<(u64, Act)> = self.doing_now(now).into_iter().map(|(s, _, a)| (s, a)).collect();
        self.seats
            .live()
            .map(|s| {
                let base = self.st.settings.mascot_look(Some(s.who));
                let slot = if self.per_session { s.slot } else { 0 };
                let name = match s.who {
                    Who::Built(h) => h.name().to_string(),
                    Who::Own(_) => self.st.settings.custom(s.who).map_or_else(String::new, |c| c.shown_name().to_string()),
                };
                let context = self.seats.contexts.iter().find(|(id, _)| *id == s.session).map(|(_, c)| c.share());
                super::seats::Card {
                    session: s.session,
                    look: super::seats::look_of(base, slot),
                    folder: if s.folder.is_empty() { name } else { s.folder.clone() },
                    act: doing.iter().find(|(id, _)| *id == s.session).map(|(_, a)| *a),
                    done: super::seats::Seats::is_done(s),
                    context: context.filter(|_| self.st.settings.agent_page.context),
                }
            })
            .collect()
    }

    fn free_for_visit(&self) -> bool {
        !self.expanded && self.peek.is_none() && self.hud.is_none()
    }

    pub(super) fn visits_by(&mut self, who: Option<Who>) {
        self.st.visits.who = who;
        self.st.visits.here = self.st.mascot.is_some() && who.is_none();
    }

    pub(super) fn offer_visit(&mut self, who: Option<Who>, m: Moment) {
        if !self.st.settings.mascot {
            return;
        }
        let free = self.free_for_visit();
        self.visits_by(who);
        let now = clock::mono();
        if self.st.visits.admit(m, self.st.settings.mascot_mood, free, now) {
            self.act_out(who, m, now);
        }
    }

    fn act_out(&mut self, who: Option<Who>, m: Moment, now: f64) {
        if !self.crowd.busy() {
            self.st.visits.act_out(m, now);
        } else {
            self.crowd.react(who, m, now);
        }
        self.arm_visit();
    }

    pub(super) fn waiting_visit(&mut self) {
        self.st.visits.here = self.st.mascot.is_some();
        let now = clock::mono();
        if self.free_for_visit() {
            if let Some((m, who)) = self.st.visits.take_waiting(now) {
                self.visits_by(who);
                self.act_out(who, m, now);
            }
        }
    }

    /// Beendet abgelaufene Besuche; danach gilt wieder, was die Helfer tun.
    pub(super) fn arm_visit(&mut self) {
        let now = clock::mono();
        if self.st.visits.tick(now) | self.crowd.tick(now) {
            if self.hovering && !self.expanded && self.peek.is_none() && !self.crowd.busy() {
                self.hover.pointer_inside(now);
            }
            self.play_along();
        }
    }

    pub(super) fn play_along(&mut self) {
        let now = clock::mono();
        let s = &self.st.settings;
        let show = if s.mascot { s.agents.show } else { AgentShow::Never };
        let stays = show == AgentShow::Always;
        let free = self.free_for_visit();
        if stays && s.agents.several == Several::Together {
            return self.play_along_all(free, now);
        }
        let first = match s.agents.several {
            Several::First(h) if stays => Some(Who::Built(h)),
            Several::FirstOwn(key) if stays => Some(Who::Own(key)),
            _ => None,
        };
        if self.crowd.release(now) {
            self.arm_visit();
        }
        let free = free && self.crowd.is_empty();
        let leading = self.st.agents.leading(now, first).filter(|_| show != AgentShow::Never);
        let silent = || self.doing_now(now).into_iter().next().filter(|_| show != AgentShow::Never).map(|(_, w, a)| (w, a));
        let leading = leading.map(|(who, act)| (who.to_string(), act)).or_else(silent);
        let (who, act) = match leading {
            Some((who, act)) => {
                let same = |w: &(u64, String, Act)| w.1.eq_ignore_ascii_case(&who) && w.2 == act;
                let doing: Vec<u64> = self.doing_now(now).into_iter().filter(same).map(|w| w.0).collect();
                let seat = self.seats.latest(Who::of(&who), |id| doing.contains(&id)).map(|s| s.session);
                let figure = seat.map_or_else(|| self.with_own_mascot(&who), |id| self.figure_who(id, &who));
                (figure, Some(act))
            }
            None => (None, None),
        };
        self.visits_by(who);
        let changed = match act {
            None => self.st.visits.release(now),
            Some(act) if stays => free && !self.hovering && self.st.visits.stay(act, now),
            Some(act) => self.st.visits.glance(act, free, now),
        };
        if changed {
            self.arm_visit();
        }
        self.settle_resting(now);
    }

    /// Die ruhenden Sitzungen hinter den arbeitenden: nur, wer die Figuren
    /// immer sehen will.
    fn settle_resting(&mut self, now: f64) {
        let s = &self.st.settings;
        let show = self.keep_done && s.mascot && !s.minimal && s.agents.show == AgentShow::Always;
        let resting: Vec<(u64, Option<Who>)> = if show {
            let busy: Vec<u64> = self.doing_now(now).into_iter().map(|w| w.0).collect();
            self.seats
                .live()
                .filter(|x| super::seats::Seats::rests(x) && !busy.contains(&x.session))
                .map(|x| {
                    let name = match x.who {
                        Who::Built(h) => h.id(),
                        Who::Own(_) => "",
                    };
                    (x.session, self.figure_who(x.session, name))
                })
                .collect()
        } else {
            Vec::new()
        };
        self.crowd.rest(&resting, now);
    }

    fn play_along_all(&mut self, free: bool, now: f64) {
        let left = self.st.visits.release(now);
        let doing: Vec<Doing> = self
            .doing_now(now)
            .into_iter()
            .map(|(session, who, act)| (session, self.figure_who(session, &who), act))
            .collect();
        let free = free && !self.hovering && self.st.visits.showing().is_none();
        let resting = self.st.mascot.is_some();
        if self.crowd.follow(&doing, free, resting, now) || left {
            self.arm_visit();
        }
        self.settle_resting(now);
    }

    // ---- Ruhe ----

    pub(super) fn can_rest(&self) -> bool {
        let s = &self.st.settings;
        can_rest(&RestBlockers {
            mascot_on: s.mascot,
            minimal: s.minimal,
            busy: self.expanded || self.peek.is_some() || self.hud.is_some(),
            music_playing: self.st.media.as_ref().is_some_and(|m| m.is_playing()),
            fullscreen: false,
            dnd: s.dnd,
        })
    }

    pub(super) fn leave_rest(&mut self, input: bool) {
        let mood = self.st.settings.mascot_mood;
        let now = clock::mono();
        let Some(m) = self.st.mascot.as_mut() else { return };
        if input && !m.greeting_done(now) {
            if !m.greeting() {
                m.greet(now);
                if mood != MascotMood::Quiet {
                    m.stay();
                }
            }
        } else {
            self.st.mascot = None;
        }
    }

    pub fn input_activity(&mut self) {
        clock::catch_up();
        self.leave_rest(true);
    }

    pub(super) fn rest(&mut self, now: f64) {
        if !self.can_rest() {
            self.st.mascot = None;
            return;
        }
        let after = f64::from(self.st.settings.mascot_after_s);
        match &self.st.mascot {
            None if self.idle_s >= after => {
                let seed = (clock::unix_now() as u64).wrapping_mul(2_654_435_761) as u32;
                let sleep = sleep_after_at(SLEEP_AFTER_S, self.st.local.hour);
                self.st.mascot = Some(Mascot::new(now, seed, sleep));
            }
            // Eingabe, von der kein Ereignis kam.
            Some(m) if !m.greeting() && self.idle_s + 0.5 < now - m.entered() => self.leave_rest(true),
            // Wer bleibt, bleibt bis zur nächsten Ruhe.
            Some(m) if m.greeting_done(now) && self.st.settings.mascot_mood == MascotMood::Quiet => self.st.mascot = None,
            _ => {}
        }
    }
}
