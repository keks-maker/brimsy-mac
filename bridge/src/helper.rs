//! `Brimsy --helper <id>`: ein Helfer startet das bei jedem Schritt; der
//! Schritt geht über einen Unix-Socket an die laufende App. Immer Exitcode 0,
//! keine Ausgabe, sofort zurück. Vorlage: `upstream/app/src/agent_link.rs`.

use crate::proc::{chain, parent_of, Proc, CHAIN_MAX};
use notchi_core::addon::launch_value;
use notchi_core::agent::{hash, talk_id, Act, Signal};
use notchi_core::agent_hooks::Helper;
use serde::Deserialize;
use std::io::{Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::io::AsRawFd;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::time::Duration;

const MESSAGE_MAX: u64 = 4096;
/// So weit hinauf wird die Kette der Eltern genannt.
const PIDS_MAX: usize = 8;
/// Über diese Programme startet ein Helfer seinen Hook.
const SHELLS: [&str; 6] = ["sh", "bash", "zsh", "dash", "fish", "env"];
const HOOK_MAX: u64 = 32 * 1024 * 1024;
/// Länger passt ein Socket-Pfad nicht.
const SOCKET_PATH_MAX: usize = 100;

/// Der Socket im Datenordner; ist dessen Pfad zu lang, einer in `/tmp`, der
/// für denselben Ordner immer gleich heißt.
pub fn socket_path() -> PathBuf {
    let dir = crate::link::data_dir();
    let path = dir.join("helper.sock");
    if path.as_os_str().len() < SOCKET_PATH_MAX {
        return path;
    }
    // SAFETY: liest nur.
    let uid = unsafe { libc::getuid() };
    PathBuf::from(format!("/tmp/brimsy-{uid}-{:x}.sock", hash(&dir.to_string_lossy())))
}

/// Was ein Schritt über das Signal der Vorlage hinaus sagt.
#[derive(Clone, Copy, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Mark {
    #[default]
    None,
    /// Eine Minute ohne Eingabe (`idle_prompt`): die Sitzung ruht nur.
    Idle,
    /// Unterbrochen, `/clear` oder `resume`: das Programm läuft weiter.
    Halt,
    /// Fertig, aber Unteragenten arbeiten noch.
    Background,
}

#[derive(Deserialize)]
struct Event {
    #[serde(default, alias = "hookEventName")]
    hook_event_name: String,
    #[serde(default)]
    notification_type: String,
    #[serde(default)]
    reason: String,
}

/// Liest aus dem JSON eines Hooks nur, welche Art Schritt es war.
pub fn mark_of(s: &Signal, json: &[u8]) -> Mark {
    let Ok(e) = serde_json::from_slice::<Event>(json.strip_prefix(b"\xEF\xBB\xBF").unwrap_or(json)) else {
        return Mark::None;
    };
    match (s.act, e.hook_event_name.as_str()) {
        (Act::Gone, "Notification") if e.notification_type == "idle_prompt" => Mark::Idle,
        (Act::Gone, "Interrupt" | "Stop" | "stop") => Mark::Halt,
        (Act::Gone, "SessionEnd" | "sessionEnd") if matches!(e.reason.as_str(), "clear" | "resume") => Mark::Halt,
        (Act::Think, "Stop") => Mark::Background,
        _ => Mark::None,
    }
}

fn signal_of(args: &[String], stdin: impl Read) -> Option<(Signal, Mark)> {
    let who = launch_value(args, "--helper").unwrap_or("agent");
    match launch_value(args, "--event") {
        Some(event) => {
            let arg = |name| launch_value(args, name);
            let here = || std::env::current_dir().ok().map(|d| d.display().to_string());
            let folder = arg("--folder").map(str::to_string).or_else(here).unwrap_or_default();
            let signal = Signal::from_event(who, event, arg("--session"), &folder)?;
            // Nur eigene Werkzeuge sagen, wie weit sie sind; was nicht passt, sortiert `core` aus.
            Some((signal.with_progress(arg("--progress"), arg("--detail")), Mark::None))
        }
        None => {
            let mut json = Vec::new();
            stdin.take(HOOK_MAX).read_to_end(&mut json).ok()?;
            Signal::from_hook(who, &json).map(|s| {
                let mark = mark_of(&s, &json);
                (s, mark)
            })
        }
    }
}

