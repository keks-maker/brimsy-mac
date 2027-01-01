pub fn background_thread() {}

pub mod claude_limits;
pub mod hooks;
pub mod http;
pub mod seal;

/// Die Kalender des Originals, unverändert; was Windows ist, steht in `seal`,
/// `http` und `panels`.
#[path = "../../../../upstream/app/src/services/calendars.rs"]
#[allow(dead_code)]
pub mod calendars;

pub mod agenda;
pub mod panels {
    pub use super::agenda;
}

/// Aus `services/update.rs`: ohne Angaben zum Mac oder zum User.
pub mod update {
    pub const USER_AGENT: &str = "Brimsy";
}

#[path = "../../../../upstream/app/src/services/agent_usage.rs"]
pub mod agent_usage;

#[path = "../../../../upstream/app/src/services/agent_turn.rs"]
pub mod agent_turn;

#[path = "../../../../upstream/app/src/services/session_names.rs"]
pub mod session_names;

#[path = "../../../../upstream/app/src/services/lyrics.rs"]
pub mod lyrics;

pub mod rusty_dock {
    pub use crate::shims::copied::panel::Panel;
}

/// Was die unveränderten Seiten des Originals vom Aktualisieren wissen wollen;
/// gesetzt von `engine::update`, ersetzt wird in der App (Sparkle).
pub mod updater {
    use std::cell::Cell;

    #[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
    pub enum Step {
        #[default]
        Idle,
        Getting(u8),
        Installing,
        Failed,
    }
    thread_local! {
        static POSSIBLE: Cell<bool> = const { Cell::new(false) };
        static STEP: Cell<Step> = const { Cell::new(Step::Idle) };
    }
    pub fn possible() -> bool {
        POSSIBLE.get()
    }
    pub fn set_possible(on: bool) {
        POSSIBLE.set(on);
        STEP.set(Step::Idle);
    }
    pub fn step() -> Step {
        STEP.get()
    }
    pub fn set_step(to: Step) {
        STEP.set(to);
    }
}

pub mod clip_images {
    pub fn path_of(name: &str) -> std::path::PathBuf {
        crate::paths::clip_images_dir().join(name)
    }
}
