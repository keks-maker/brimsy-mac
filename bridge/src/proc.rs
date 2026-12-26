//! Prozesse der Helfer: wer sie sind (PID und Startzeit, denn PIDs werden
//! wiederverwendet) und wann sie enden. Gewartet wird im Kern (kqueue), ohne
//! Timer und ohne Nachfragen.

use std::collections::HashSet;
use std::sync::Arc;

#[derive(Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct Proc {
    pub pid: i32,
    /// Beginn in Mikrosekunden seit 1970.
    pub start: u64,
}

/// `SZOMB` aus `sys/proc.h`: beendet, nur noch nicht abgeholt.
const ZOMBIE: u32 = 5;

fn info(pid: i32) -> Option<libc::proc_bsdinfo> {
    // SAFETY: eine leere Struktur, die der Kern füllt.
    let mut info: libc::proc_bsdinfo = unsafe { std::mem::zeroed() };
    let size = std::mem::size_of::<libc::proc_bsdinfo>() as i32;
    // SAFETY: der Zeiger hat `size` Bytes.
    let n = unsafe { libc::proc_pidinfo(pid, libc::PROC_PIDTBSDINFO, 0, std::ptr::addr_of_mut!(info).cast(), size) };
    (n == size).then_some(info)
}

/// Elternprozess und Name.
pub fn parent_of(pid: i32) -> Option<(i32, String)> {
    let info = info(pid)?;
    let name = info.pbi_comm.iter().take_while(|c| **c != 0).map(|c| *c as u8).collect::<Vec<_>>();
    Some((info.pbi_ppid as i32, String::from_utf8_lossy(&name).into_owned()))
}

impl Proc {
    /// Der laufende Prozess `pid`.
    pub fn of(pid: i32) -> Option<Proc> {
        let info = info(pid).filter(|i| pid > 1 && i.pbi_status != ZOMBIE)?;
        Some(Proc { pid, start: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec })
    }

    /// Läuft noch derselbe.
    pub fn alive(self) -> bool {
        Proc::of(self.pid) == Some(self)
    }

    /// Nach der Meldung, dass `pid` endete: er ist es, außer die PID gehört
    /// schon einem anderen.
    pub fn ended_as(self, pid: i32) -> bool {
        self.pid == pid && Proc::of(pid).is_none_or(|p| p == self)
    }
}

/// Stoppt den Wartenden.
const STOP: usize = 1;

fn change(kq: i32, ident: usize, filter: i16, flags: u16, fflags: u32) -> bool {
    let ev = libc::kevent { ident, filter, flags, fflags, data: 0, udata: std::ptr::null_mut() };
    // SAFETY: ein Eintrag, keine Antwort.
    unsafe { libc::kevent(kq, &ev, 1, std::ptr::null_mut(), 0, std::ptr::null()) == 0 }
}

/// Meldet das Ende beobachteter Prozesse.
pub struct Watch {
    kq: Option<i32>,
    pids: HashSet<i32>,
    ended: Arc<dyn Fn(i32) + Send + Sync>,
}

impl Watch {
    pub fn new(ended: Arc<dyn Fn(i32) + Send + Sync>) -> Self {
        Self { kq: None, pids: HashSet::new(), ended }
    }

    fn queue(&mut self) -> Option<i32> {
        if self.kq.is_none() {
            // SAFETY: legt nur eine Warteschlange an.
            let kq = unsafe { libc::kqueue() };
            if kq < 0 || !change(kq, STOP, libc::EVFILT_USER, libc::EV_ADD, 0) {
                return None;
            }
            let ended = self.ended.clone();
            std::thread::Builder::new().name("helper-exit".into()).spawn(move || wait(kq, &*ended)).ok()?;
            self.kq = Some(kq);
        }
        self.kq
    }

    /// Gibt es den Prozess nicht mehr, meldet sich nichts: dafür sieht die
    /// Engine beim nächsten Bild nach.
    pub fn add(&mut self, pid: i32) {
        if self.pids.contains(&pid) {
            return;
        }
        let Some(kq) = self.queue() else { return };
        if change(kq, pid as usize, libc::EVFILT_PROC, libc::EV_ADD | libc::EV_ONESHOT, libc::NOTE_EXIT) {
            self.pids.insert(pid);
        }
    }

    pub fn ended(&mut self, pid: i32) {
        self.pids.remove(&pid);
    }
}

impl Drop for Watch {
    fn drop(&mut self) {
        if let Some(kq) = self.kq {
            change(kq, STOP, libc::EVFILT_USER, 0, libc::NOTE_TRIGGER);
        }
    }
}

fn wait(kq: i32, ended: &(dyn Fn(i32) + Send + Sync)) {
    loop {
        // SAFETY: eine leere Struktur, die der Kern füllt.
        let mut ev: libc::kevent = unsafe { std::mem::zeroed() };
        // SAFETY: Platz für genau eine Antwort.
        let n = unsafe { libc::kevent(kq, std::ptr::null(), 0, &mut ev, 1, std::ptr::null()) };
        if n < 0 && std::io::Error::last_os_error().kind() == std::io::ErrorKind::Interrupted {
            continue;
        }
        if n != 1 || ev.filter != libc::EVFILT_PROC {
            break;
        }
        ended(ev.ident as i32);
    }
    // SAFETY: nur dieser Faden benutzt den Deskriptor noch.
    unsafe { libc::close(kq) };
}
