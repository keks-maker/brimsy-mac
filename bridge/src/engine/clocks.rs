//! Der lose Timer und die Stoppuhr der Pomodoro-Seite (`core/src/stopclock.rs`),
//! verdrahtet wie in `app.rs` des Originals.

use super::{choice_of, Engine};
use notchi_core::activity::Showing;
use crate::clock;
use crate::commands::ClockCmd;
use crate::pages::PageKind;
use crate::state::{Did, HudKind, Mode, PeekKind};
use notchi_core::chime::Chime;
use notchi_core::hush::Caller;
use notchi_core::stopclock::{Choice, Seen};

impl Engine {
    pub(super) fn clock_cmd(&mut self, c: ClockCmd) {
        let (wall, clocks) = (clock::wall(), &mut self.st.clocks);
        match c {
            ClockCmd::ToggleTimer => clocks.timer.toggle(wall),
            ClockCmd::ResetTimer => clocks.timer.reset(),
            ClockCmd::Snooze(m) => clocks.timer.snooze(wall, m),
            ClockCmd::SetMinutes(m) => clocks.timer.set_minutes(m),
            ClockCmd::Turn(notches) => clocks.timer.turn(notches),
            ClockCmd::ToggleWatch => clocks.watch.toggle(wall),
            ClockCmd::ResetWatch => clocks.watch.reset(),
        }
    }

    /// Wer den Pomodoro selbst anfasst, hat sein Ende gesehen: was davon noch
    /// hinter einer Erinnerung, im Vollbild oder bei "Nicht stören" wartet,
    /// geht nicht mehr auf.
    pub(super) fn forget_pomodoro_end(&mut self) {
        self.pomodoro_pending = false;
        if self.open_later == Some(Choice::Focus) {
            self.open_later = None;
        }
    }

    /// Das Kurzbefehl-Ziel: was auf der Seite gewählt ist.
    pub(super) fn toggle_chosen_clock(&mut self) {
        let wall = clock::wall();
        let did = match self.st.clocks.chosen {
            Choice::Focus => {
                self.forget_pomodoro_end();
                self.st.pomodoro.toggle(wall);
                Did::Timer(self.st.pomodoro.is_running())
            }
            c @ Choice::Timer => {
                self.st.clocks.timer.toggle(wall);
                Did::Clock(c, self.st.clocks.timer.is_running())
            }
            c @ Choice::Stopwatch => {
                self.st.clocks.watch.toggle(wall);
                Did::Clock(c, self.st.clocks.watch.is_running())
            }
        };
        // Die Taste antwortet schon auf das, was der Wecker fragt.
        if matches!(self.peek, Some(PeekKind::PhaseOver | PeekKind::TimerOver)) {
            self.dismiss_peek();
        }
        self.offer_hud(HudKind::Did(did));
    }

    /// Das Ende des losen Timers. Ja, wenn es jetzt gemeldet wurde.
    pub(super) fn timer_tick(&mut self) -> bool {
        if !self.st.clocks.timer.tick(clock::wall()) {
            return false;
        }
        if self.fullscreen || self.st.settings.hushes(Caller::Reminders) {
            (self.timer_pending, self.clock_told) = (true, false);
            false
        } else {
            self.timer_alert(true);
            true
        }
    }

    pub(super) fn timer_alert(&mut self, sound: bool) {
        self.clock_alert(sound.then_some(Chime::Task), PeekKind::TimerOver);
    }

    /// Klingt (`chime`) und meldet bei zugeklappter Notch `kind` mit seinen
    /// Knöpfen (`clock_alert` der Vorlage).
    pub(super) fn clock_alert(&mut self, chime: Option<Chime>, kind: PeekKind) {
        let sounds = self.st.settings.pomodoro.sound && !self.st.settings.muted();
        if let Some(chime) = chime.filter(|_| sounds) {
            self.chime(chime);
        }
        // Offen sieht man es schon: nur der Ton.
        if self.expanded || !super::alerts::system_peek_allowed(&kind, &self.st.settings) {
            return;
        }
        // Hinter dem Ablageplatz sähe es niemand: nach dem Ziehen, ohne Ton.
        if self.st.carry {
            match kind {
                PeekKind::TimerOver => self.timer_pending = true,
                _ => self.pomodoro_pending = true,
            }
            self.clock_told = true;
            return;
        }
        // Über eine stehende Erinnerung legt sie sich nie, anders als die
        // Vorlage; nur der Wecker der anderen Uhr weicht.
        if self.showing() == Showing::Reminder && !matches!(self.peek, Some(PeekKind::PhaseOver | PeekKind::TimerOver)) {
            self.open_later = Some(choice_of(&kind));
            return;
        }
        // Der andere kommt danach wieder, ohne Ton.
        if self.peek.as_ref() != Some(&kind) {
            self.requeue_peek();
        }
        self.dismiss_peek();
        self.show_peek(kind, false);
    }

    /// Was hinter einer Erinnerung gewartet hat, sobald sie fort ist. Ob es
    /// gezeigt wurde.
    pub(super) fn alarm_after_reminder(&mut self) -> bool {
        let covered = self.covered() || self.showing() == Showing::Reminder;
        if covered || self.st.settings.hushes(Caller::Reminders) {
            return false;
        }
        let kind = match self.open_later.take() {
            // Inzwischen neu gestartet: nichts mehr zu melden.
            Some(Choice::Timer) if self.st.clocks.timer.rang() => PeekKind::TimerOver,
            Some(Choice::Focus) => PeekKind::PhaseOver,
            _ => return false,
        };
        let allowed = super::alerts::system_peek_allowed(&kind, &self.st.settings);
        if allowed {
            self.show_peek(kind, false);
        }
        allowed
    }

    /// Neben der Menüleiste zu schmal für beides: die Figur steht statt der Uhr.
    fn figure_in_the_way(&self) -> bool {
        self.cutout.0 == 0.0 && self.compact() && self.st.settings.mascot
    }

    /// Wer die Uhren gerade sieht: davon hängt ab, wie oft nachgesehen wird.
    pub(super) fn clocks_seen(&self) -> Seen {
        if self.fullscreen || self.aside.away() {
            Seen::Nowhere
        } else if self.expanded {
            match self.st.page == PageKind::Pomodoro && !self.planner_open && self.st.panel.is_none() {
                true => Seen::Page,
                false => Seen::Nowhere,
            }
        } else if !self.st.settings.minimal && self.mode() == Mode::Closed && !self.figure_in_the_way() && self.beside_w() == 0.0 {
            Seen::Closed
        } else {
            Seen::Nowhere
        }
    }
}
