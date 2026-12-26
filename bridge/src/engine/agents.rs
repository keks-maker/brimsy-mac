//! KI-Helfer und die Figuren: Besuche, Ruhe, Mitspielen.

use super::Engine;
use crate::clock;
use crate::state::PeekKind;
use notchi_core::agent::{Act, NoticeKind, Signal, Who};
use notchi_core::crowd::Doing;
use notchi_core::mascot::{can_rest, sleep_after_at, Mascot, RestBlockers, SLEEP_AFTER_S};
use notchi_core::settings::{AgentShow, MascotLook, MascotMood, Several};
use notchi_core::visit::Moment;

impl Engine {
    pub(super) fn on_agent(&mut self, s: &Signal, pane: Option<&crate::helper::Pane>) {
        let now = clock::mono();
        let from = Who::of(&s.who);
        let tool = self.st.settings.custom(from);
        if tool.is_some_and(|c| !c.on) {
            return;
        }
        let name = tool.map(|c| c.shown_name().to_string());
        self.seats.on(s, now, &self.st.settings.agents);
        if let Some(p) = pane {
            self.seats.place(s.session, p);
        }
        let notice = self.st.agents.on(s, now, &self.st.settings.agents);
        self.play_along();
        if let Some(mut n) = notice {
            if let Some(name) = name {
                n.who = name;
            }
            let proud = matches!(n.kind, NoticeKind::Done(_));
            if self.expanded {
                self.seats.keep_notice(&n, s.session);
                self.st.agents.later(n, s.session, now);
            } else {
                self.seats.peek = Some(s.session);
                self.show_agent(n);
            }
            if proud && self.st.settings.agents.show != AgentShow::Never {
                let who = self.figure_who(s.session, &s.who);
                self.offer_visit(who, Moment::Proud);
            }
        }
    }

    pub(super) fn show_agent(&mut self, n: notchi_core::agent::Notice) {
        let sound = self.st.settings.agents.sound;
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

    pub(super) fn save_own(&self) {
        let prefs = super::OwnPrefs { per_session: self.per_session, rex: self.rex, rex_zoom: self.rex_zoom };
        if let Err(e) = notchi_core::store::save_json_atomic(&self.data_dir.join("bridge.json"), &prefs) {
            crate::pwarn!("bridge.json not saved: {e}");
        }
    }

    /// Die Karten der Agenten-Seite: ab zwei Sitzungen (mit einem Terminal aus
    /// Rex schon ab einer), in der Reihenfolge ihres Beginns.
    pub(super) fn cards(&self) -> Vec<super::seats::Card> {
        if self.seats.live().count() < 2 && !self.has_terminals() {
            return Vec::new();
        }
        self.all_cards()
    }

    /// Eine Karte je laufender Sitzung, auch bei nur einer.
    pub(super) fn all_cards(&self) -> Vec<super::seats::Card> {
        let now = clock::mono();
        let doing: Vec<(u64, Act)> = self.st.agents.all(now).map(|(s, _, a)| (s, a)).collect();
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
        if self.crowd.is_empty() {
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
            if self.hovering && !self.expanded && self.peek.is_none() && self.crowd.is_empty() {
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
        let leading = leading.map(|(who, act)| (who.to_string(), act));
        let (who, act) = match leading {
            Some((who, act)) => {
                let doing: Vec<u64> =
                    self.st.agents.all(now).filter(|(_, w, a)| *w == who && *a == act).map(|(s, _, _)| s).collect();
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
    }

    fn play_along_all(&mut self, free: bool, now: f64) {
        let left = self.st.visits.release(now);
        let doing: Vec<Doing> =
            self.st.agents.all(now).map(|(session, who, act)| (session, self.figure_who(session, who), act)).collect();
        let free = free && !self.hovering && self.st.visits.showing().is_none();
        let resting = self.st.mascot.is_some();
        if self.crowd.follow(&doing, free, resting, now) || left {
            self.arm_visit();
        }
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
