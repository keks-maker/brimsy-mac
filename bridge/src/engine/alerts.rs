//! Meldungen, HUDs und Erinnerungen: was wann in der Leiste erscheint.
//! Dauer, Reihenfolge und Vorrang wie in `app.rs` des Originals.

use notchi_core::hush::Caller;
use notchi_core::stopclock::Choice;
use super::Engine;
use crate::clock;
use crate::pages::PageKind;
use crate::state::{HudKind, PeekKind};
use notchi_core::activity::{arrive, HudTag, Incoming, Showing, Verdict};
use notchi_core::alerts::{next_alert, Alert};
use notchi_core::chime::Chime;
use notchi_core::settings::Settings;
use notchi_core::visit::Moment;
use notchi_core::water;

const HUD_S: f64 = 1.5;
const PEEK_S: f64 = 20.0;
const SYSTEM_PEEK_S: f64 = 2.5;
const AGENT_PEEK_S: f64 = 6.0;
const UPDATE_PEEK_S: f64 = 6.0;
pub(super) const AUTO_OPEN_S: f64 = 3.0;
pub(super) const PEEK_LEAVE_S: f64 = 3.0;

fn is_reminder(kind: &PeekKind) -> bool {
    matches!(kind, PeekKind::Water | PeekKind::Task(_) | PeekKind::Move | PeekKind::AskAutostart)
}

fn hud_tag(k: &HudKind) -> HudTag {
    match k {
        HudKind::Volume { .. } => HudTag::Volume,
        HudKind::Brightness(_) => HudTag::Brightness,
        HudKind::CapsLock(_) => HudTag::CapsLock,
        HudKind::Language { .. } => HudTag::Language,
        HudKind::Did(_) => HudTag::Did,
    }
}

fn hud_allowed(k: &HudKind, s: &Settings) -> bool {
    match k {
        HudKind::Volume { .. } => s.huds.volume,
        HudKind::Brightness(_) => s.huds.brightness,
        HudKind::CapsLock(_) => s.huds.caps_lock,
        HudKind::Language { .. } => s.huds.language,
        HudKind::Did(_) => true,
    }
}

/// Wer eine Meldung schickt, für "Nicht stören" (`caller_of` in `app.rs`).
/// Ausschnitt und Zip hat der Nutzer selbst verlangt: niemand.
pub(super) fn caller_of(kind: &PeekKind) -> Option<Caller> {
    Some(match kind {
        PeekKind::Snip | PeekKind::Zip { .. } | PeekKind::TaskTold { .. } => return None,
        PeekKind::Water | PeekKind::Task(_) | PeekKind::Appointment(_) | PeekKind::Move => Caller::Reminders,
        PeekKind::Agent(_) => Caller::Helpers,
        PeekKind::Charger { .. }
        | PeekKind::Gear { .. }
        | PeekKind::Network { .. }
        | PeekKind::LowBattery { .. }
        | PeekKind::Download { .. }
        | PeekKind::AskAutostart
        | PeekKind::Tour
        | PeekKind::AskLinks
        | PeekKind::Update(_)
        | PeekKind::Updated => Caller::Pc,
        // Mitteilungen anderer Programme gibt es auf dem Mac nicht.
        PeekKind::Note(_) => Caller::Programs,
    })
}

fn system_peek_allowed(k: &PeekKind, s: &Settings) -> bool {
    match k {
        PeekKind::Charger { .. } => s.notices.charger,
        PeekKind::Gear { kind, .. } => s.notices.gear.wants(*kind == notchi_core::devices::DeviceKind::Headset),
        PeekKind::Network { .. } => s.notices.network,
        PeekKind::LowBattery { .. } => s.devices.enabled && s.devices.low_alert,
        PeekKind::Download { .. } => super::downloads::shelf_takes_downloads(s),
        PeekKind::Update(_) => s.update_check,
        _ => true,
    }
}

impl Engine {
    fn showing(&self) -> Showing {
        match (&self.peek, &self.hud) {
            (Some(k), _) if is_reminder(k) => Showing::Reminder,
            (Some(_), _) => Showing::System,
            (None, Some(h)) => Showing::Hud(hud_tag(h)),
            (None, None) => Showing::Nothing,
        }
    }

