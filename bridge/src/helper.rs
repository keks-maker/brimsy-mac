//! `Brimsy --helper <id>`: ein Helfer startet das bei jedem Schritt; der
//! Schritt geht über einen Unix-Socket an die laufende App. Immer Exitcode 0,
//! keine Ausgabe, sofort zurück. Vorlage: `upstream/app/src/agent_link.rs`.

use notchi_core::addon::launch_value;
use notchi_core::agent::{hash, Signal};
use std::io::{Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::io::AsRawFd;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::time::Duration;

const MESSAGE_MAX: u64 = 1024;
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

fn signal_of(args: &[String], stdin: impl Read) -> Option<Signal> {
    let who = launch_value(args, "--helper").unwrap_or("agent");
    match launch_value(args, "--event") {
        Some(event) => {
            let arg = |name| launch_value(args, name);
            let here = || std::env::current_dir().ok().map(|d| d.display().to_string());
            let folder = arg("--folder").map(str::to_string).or_else(here).unwrap_or_default();
            Signal::from_event(who, event, arg("--session"), &folder)
        }
        None => {
            let mut json = Vec::new();
            stdin.take(HOOK_MAX).read_to_end(&mut json).ok()?;
            Signal::from_hook(who, &json)
        }
    }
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

#[derive(serde::Serialize, serde::Deserialize)]
struct Tagged {
    #[serde(skip_serializing_if = "Option::is_none", default)]
    rex: Option<Pane>,
}

impl Pane {
    /// Nur ein Server auf diesem Mac (Unix-Socket).
    fn valid(&self) -> bool {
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

/// Elternprozess und Name.
fn proc_of(pid: i32) -> Option<(i32, String)> {
    // SAFETY: eine leere Struktur, die der Kern füllt.
    let mut info: libc::proc_bsdinfo = unsafe { std::mem::zeroed() };
    let size = std::mem::size_of::<libc::proc_bsdinfo>() as i32;
    // SAFETY: der Zeiger hat `size` Bytes.
    let n = unsafe { libc::proc_pidinfo(pid, libc::PROC_PIDTBSDINFO, 0, std::ptr::addr_of_mut!(info).cast(), size) };
    if n != size {
        return None;
    }
    let name = info.pbi_comm.iter().take_while(|c| **c != 0).map(|c| *c as u8).collect::<Vec<_>>();
    Some((info.pbi_ppid as i32, String::from_utf8_lossy(&name).into_owned()))
}

fn ancestors() -> Vec<i32> {
    // SAFETY: liest nur.
    let mut pid = unsafe { libc::getppid() };
    let mut out = Vec::new();
    while pid > 1 && out.len() < PIDS_MAX {
        let Some((parent, name)) = proc_of(pid) else { break };
        if !out.is_empty() || !SHELLS.contains(&name.as_str()) {
            out.push(pid);
        }
        pid = parent;
    }
    out
}

/// Die Nachricht an die App: das Signal, dazu wo es herkommt.
pub fn message(s: &Signal, pane: Option<Pane>) -> String {
    let mut v = serde_json::to_value(s).unwrap_or_default();
    if let (Some(p), Some(map)) = (pane, v.as_object_mut()) {
        map.insert("rex".into(), serde_json::to_value(p).unwrap_or_default());
    }
    v.to_string()
}

/// Was in einer Nachricht steht.
pub fn read(bytes: &[u8]) -> Option<(Signal, Option<Pane>)> {
    let pane = serde_json::from_slice::<Tagged>(bytes).ok().and_then(|t| t.rex).filter(Pane::valid);
    Signal::decode(bytes).map(|s| (s, pane))
}

/// Schickt an die laufende App; läuft keine, passiert nichts.
pub fn send(s: &Signal, pane: Option<Pane>) {
    let Ok(mut stream) = UnixStream::connect(socket_path()) else { return };
    let _ = stream.set_write_timeout(Some(Duration::from_secs(1)));
    let _ = stream.write_all(message(s, pane).as_bytes());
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
    if let Some(s) = signal_of(args, std::io::stdin().lock()) {
        let pane = Pane::from_env(|k| std::env::var(k).ok(), ancestors);
        send(&Signal { at, ..s }, pane);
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
pub fn listen(deliver: impl Fn(Signal, Option<Pane>) + Send + 'static) -> std::io::Result<()> {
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
                if let Some((s, pane)) = read(&bytes) {
                    deliver(s, pane);
                }
            }
        }
    })?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use notchi_core::agent::Act;

    fn args(a: &[&str]) -> Vec<String> {
        a.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn a_hook_from_stdin_and_a_plain_event_become_signals() {
        let json = br#"{"hook_event_name":"PreToolUse","tool_name":"Edit","session_id":"a","cwd":"/x/demo"}"#;
        let s = signal_of(&args(&["--helper", "claude"]), &json[..]).unwrap();
        assert_eq!((s.act, s.folder.as_str()), (Act::Write, "demo"));
        let s = signal_of(&args(&["--helper", "bot", "--event", "done", "--folder", "/y/z"]), &b""[..]).unwrap();
        assert_eq!((s.act, s.folder.as_str()), (Act::Done, "z"));
        assert_eq!(signal_of(&args(&["--helper", "claude"]), &b"kein json"[..]), None);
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
        let m = message(&s, Some(pane.clone()));
        assert!(m.len() < MESSAGE_MAX as usize);
        assert_eq!(read(m.as_bytes()), Some((s.clone(), Some(pane))));
        assert_eq!(read(s.encode().as_bytes()), Some((s, None)));
        assert_eq!(Signal::decode(m.as_bytes()).map(|x| x.folder), Some("demo".to_string()));
    }

    #[test]
    fn the_parents_skip_the_hook_shells() {
        let p = ancestors();
        assert!(!p.is_empty() && p.iter().all(|p| *p > 1) && p.len() <= PIDS_MAX);
    }
}
