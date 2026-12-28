//! C-ABI um `upstream/core`, dazu die unveränderten Seiten, Zeichen- und
//! Lesedateien aus `upstream/app` (per `#[path]`), damit sie genau wie im
//! Original aussehen und sich so verhalten.

macro_rules! pwarn {
    ($($a:tt)*) => { eprintln!("brimsy: {}", format!($($a)*)) };
}
/// Nur Fehler landen im Protokoll; Namen und Inhalte nie.
macro_rules! pinfo {
    ($($a:tt)*) => {{ let _ = || format!($($a)*); }};
}
macro_rules! pdebug {
    ($($a:tt)*) => {{ let _ = || format!($($a)*); }};
}
pub(crate) use {pdebug, pinfo, pwarn};

pub mod gfx;
mod shims;
#[cfg(test)]
pub(crate) use shims::sim;
pub(crate) use shims::{agent_link, clock, events, paths, pc, services, shell, winfmt};

macro_rules! original {
    ($($vis:vis $name:ident = $path:literal;)*) => {
        $(#[path = $path] #[allow(dead_code, unused_imports)] $vis mod $name;)*
    };
}

original! {
    pub icons = "../../upstream/app/src/icons.rs";
    pub ui = "../../upstream/app/src/ui.rs";
    island = "../../upstream/app/src/island.rs";
    mascot = "../../upstream/app/src/mascot.rs";
    crowd = "../../upstream/app/src/crowd.rs";
    agent_peek = "../../upstream/app/src/agent_peek.rs";
    tips = "../../upstream/app/src/tips.rs";
    rows = "../../upstream/app/src/rows.rs";
    battery = "../../upstream/app/src/battery.rs";
    move_peek = "../../upstream/app/src/move_peek.rs";
    activities = "../../upstream/app/src/activities.rs";
    commands = "../../upstream/app/src/commands.rs";
    state = "../../upstream/app/src/state.rs";
    pages = "../../upstream/app/src/pages/mod.rs";
}

pub mod engine;
mod ffi;
pub mod helper;
pub mod hidpp;
pub mod link;
pub mod proc;