    pub(super) fn show_peek(&mut self, kind: PeekKind, sound: bool) {
        let secs = match &kind {
            PeekKind::Agent(_) => AGENT_PEEK_S,
            k if is_reminder(k) => PEEK_S,
            PeekKind::TaskTold { .. } => notchi_core::scenes::REPLY_S + 0.15,
            PeekKind::Updated | PeekKind::Update(_) => UPDATE_PEEK_S,
            _ => SYSTEM_PEEK_S,
        };
        if sound && !self.st.settings.muted() {
            match &kind {
                PeekKind::Water => self.chime(Chime::Water),
                PeekKind::Task(_) => self.chime(Chime::Task),
                _ => {}
            }
        }
        self.hud = None;
        // Die Figur spielt zur Meldung mit (`acting`); steht sie in der Mitte,
        // wartet der Text auf sie.
        let play = crate::acting::of_peek(&kind, &self.st.power);
        let secs = crate::acting::peek_secs(play, &self.st.settings, self.input.calm, secs);
        self.st.scene = crate::acting::starting(play, self.input.calm);
        self.peek = Some(kind);
        self.peek_held = false;
        self.peek_until = clock::mono() + secs;
    }

    /// Ein Ereignis des Systems; während etwas anderes offen ist, geht es verloren.
    pub(super) fn offer_system(&mut self, kind: PeekKind) {
        if !system_peek_allowed(&kind, &self.st.settings) {
            return;
        }
        let hushed = caller_of(&kind).is_some_and(|c| self.st.settings.hushes(c));
        if arrive(self.covered() || hushed, self.showing(), Incoming::System) == Verdict::Show {
            self.show_peek(kind, false);
        }
    }

    pub(super) fn offer_hud(&mut self, k: HudKind) {
        // Sie antworten auf eine Taste des Nutzers: "Nicht stören" hält sie nicht.
        if !hud_allowed(&k, &self.st.settings) {
            return;
        }
        if matches!(arrive(self.covered(), self.showing(), Incoming::Hud(hud_tag(&k))), Verdict::Show | Verdict::Restart) {
            if self.peek.take().is_some() {
                self.release_pointer();
            }
            // Bei Helligkeit und Lautstärke steht die Szene schon (`crosses`).
            if !matches!(k, HudKind::Brightness(_) | HudKind::Volume { .. }) {
                let play = crate::acting::of_hud(&k, self.st.pomodoro.phase);
                self.st.scene = crate::acting::starting(play, self.input.calm);
            }
            // Wer dafür vorbeischaut, wird ganz gesehen.
            let secs = crate::acting::hud_secs(&k, self.st.scene, &self.st.settings, HUD_S);
            self.hud = Some(k);
            self.hud_until = clock::mono() + secs;
        }
    }

    /// Helligkeit oder Lautstärke überschreiten eine Grenze: eine verspielte
    /// Figur schaut vorbei; wer schon draußen ist, beginnt nicht neu.
    pub(super) fn crosses(&mut self, k: &HudKind, play: Option<notchi_core::acting::Play>) {
        if !hud_allowed(k, &self.st.settings) {
            return;
        }
        let play = play.filter(|p| p.comes(&self.st.settings));
        let same = play.is_some() && self.st.scene.map(|s| s.0) == play && crate::acting::left(k, self.st.scene) > 0.0;
        if play.is_some() && !same {
            self.st.scene = crate::acting::starting(play, self.input.calm);
        }
    }

    pub(super) fn end_peek(&mut self) {
        self.peek = None;
        self.peek_held = false;
        self.release_pointer();
        self.show_next_alert();
        self.waiting_visit();
        self.play_along();
    }

    /// Eine Erinnerung, die jetzt fällig ist, wartet.
    pub(super) fn must_wait(&self, who: Caller) -> bool {
        arrive(self.held(who), self.showing(), Incoming::Reminder) != Verdict::Show
    }

    /// Die Pause zum Bewegen; nicht mitten in einer Konzentration.
    fn check_moves(&mut self) {
        let due = self.st.moves.tick(clock::mono(), self.idle_s, &self.st.settings.moves);
        let p = &self.st.pomodoro;
        let focusing = p.is_running() && p.phase == notchi_core::pomodoro::Phase::Focus;
        if due && !focusing && !self.must_wait(Caller::Reminders) {
            self.st.moves.show(clock::mono());
            self.show_peek(PeekKind::Move, false);
        }
    }

