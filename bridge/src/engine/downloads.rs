//! Der Ordner Downloads, solange "Downloads auf die Ablage" an ist (wie
//! `services/downloads.rs` des Originals). Swift meldet nur, dass sich im
//! Ordner etwas getan hat; hier wird er mit dem letzten Stand verglichen, und
//! was eine fertige Datei ist, entscheidet `notchi_core::downloads`. Keine
//! Datei wird geöffnet, verschoben oder gelöscht.

use super::Engine;
use crate::clock;
use crate::state::PeekKind;
use notchi_core::downloads::{Arrivals, Change, Look, FRESH_S};
use notchi_core::settings::Settings;
use notchi_core::shelf::{path_name, DropVerdict};
use std::collections::{HashMap, HashSet};
use std::ffi::CString;
use std::os::macos::fs::MetadataExt;
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::DirEntryExt;
use std::path::{Path, PathBuf};

/// Wie oft die gerade angekommenen angesehen werden (s); nur solange welche da sind.
const LOOK_S: f64 = 0.5;
const UF_HIDDEN: u32 = 0x8000;

pub(super) struct Watch {
    dir: PathBuf,
    /// Der letzte Stand: Inode zu Name. So ist eine Umbenennung zu erkennen.
    seen: HashMap<u64, String>,
    arrivals: Arrivals,
    look_at: f64,
}

/// Ohne versteckte Namen: was aus einem solchen kommt, ist damit neu.
fn listing(dir: &Path) -> std::io::Result<HashMap<u64, String>> {
    Ok(std::fs::read_dir(dir)?
        .flatten()
        .map(|f| (f.ino(), f.file_name().to_string_lossy().into_owned()))
        .filter(|(_, n)| !n.starts_with('.'))
        .collect())
}

/// Was sich zwischen zwei Ständen getan hat.
fn changes(old: &HashMap<u64, String>, new: &HashMap<u64, String>) -> Vec<Change> {
    let before: HashSet<&str> = old.values().map(String::as_str).collect();
    let now: HashSet<&str> = new.values().map(String::as_str).collect();
    let mut out: Vec<Change> = old
        .iter()
        .filter(|(ino, n)| !new.contains_key(ino) && !now.contains(n.as_str()))
        .map(|(_, n)| Change::Removed(n.clone()))
        .collect();
    for (ino, name) in new {
        match old.get(ino) {
            Some(was) if was == name => {}
            Some(was) => out.push(Change::Renamed { from: was.clone(), to: name.clone() }),
            None => {
                // Safari lädt in ein Paket "name.download" und nimmt die Datei
                // am Ende heraus: auch das ist ein Umbenennen.
                let package = format!("{name}.download");
                out.push(if before.contains(package.as_str()) {
                    Change::Renamed { from: package, to: name.clone() }
                } else {
                    Change::Added(name.clone())
                });
            }
        }
    }
    out
}

fn xattr(path: &Path, name: &str, into: &mut [u8]) -> Option<usize> {
    let (path, name) = (CString::new(path.as_os_str().as_bytes()).ok()?, CString::new(name).ok()?);
    let buf = if into.is_empty() { std::ptr::null_mut() } else { into.as_mut_ptr().cast() };
    // SAFETY: beide Namen enden mit 0, `buf` hat `into.len()` Platz.
    let n = unsafe { libc::getxattr(path.as_ptr(), name.as_ptr(), buf, into.len(), 0, 0) };
    usize::try_from(n).ok()
}

/// Die Quarantäne "0081;Zeit;Programm;UUID" trägt das Bit 1 nur bei Geladenem;
/// was ein Programm in seiner Sandbox selbst schreibt, hat es nicht.
fn quarantine_is_download(value: &str) -> bool {
    value.split(';').next().and_then(|f| u32::from_str_radix(f, 16).ok()).is_some_and(|f| f & 1 != 0)
}

/// Die Herkunft aus dem Netz, wie die Marke unter Windows.
fn from_web(path: &Path) -> bool {
    let mut buf = [0u8; 256];
    xattr(path, "com.apple.metadata:kMDItemWhereFroms", &mut []).is_some()
        || xattr(path, "com.apple.quarantine", &mut buf)
            .is_some_and(|n| quarantine_is_download(&String::from_utf8_lossy(&buf[..n])))
}

/// `None`: nichts für die Ablage (Ordner und Pakete, Verstecktes, Fehlendes).
fn look(path: &Path) -> Option<Look> {
    let m = std::fs::metadata(path).ok()?;
    if !m.is_file() || m.st_flags() & UF_HIDDEN != 0 {
        return None;
    }
    Some(Look {
        size: m.len(),
        from_web: from_web(path),
        // Mit verstellter Uhr kann das in der Zukunft liegen.
        fresh: m.modified().is_ok_and(|t| t.elapsed().map_or(true, |e| e.as_secs_f64() < FRESH_S)),
    })
}

