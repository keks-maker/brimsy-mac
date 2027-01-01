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
pub(crate) use shims::{addon, agent_doors, agent_link, app, clock, events, paths, pc, services, settings_window, shell, winfmt};

macro_rules! original {
    ($($vis:vis $name:ident = $path:literal;)*) => {
        $(#[path = $path] #[allow(dead_code, unused_imports)] $vis mod $name;)*
    };
}

/// `mascot.rs` hat eigene Untermodule (`mascot/`): als Datei ohne eigenes
/// `#[path]` geladen, findet Rust sie dort.
#[path = "../../upstream/app/src"]
mod upstream_mascot {
    #[allow(dead_code, unused_imports)]
    pub mod mascot;
}
pub(crate) use upstream_mascot::mascot;

original! {
    pub icons = "../../upstream/app/src/icons.rs";
    pub ui = "../../upstream/app/src/ui.rs";
    acting = "../../upstream/app/src/acting.rs";
    props = "../../upstream/app/src/props.rs";
    image_text = "../../upstream/app/src/image_text.rs";
    snip_peek = "../../upstream/app/src/snip_peek.rs";
    clock_peek = "../../upstream/app/src/clock_peek.rs";
    demo = "../../upstream/app/src/demo.rs";
    island = "../../upstream/app/src/island.rs";
    crowd = "../../upstream/app/src/crowd.rs";
    agent_peek = "../../upstream/app/src/agent_peek.rs";
    tips = "../../upstream/app/src/tips.rs";
    rows = "../../upstream/app/src/rows.rs";
    scroll_bar = "../../upstream/app/src/scroll_bar.rs";
    work_line = "../../upstream/app/src/work_line.rs";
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