    pub(super) fn show_next_alert(&mut self) {
        if self.must_wait(Caller::Reminders) {
            return self.show_late();
        }
        let now = clock::local_now();
        let wanted = self.st.settings.pages.water
            && water::reminder_still_wanted(&now, &self.st.store.water, self.st.store.water_reminded, &self.st.settings.water);
        let todo = &self.st.store.todo;
        let still_open = |id| todo.alert_pending(id);
        match next_alert(&mut self.task_alerts, &mut self.water_queue, still_open, wanted) {
            Some(Alert::Task { id, sound }) => self.show_peek(PeekKind::Task(id), sound),
            Some(Alert::Water { sound }) => {
                self.st.store.water_reminded = Some(now);
                self.save_store();
                self.show_peek(PeekKind::Water, sound);
            }
            None => self.show_late(),
        }
    }

    /// Was ein Helfer sagte, als er nicht durfte, falls es noch gilt.
    fn show_late(&mut self) {
        if !self.must_wait(Caller::Helpers) {
            if let Some(n) = self.st.agents.take_late(clock::mono()) {
                self.show_agent(n);
            }
        }
    }

    /// Fällige Aufgaben und das Wasser, höchstens einmal je Minute.
    pub(super) fn check_minute(&mut self) {
        let minute = self.st.local.minute;
        if self.last_minute == Some(minute) {
            return;
        }
        self.last_minute = Some(minute);
        self.check_tasks();
        self.check_water();
        self.check_moves();
    }

    pub(super) fn check_tasks(&mut self) {
        if !(self.st.settings.pages.todo && self.st.settings.todo.alerts) {
            return;
        }
        let now = clock::local_now();
        let due = self.st.store.todo.due_alerts(&now);
        if due.is_empty() {
            return;
        }
        for (id, at) in due {
            self.st.store.todo.mark_alerted(id, at);
            if self.must_wait(Caller::Reminders) {
                self.task_alerts.push(id, true);
            } else {
                self.show_peek(PeekKind::Task(id), true);
            }
        }
        self.save_store();
    }

    /// Die Stunde zählt ab der Anmeldung oder dem Aufwachen; die letzte
    /// Erinnerung steht in den Daten und kommt nach einem Neustart nicht wieder.
    fn check_water(&mut self) {
        let now = clock::local_now();
        let since = self.presence.tick(&now);
        if !self.st.settings.pages.water {
            return;
        }
        let store = &self.st.store;
        if !water::reminder_due(&now, &store.water, store.water_reminded, since, &self.st.settings.water) {
            return;
        }
        self.st.store.water_reminded = Some(now);
        self.save_store();
        if let Some(sound) = self.water_queue.due(self.must_wait(Caller::Reminders)) {
            self.show_peek(PeekKind::Water, sound);
        }
    }

    pub(super) fn drink(&mut self) {
        let now = clock::local_now();
        let ml = self.st.settings.water.sip_ml;
        let before = water::today_ml(&self.st.store.water, &now);
        let log = &mut self.st.store.water;
        log.push(water::WaterEntry { at: now, ml });
        water::prune(log, &now);
        self.save_store();
        self.water_queue.clear();
        if self.peek == Some(PeekKind::Water) {
            self.end_peek();
        }
        let reached = (before..before + ml).contains(&(self.st.settings.water.goal_ml.saturating_sub(1)));
        self.st.ui.water.drank = self.expanded && self.st.page == PageKind::Water;
        self.offer_visit(None, if reached { Moment::Proud } else { Moment::Sip });
    }

    /// Schließt fällige Phasen; der Aufklappteil zeigt sich 3 s.
    pub(super) fn pomodoro_tick(&mut self) {
        let Some(e) = self.st.pomodoro.tick(clock::wall()) else {
            return;
        };
        if self.fullscreen || self.st.settings.hushes(Caller::Reminders) {
            self.pomodoro_pending = true;
        } else {
            self.pomodoro_alert();
        }
        // Sie kommt, wenn die Notch wieder zu ist, die die Meldung öffnet.
        if e.ended == notchi_core::pomodoro::Phase::Focus {
            self.offer_visit(None, Moment::Break);
        } else if e.auto_started {
            self.offer_visit(None, Moment::Focus);
        }
    }

    pub(super) fn pomodoro_alert(&mut self) {
        self.pomodoro_pending = false;
        // Die Phase ist schon die nächste.
        let chime = match self.st.pomodoro.phase {
            notchi_core::pomodoro::Phase::Focus => Chime::BreakDone,
            _ => Chime::FocusDone,
        };
        self.clock_alert(chime, Choice::Focus);
    }
}