/// Das Gespräch in der App des Helfers. Claude sagt es nur seiner
/// Desktop-App und dort in der Umgebung (`claude_talk` der Vorlage).
fn talk_of(helper: Option<&str>, s: &Signal, env: impl Fn(&str) -> Option<String>) -> String {
    if helper != Some(Helper::Claude.id()) {
        return s.talk.clone();
    }
    let var = |name| env(name).unwrap_or_default();
    if var("CLAUDE_CODE_ENTRYPOINT") != "claude-desktop" {
        return String::new();
    }
    talk_id(Helper::Claude.into(), &var("CLAUDE_CODE_HOST_SESSION_ID"))
}

/// Woher ein Schritt kommt.
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Origin {
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub rex: Option<Pane>,
    /// Das Programm des Helfers, das den Hook gestartet hat.
    #[serde(skip_serializing_if = "Option::is_none", default)]
    pub proc: Option<Proc>,
    #[serde(skip_serializing_if = "is_plain", default)]
    pub mark: Mark,
    /// Der Helfer und seine Eltern: darüber findet ein Klick auf seine Meldung
    /// das Programm, in dessen Fenster er läuft.
    #[serde(skip_serializing_if = "Vec::is_empty", default)]
    pub chain: Vec<Proc>,
}

fn is_plain(m: &Mark) -> bool {
    *m == Mark::None
}

/// Das Rex-Terminal, in dem der Helfer läuft.
#[derive(Clone, Debug, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct Pane {
    pub block: String,
    pub server: String,
    /// Der Helfer selbst zuerst (ohne die Shells, die den Hook starten), dann
    /// seine Eltern: daran erkennt die App, ob er wirklich in diesem Block
    /// läuft (nicht etwa in tmux, das die Variablen nur geerbt hat).
    pub pids: Vec<i32>,
}

impl Pane {
    /// Nur ein Server auf diesem Mac (Unix-Socket).
    pub(crate) fn valid(&self) -> bool {
        let id = |c: char| c.is_ascii_hexdigit() || c == '-';
        self.block.strip_prefix("block:").is_some_and(|b| !b.is_empty() && b.len() <= 40 && b.chars().all(id))
            && self.server.starts_with("unix://")
            && self.server.len() <= 300
            && !self.pids.is_empty()
            && self.pids.len() <= PIDS_MAX
            && self.pids.iter().all(|p| *p > 1)
    }

    pub fn from_env(env: impl Fn(&str) -> Option<String>, pids: impl FnOnce() -> Vec<i32>) -> Option<Pane> {
        let (block, server) = (env("REX_BLOCK")?, env("REX_SERVER")?);
        let p = Pane { block, server, pids: pids() };
        p.valid().then_some(p)
    }
}

fn ancestors() -> Vec<i32> {
    // SAFETY: liest nur.
    let mut pid = unsafe { libc::getppid() };
    let mut out = Vec::new();
    while pid > 1 && out.len() < PIDS_MAX {
        let Some((parent, name)) = parent_of(pid) else { break };
        if !out.is_empty() || !SHELLS.contains(&name.as_str()) {
            out.push(pid);
        }
        pid = parent;
    }
    out
}

/// Die Nachricht an die App: das Signal, dazu woher es kommt.
pub fn message(s: &Signal, from: &Origin) -> String {
    let mut v = serde_json::to_value(s).unwrap_or_default();
    if let (Ok(serde_json::Value::Object(more)), Some(map)) = (serde_json::to_value(from), v.as_object_mut()) {
        map.extend(more);
    }
    v.to_string()
}

/// Was in einer Nachricht steht.
pub fn read(bytes: &[u8]) -> Option<(Signal, Origin)> {
    let mut from: Origin = serde_json::from_slice(bytes).unwrap_or_default();
    from.rex = from.rex.filter(Pane::valid);
    from.chain.truncate(CHAIN_MAX);
    from.chain.retain(|p| p.pid > 1);
    Signal::decode(bytes).map(|s| (s, from))
}

/// Schickt an die laufende App; läuft keine, passiert nichts.
pub fn send(s: &Signal, from: &Origin) {
    let Ok(mut stream) = UnixStream::connect(socket_path()) else { return };
    let _ = stream.set_write_timeout(Some(Duration::from_secs(1)));
    let _ = stream.write_all(message(s, from).as_bytes());
}

fn now_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_millis() as u64)
}

