//! Der lose Timer und die Stoppuhr der Pomodoro-Seite (`core/src/stopclock.rs`),
//! verdrahtet wie in `app.rs` des Originals.

use super::alerts::AUTO_OPEN_S;
use super::Engine;
use crate::clock;
use crate::commands::ClockCmd;
use crate::pages::PageKind;
use crate::state::{Did, HudKind, Mode};
use notchi_core::chime::Chime;
use notchi_core::hush::Caller;
use notchi_core::stopclock::{Choice, Seen};

impl Engine {
    pub(super) fn clock_cmd(&mut self, c: ClockCmd) {
        let (wall, clocks) = (clock::wall(), &mut self.st.clocks);
        match c {
            ClockCmd::ToggleTimer => clocks.timer.toggle(wall),
            ClockCmd::ResetTimer => clocks.timer.reset(),
            ClockCmd::SetMinutes(m) => clocks.timer.set_minutes(m),
            ClockCmd::Turn(notches) => clocks.timer.turn(notches),
            ClockCmd::ToggleWatch => clocks.watch.toggle(wall),
            ClockCmd::ResetWatch => clocks.watch.reset(),
        }
    }

    /// Das Kurzbefehl-Ziel: was auf der Seite gewählt ist.
    pub(super) fn toggle_chosen_clock(&mut self) {
        let wall = clock::wall();
        let did = match self.st.clocks.chosen {
            Choice::Focus => {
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
        self.offer_hud(HudKind::Did(did));
    }

    pub(super) fn timer_tick(&mut self) {
        if !self.st.clocks.timer.tick(clock::wall()) {
            return;
        }
        if self.fullscreen || self.st.settings.hushes(Caller::Reminders) {
            self.timer_pending = true;
        } else {
            self.timer_alert();
        }
    }

    pub(super) fn timer_alert(&mut self) {
        self.clock_alert(Chime::Task, Choice::Timer);
    }

    /// Was `what` fertig hat: klingt und öffnet, zugeklappt, kurz die Seite.
    pub(super) fn clock_alert(&mut self, chime: Chime, what: Choice) {
        if self.st.settings.pomodoro.sound && !self.st.settings.muted() {
            self.chime(chime);
        }
        if !self.expanded && self.st.settings.pomodoro.open_on_end && self.st.settings.pages.pomodoro {
            // Ausgewichen bleibt die Meldung stehen, statt in die Schlange zu gehen.
            if !self.away() {
                // Die verdeckte Erinnerung kommt nach dem Schließen wieder.
                self.requeue_peek();
            }
            self.set_page(PageKind::Pomodoro);
            self.expand();
            if self.expanded {
                self.st.clocks.chosen = what;
            }
            self.auto_close_at = self.expanded.then(|| clock::mono() + AUTO_OPEN_S);
        }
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
        } else if !self.st.settings.minimal && self.mode() == Mode::Closed && !self.figure_in_the_way() {
            Seen::Closed
        } else {
            Seen::Nowhere
        }
    }
}
