//! Die Limits des Claude-Plans. Claude Code fragt sie selbst mit `/usage` ab
//! (kostet keine Tokens), Brimsy liest, was dabei in `.claude.json` steht.
//! Nur mit offener Agenten-Seite und eingeschaltetem Schalter. Vorlage:
//! `upstream/app/src/services/claude_limits.rs`.

use notchi_core::usage::{cached_limits, live_limits, LimitsState, Usage};
use std::io::Read;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant, SystemTime};

const EVERY_S: i64 = 5 * 60;
const RETRY_S: u64 = 60;
const PATIENCE: Duration = Duration::from_secs(30);

struct Asked {
    state: LimitsState,
    at: Option<Instant>,
}

static ASKED: Mutex<Asked> = Mutex::new(Asked { state: LimitsState::Fine, at: None });

#[derive(Default)]
pub struct Limits {
    changed: Option<SystemTime>,
    said: (i64, Vec<notchi_core::usage::Limit>),
}

impl Limits {
    pub fn fill(&mut self, usage: &mut Usage, now: i64) {
        let file = notes();
        let changed = file.as_ref().and_then(|f| f.metadata().ok()).and_then(|m| m.modified().ok());
        if changed != self.changed {
            self.changed = changed;
            let text = file.and_then(|f| std::fs::read(f).ok()).unwrap_or_default();
            self.said = cached_limits(&text).unwrap_or_default();
        }
        if now - self.said.0 >= EVERY_S {
            ask();
        }
        usage.limits = live_limits(self.said.1.clone(), now);
        usage.limits_at = self.said.0;
        usage.limits_state = ASKED.lock().unwrap_or_else(PoisonError::into_inner).state;
    }
}

/// Was Claude Code zuletzt notiert hat, ohne ihn erneut zu fragen.
pub fn noted() -> (i64, Vec<notchi_core::usage::Limit>) {
    let text = notes().and_then(|f| std::fs::read(f).ok()).unwrap_or_default();
    cached_limits(&text).unwrap_or_default()
}

fn notes() -> Option<PathBuf> {
    let dir = std::env::var_os("CLAUDE_CONFIG_DIR").filter(|d| !d.is_empty()).map(PathBuf::from);
    Some(dir.unwrap_or_else(crate::link::home).join(".claude.json"))
}

/// Programme aus dem Dock haben nur einen kurzen `PATH`: auch die üblichen
/// Orte ansehen, nie den aktuellen Ordner. Mit `BRIMSY_HOME` nur dort.
fn program() -> Option<PathBuf> {
    let home = crate::link::home();
    let mut dirs: Vec<PathBuf> = vec![home.join(".local/bin")];
    if std::env::var_os("BRIMSY_HOME").is_none() {
        let path = std::env::var_os("PATH").unwrap_or_default();
        dirs.extend(std::env::split_paths(&path).filter(|d| d.is_absolute()));
        dirs.extend(["/opt/homebrew/bin", "/usr/local/bin"].map(PathBuf::from));
    }
    dirs.into_iter().map(|d| d.join("claude")).find(|p| p.is_file())
}

fn ask() {
    let mut asked = ASKED.lock().unwrap_or_else(PoisonError::into_inner);
    let wait = match asked.state {
        LimitsState::Fine => EVERY_S as u64,
        _ => RETRY_S,
    };
    if asked.at.is_some_and(|t| t.elapsed().as_secs() < wait) {
        return;
    }
    asked.at = Some(Instant::now());
    asked.state = LimitsState::Waiting;
    let spawned = std::thread::Builder::new().name("claude-limits".into()).spawn(|| {
        let state = run();
        ASKED.lock().unwrap_or_else(PoisonError::into_inner).state = state;
    });
    if spawned.is_err() {
        asked.state = LimitsState::Failed;
    }
}

fn run() -> LimitsState {
    let Some(exe) = program() else { return LimitsState::NoProgram };
    let mut order = Command::new(exe);
    // `--safe-mode`: ohne Hooks, Server und eigene Anweisungen.
    order.args(["-p", "/usage", "--safe-mode", "--no-session-persistence", "--output-format", "json"]);
    order.stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::null());
    order.current_dir(std::env::temp_dir());
    let Ok(mut child) = order.spawn() else { return LimitsState::Failed };
    let out = child.stdout.take();
    let reader = std::thread::spawn(move || {
        let mut text = Vec::new();
        if let Some(out) = out {
            let _ = out.take(1024 * 1024).read_to_end(&mut text);
        }
        text
    });
    let start = Instant::now();
    let done = loop {
        match child.try_wait() {
            Ok(Some(status)) => break status.success(),
            Ok(None) if start.elapsed() < PATIENCE => std::thread::sleep(Duration::from_millis(100)),
            _ => {
                let _ = child.kill();
                let _ = child.wait();
                return LimitsState::Failed;
            }
        }
    };
    let text = reader.join().unwrap_or_default();
    if done {
        LimitsState::Fine
    } else if notchi_core::usage::asks_to_sign_in(&text) {
        LimitsState::SignedOut
    } else {
        LimitsState::Failed
    }
}