/// `args` ohne den Programmnamen. `None`: kein Helfer-Aufruf, die App startet.
pub fn run(args: &[String]) -> Option<i32> {
    if !args.iter().any(|a| a == "--helper" || a.starts_with("--helper=")) {
        return (args.is_empty() && lost_hook()).then_some(0);
    }
    let at = now_ms();
    // Ein Fehler hier geht den Helfer nichts an.
    std::panic::set_hook(Box::new(|_| std::process::exit(0)));
    // SAFETY: ein geschlossener Socket soll den Prozess nicht beenden.
    unsafe { libc::signal(libc::SIGPIPE, libc::SIG_IGN) };
    // Bleibt die Eingabe offen, wartet der Helfer nicht ewig auf uns.
    std::thread::spawn(|| {
        std::thread::sleep(Duration::from_secs(5));
        std::process::exit(0);
    });
    if let Some((s, mark)) = signal_of(args, std::io::stdin().lock()) {
        let pids = ancestors();
        let proc = pids.first().and_then(|pid| Proc::of(*pid));
        let rex = Pane::from_env(|k| std::env::var(k).ok(), || pids);
        // SAFETY: liest nur.
        let chain = chain(unsafe { libc::getppid() });
        let talk = talk_of(launch_value(args, "--helper"), &s, |k| std::env::var(k).ok());
        send(&Signal { at, talk, ..s }, &Origin { rex, proc, mark, chain });
    }
    if launch_value(args, "--helper") == Some("antigravity") {
        // Antigravity verlangt ein Objekt zurück.
        let _ = std::io::stdout().write_all(b"{}");
    }
    Some(0)
}

/// Cursor startet die Claude-Hooks ohne Argumente: dann kommt JSON herein, und
/// die App soll nicht aufgehen.
fn lost_hook() -> bool {
    // SAFETY: fragt nur, was Deskriptor 0 ist.
    if unsafe { libc::isatty(0) } == 1 {
        return false;
    }
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mut start = [0u8; 16];
        let n = std::io::stdin().lock().read(&mut start).unwrap_or(0);
        let _ = tx.send(start[..n].trim_ascii_start().starts_with(b"{"));
    });
    rx.recv_timeout(Duration::from_millis(500)).unwrap_or(false)
}

fn same_user(stream: &UnixStream) -> bool {
    let (mut uid, mut gid) = (0, 0);
    // SAFETY: der Deskriptor lebt, die Zeiger auch.
    let ok = unsafe { libc::getpeereid(stream.as_raw_fd(), &mut uid, &mut gid) } == 0;
    // SAFETY: liest nur.
    ok && uid == unsafe { libc::getuid() }
}