impl Watch {
    /// `None`, wenn der Ordner nicht zu lesen ist. Was schon da ist, zählt nie.
    fn start(dir: PathBuf) -> Option<Self> {
        let seen = listing(&dir).ok()?;
        let arrivals = Arrivals::new(seen.values().cloned());
        Some(Self { dir, seen, arrivals, look_at: 0.0 })
    }

    fn rescan(&mut self, now: f64) {
        let Ok(next) = listing(&self.dir) else { return };
        let idle = !self.arrivals.busy();
        for c in changes(&self.seen, &next) {
            self.arrivals.feed(c, now);
        }
        self.seen = next;
        if idle {
            self.look_at = now;
        }
    }

    fn ready(&mut self, now: f64) -> Vec<String> {
        if !self.arrivals.busy() || now < self.look_at {
            return Vec::new();
        }
        self.look_at = now + LOOK_S;
        let dir = &self.dir;
        let done = self.arrivals.ready(now, |n| look(&dir.join(n)));
        done.iter().map(|n| dir.join(n).to_string_lossy().into_owned()).collect()
    }

    pub(super) fn next_look(&self) -> Option<f64> {
        self.arrivals.busy().then_some(self.look_at)
    }
}

/// Ob Downloads von selbst auf die Ablage gehen: nur mit ihrer Seite.
pub(super) fn shelf_takes_downloads(s: &Settings) -> bool {
    s.pages.shelf && s.shelf_downloads
}

impl Engine {
    /// Swift beobachtet den Ordner `dir` (oder, ohne, nichts mehr).
    pub(super) fn watch_downloads(&mut self, dir: Option<&str>) {
        let dir = dir.filter(|_| shelf_takes_downloads(&self.st.settings)).map(PathBuf::from);
        match dir {
            Some(d) if self.downloads.as_ref().is_some_and(|w| w.dir == d) => {}
            Some(d) => self.downloads = Watch::start(d),
            None => self.downloads = None,
        }
    }

    pub(super) fn downloads_changed(&mut self) {
        clock::catch_up();
        if let Some(w) = &mut self.downloads {
            w.rescan(clock::mono());
        }
    }

    pub(super) fn look_at_downloads(&mut self, now: f64) {
        let done = self.downloads.as_mut().map(|w| w.ready(now)).unwrap_or_default();
        if !done.is_empty() {
            self.add_downloads(done);
        }
    }

    /// Wie `add_downloads` in `app.rs`: was passt, auf die Ablage, und sagen.
    pub(super) fn add_downloads(&mut self, mut paths: Vec<String>) {
        let Some(first) = paths.first().filter(|_| shelf_takes_downloads(&self.st.settings)) else { return };
        let name = path_name(first);
        let kept = match self.st.store.shelf.verdict(&paths) {
            DropVerdict::Room(n) => {
                paths.truncate(n);
                true
            }
            DropVerdict::Keep(_) => true,
            DropVerdict::Full | DropVerdict::Nothing => false,
        };
        if kept {
            self.st.store.shelf.add_downloads(&paths, clock::local_now());
            self.refresh_shelf();
            self.save_store();
            if self.expanded && self.st.page == crate::pages::PageKind::Shelf {
                self.island.gulp();
            }
        }
        // Die, die passen: von den übrigen heißt es nicht, sie seien da.
        let more = paths.len() - 1;
        self.tell_download(PeekKind::Download { name, more, kept });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_download_carries_the_bit() {
        assert!(quarantine_is_download("0081;65000000;Chrome;X"));
        assert!(quarantine_is_download("0083;65000000;Safari;X"));
        assert!(!quarantine_is_download("0086;65000000;TextEdit;"));
        assert!(!quarantine_is_download("0082;65000000;Preview;"));
        assert!(!quarantine_is_download(""));
    }

    #[test]
    fn a_folder_is_compared_by_inode() {
        let old = HashMap::from([(1, "a.part".into()), (2, "a".into()), (3, "b.zip.download".into()), (4, "gone".into())]);
        let new = HashMap::from([(1, "a".into()), (9, "b.zip".into()), (8, "c".into())]);
        let mut got = changes(&old, &new);
        got.sort_by_key(|c| format!("{c:?}"));
        assert_eq!(
            got,
            [
                Change::Added("c".into()),
                Change::Removed("b.zip.download".into()),
                Change::Removed("gone".into()),
                Change::Renamed { from: "a.part".into(), to: "a".into() },
                Change::Renamed { from: "b.zip.download".into(), to: "b.zip".into() },
            ]
        );
    }
}
