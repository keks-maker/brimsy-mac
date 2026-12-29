pub fn background_thread() {}

pub mod claude_limits;
pub mod http;

#[path = "../../../../upstream/app/src/services/agent_usage.rs"]
pub mod agent_usage;

#[path = "../../../../upstream/app/src/services/session_names.rs"]
pub mod session_names;

#[path = "../../../../upstream/app/src/services/lyrics.rs"]
pub mod lyrics;

pub mod rusty_dock {
    pub use crate::shims::copied::panel::Panel;
}

/// Brimsy für den Mac aktualisiert sich nicht selbst.
pub mod updater {
    #[derive(Clone, Copy, PartialEq, Eq, Debug)]
    pub enum Step {
        Idle,
        Getting(u8),
        Installing,
        Failed,
    }
    pub fn possible() -> bool {
        false
    }
    pub fn step() -> Step {
        Step::Idle
    }
}

pub mod clip_images {
    pub fn path_of(name: &str) -> std::path::PathBuf {
        crate::paths::clip_images_dir().join(name)
    }
}