/// Hört auf die Helfer. `Err`, wenn schon ein Brimsy läuft oder der Socket
/// nicht geht.
pub fn listen(deliver: impl Fn(Signal, Origin) + Send + 'static) -> std::io::Result<()> {
    let path = socket_path();
    if UnixStream::connect(&path).is_ok() {
        return Err(std::io::ErrorKind::AddrInUse.into());
    }
    if let Some(dir) = path.parent().filter(|d| *d != std::path::Path::new("/tmp")) {
        std::fs::create_dir_all(dir)?;
    }
    let _ = std::fs::remove_file(&path);
    let listener = UnixListener::bind(&path)?;
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
    std::thread::Builder::new().name("helper-socket".into()).spawn(move || {
        for stream in listener.incoming().flatten() {
            if !same_user(&stream) {
                continue;
            }
            let _ = stream.set_read_timeout(Some(Duration::from_millis(500)));
            let mut bytes = Vec::new();
            if stream.take(MESSAGE_MAX).read_to_end(&mut bytes).is_ok() {
                if let Some((s, from)) = read(&bytes) {
                    deliver(s, from);
                }
            }
        }
    })?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn args(a: &[&str]) -> Vec<String> {
        a.iter().map(|s| s.to_string()).collect()
    }

    fn read_message(bytes: &[u8]) -> Signal {
        read(bytes).unwrap().0
    }

    #[test]
    fn a_hook_from_stdin_and_a_plain_event_become_signals() {
        let json = br#"{"hook_event_name":"PreToolUse","tool_name":"Edit","session_id":"a","cwd":"/x/demo"}"#;
        let (s, _) = signal_of(&args(&["--helper", "claude"]), &json[..]).unwrap();
        assert_eq!((s.act, s.folder.as_str()), (Act::Write, "demo"));
        let (s, _) = signal_of(&args(&["--helper", "bot", "--event", "done", "--folder", "/y/z"]), &b""[..]).unwrap();
        assert_eq!((s.act, s.folder.as_str()), (Act::Done, "z"));
        assert_eq!(signal_of(&args(&["--helper", "claude"]), &b"kein json"[..]), None);
    }

    #[test]
    fn a_tool_says_how_far_it_is_and_a_bad_value_still_arrives() {
        let read = |more: &[&str]| {
            let mut a = args(&["--helper", "backup", "--event", "working", "--folder", "/y/z"]);
            a.extend(args(more));
            signal_of(&a, &b""[..]).unwrap().0
        };
        let s = read(&["--progress", "45", "--detail", "Copying"]);
        assert_eq!((s.progress, s.detail.as_deref()), (Some(45), Some("Copying")));
        let sent = message(&s, &Origin::default());
        assert_eq!(read_message(sent.as_bytes()), s);
        assert_eq!(read(&["--progress=120%"]).progress, Some(100));
        let long = "x".repeat(5000);
        assert!(message(&read(&["--detail", &long]), &Origin::default()).len() < MESSAGE_MAX as usize);
        for bad in [&["--progress", "half"][..], &["--progress"], &["--detail"]] {
            let s = read(bad);
            assert_eq!((s.act, s.progress), (Act::Think, None), "{bad:?}");
        }
        let plain = read(&[]);
        assert!(!message(&plain, &Origin::default()).contains("progress"));
        let (s, _) = signal_of(&args(&["--helper", "claude", "--event", "working", "--progress", "4"]), &b""[..]).unwrap();
        assert_eq!(s.progress, None, "die eingebauten Helfer sagen es nicht");
    }

    #[test]
    fn the_message_carries_the_local_rex_block_and_nothing_else_changes() {
        let env = |server: &'static str| {
            move |k: &str| match k {
                "REX_BLOCK" => Some("block:01a2-ff".to_string()),
                "REX_SERVER" => Some(server.to_string()),
                _ => None,
            }
        };
        let pane = Pane::from_env(env("unix:///tmp/a%20b.sock"), || vec![77, 66]).unwrap();
        assert!(Pane::from_env(env("rex://elsewhere:7777"), || vec![77]).is_none(), "nur lokal");
        assert!(Pane::from_env(|_| None, || vec![77]).is_none());
        let s = Signal::from_event("claude", "working", Some("a"), "/x/demo").unwrap();
        let from = Origin { rex: Some(pane), proc: Some(Proc { pid: 77, start: u64::MAX }), mark: Mark::Background,
            chain: vec![Proc { pid: 78, start: u64::MAX }; CHAIN_MAX] };
        let m = message(&s, &from);
        assert!(m.len() < MESSAGE_MAX as usize);
        assert_eq!(read(m.as_bytes()), Some((s.clone(), from)));
        assert_eq!(read(s.encode().as_bytes()), Some((s, Origin::default())));
        assert_eq!(Signal::decode(m.as_bytes()).map(|x| x.folder), Some("demo".to_string()));
    }

    #[test]
    fn only_the_kind_of_step_is_read_beside_the_signal() {
        let mark = |json: &str| signal_of(&args(&["--helper", "claude"]), json.as_bytes()).map(|x| (x.0.act, x.1));
        let note = r#"{"hook_event_name":"Notification","notification_type":"idle_prompt","session_id":"a"}"#;
        assert_eq!(mark(note), Some((Act::Gone, Mark::Idle)));
        let end = |reason: &str| mark(&format!(r#"{{"hook_event_name":"SessionEnd","reason":"{reason}"}}"#)).unwrap().1;
        assert_eq!((end("clear"), end("resume"), end("prompt_input_exit"), end("")), (Mark::Halt, Mark::Halt, Mark::None, Mark::None));
        let stop = r#"{"hook_event_name":"Stop","background_tasks":[{"type":"subagent"}]}"#;
        assert_eq!(mark(stop), Some((Act::Think, Mark::Background)));
        assert_eq!(mark(r#"{"hook_event_name":"Interrupt"}"#), Some((Act::Gone, Mark::Halt)));
    }

    #[test]
    fn only_claudes_desktop_app_names_its_conversation() {
        let s = Signal::from_event("claude", "done", Some("a"), "/x").unwrap();
        let env = |entry: &'static str| {
            move |k: &str| match k {
                "CLAUDE_CODE_ENTRYPOINT" => Some(entry.to_string()),
                "CLAUDE_CODE_HOST_SESSION_ID" => Some("local_0a1b2c3d-1".to_string()),
                _ => None,
            }
        };
        assert_eq!(talk_of(Some("claude"), &s, env("claude-desktop")), "local_0a1b2c3d-1");
        assert_eq!(talk_of(Some("claude"), &s, env("cli")), "", "ein Terminal hat keines");
        let codex = Signal { talk: "as-said".into(), ..s };
        assert_eq!(talk_of(Some("codex"), &codex, env("claude-desktop")), "as-said");
    }

    #[test]
    fn the_parents_skip_the_hook_shells() {
        let p = ancestors();
        assert!(!p.is_empty() && p.iter().all(|p| *p > 1) && p.len() <= PIDS_MAX);
    }
}
