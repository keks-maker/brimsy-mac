//! Ein Zip aus Dateien der Ablage, neben der ersten. Namen, Tar-Köpfe und das
//! UTF-8-Kennzeichen kommen aus `core/src/zipping.rs`; wie im Original liest
//! `bsdtar` ein hier gebautes Tar mit Platzhalter-Namen, und die echten werden
//! danach ins Zip geschrieben. Verknüpfungen bleiben Verknüpfungen, verfolgt
//! wird keine. Nichts wird überschrieben oder verändert.

use crate::events::{AppEvent, EventSink};
use notchi_core::zipping::{
    names_inside, numbered, padding, put_names, tar_header, zip_name, Entry, BLOCK, TAR_END,
};
use std::ffi::c_void;
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufWriter, Read, Write};
use std::os::unix::ffi::OsStrExt;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};
use std::time::UNIX_EPOCH;

/// Der Anfang der Zwischendatei neben dem Ziel.
const PART: &str = ".brimsy-";
/// So lang passt ein Verweisziel in den Tar-Kopf selbst.
const LINK_FIELD: usize = 100;

/// `work`: Ordner für den Vermerk, welche Zwischendatei gerade entsteht.
pub(super) fn start(paths: Vec<String>, many: &'static str, work: PathBuf, sink: EventSink) {
    let spawned = std::thread::Builder::new().name("zip".into()).spawn(move || {
        let made = make(&paths, many, &work);
        let name = made.as_deref().and_then(Path::file_name).map(|n| n.to_string_lossy().into_owned());
        sink.send(AppEvent::Zip { name: name.unwrap_or_default(), path: made });
    });
    if let Err(e) = spawned {
        crate::pwarn!("zip: no thread: {e}");
    }
}

/// Wurde Brimsy mitten im Packen beendet, liegt die Zwischendatei noch da.
pub(super) fn sweep(work: &Path) {
    for note in fs::read_dir(work).into_iter().flatten().flatten() {
        let name = note.file_name().to_string_lossy().into_owned();
        if !(name.starts_with("zip-") && name.ends_with(".part")) {
            continue;
        }
        if let Ok(left) = fs::read(note.path()) {
            let left = Path::new(std::ffi::OsStr::from_bytes(&left));
            let ours = left.file_name().is_some_and(|n| {
                let n = n.to_string_lossy();
                n.starts_with(PART) && n.ends_with(".zip")
            });
            if ours {
                let _ = fs::remove_file(left);
            }
        }
        let _ = fs::remove_file(note.path());
    }
}

/// Der Pfad des fertigen Zips; `None`: nichts entstanden.
pub(super) fn make(paths: &[String], many: &str, work: &Path) -> Option<PathBuf> {
    static RUN: AtomicU32 = AtomicU32::new(0);
    let tag = format!("{}-{}", std::process::id(), RUN.fetch_add(1, Ordering::Relaxed));
    make_as(paths, many, work, &tag)
}

/// `tag` unterscheidet Zwischendatei und Vermerk dieses Laufs.
fn make_as(paths: &[String], many: &str, work: &Path, tag: &str) -> Option<PathBuf> {
    // Ohne Schrägstrich am Ende: sonst wäre schon die Frage nach ihr gefolgt.
    let paths: Vec<PathBuf> = paths.iter().map(|p| Path::new(p).components().collect()).collect();
    let target = paths.first()?.parent()?;
    // Erst unter eigenem Namen, dann in einem Schritt an den freien.
    let part = target.join(format!("{PART}{tag}.zip"));
    let note = work.join(format!("zip-{tag}.part"));
    let done = gather(&paths, many, &part).and_then(|(list, name)| {
        // Gibt es sie schon, ist sie fremd: dann wird nichts gelöscht.
        let file = OpenOptions::new().read(true).write(true).create_new(true).open(&part)?;
        // Erst jetzt der Vermerk: `sweep` löscht, was darin steht.
        let _ = fs::create_dir_all(work).and_then(|()| fs::write(&note, part.as_os_str().as_bytes()));
        let done = write(&list, file).and_then(|()| publish(&part, target, &name));
        // Umbenannt ist sie nicht mehr da, und was nun so heißt, ist fremd.
        if !matches!(done, Ok((_, true))) {
            let _ = fs::remove_file(&part);
        }
        let _ = fs::remove_file(&note);
        done.map(|(to, _)| to)
    });
    done.map_err(|e| crate::pwarn!("shelf: no zip ({:?})", e.kind())).ok()
}

enum Kind {
    File,
    Folder,
    /// Wohin die Verknüpfung zeigt.
    Link(Vec<u8>),
}

struct Item {
    path: PathBuf,
    entry: Entry,
    kind: Kind,
    meta: fs::Metadata,
}

/// Was ins Zip soll, und der Name, den es bekommen soll. Bleibt nichts übrig
/// (nur Sonderdateien gewählt), gibt es kein Zip.
fn gather(paths: &[PathBuf], many: &str, part: &Path) -> io::Result<(Vec<Item>, String)> {
    let mut chosen = Vec::new();
    for p in paths {
        let name = p.file_name().and_then(|n| n.to_str()).ok_or(io::ErrorKind::InvalidInput)?;
        chosen.push((composed(name), fs::symlink_metadata(p)?.is_dir()));
    }
    let mut list = Vec::new();
    for (path, name) in paths.iter().zip(names_inside(&chosen)) {
        collect(path, name, part, &mut list)?;
    }
    if list.is_empty() {
        return Err(io::ErrorKind::InvalidInput.into());
    }
    Ok((list, zip_name(&chosen, many)))
}

/// Schreibt `list` als Zip in die leere Datei.
fn write(list: &[Item], mut file: File) -> io::Result<()> {
    let mut tar = Command::new("/usr/bin/bsdtar")
        .args(["-c", "--format", "zip", "-b", "1", "-f", "-", "@-"])
        .env_remove("TAR_READER_OPTIONS")
        .env_remove("TAR_WRITER_OPTIONS")
        .env("LC_ALL", "en_US.UTF-8")
        .stdin(Stdio::piped())
        .stdout(file.try_clone()?)
        .stderr(Stdio::null())
        .spawn()?;
    let sent = match tar.stdin.take() {
        Some(pipe) => send(list, BufWriter::with_capacity(1 << 17, pipe)),
        None => Err(io::ErrorKind::BrokenPipe.into()),
    };
    if sent.is_err() {
        let _ = tar.kill();
    }
    let ended = tar.wait()?;
    sent?;
    if !ended.success() {
        return Err(io::Error::other("bsdtar failed"));
    }
    let entries: Vec<Entry> = list.iter().map(|i| i.entry.clone()).collect();
    let end = put_names(&mut file, &entries)?;
    file.set_len(end)?;
    file.sync_all()
}

/// `path` und alles darin, ohne einer Verknüpfung zu folgen.
fn collect(path: &Path, name: String, part: &Path, list: &mut Vec<Item>) -> io::Result<()> {
    // Ein Stapel statt Aufrufen: es gibt sehr tiefe Ordner.
    let mut wait = vec![(path.to_path_buf(), name)];
    while let Some((path, name)) = wait.pop() {
        let meta = fs::symlink_metadata(&path)?;
        let kind = if meta.is_symlink() {
            let to = fs::read_link(&path)?.into_os_string();
            Kind::Link(to.to_str().map_or_else(|| to.as_bytes().to_vec(), |t| composed(t).into_bytes()))
        } else if meta.is_dir() {
            let mut inside = Vec::new();
            for f in fs::read_dir(&path)? {
                let f = f?;
                // Nach dem Namen: der Pfad kann anders geschrieben sein.
                if part.file_name() == Some(&f.file_name()) {
                    continue;
                }
                let own = f.file_name().into_string().map_err(|_| io::ErrorKind::InvalidData)?;
                inside.push((f.path(), format!("{name}/{}", composed(&own))));
            }
            // Rückwärts, damit der Stapel sie der Reihe nach hergibt.
            inside.sort_by(|a, b| b.1.cmp(&a.1));
            wait.extend(inside);
            Kind::Folder
        } else if meta.is_file() {
            Kind::File
        } else {
            // Sockets und Rohre haben keinen Inhalt.
            continue;
        };
        let entry = Entry { name, folder: matches!(kind, Kind::Folder) };
        list.push(Item { path, entry, kind, meta });
    }
    Ok(())
}

/// Gibt `bsdtar` alles aus `list` als Tar.
fn send(list: &[Item], mut out: impl Write) -> io::Result<()> {
    for Item { path, entry, kind, meta } in list {
        let secs = meta.modified().ok().and_then(|t| t.duration_since(UNIX_EPOCH).ok()).map_or(0, |d| d.as_secs());
        let mode = meta.permissions().mode() & 0o777;
        match kind {
            Kind::Folder => out.write_all(&header(entry, 0, secs, mode, None))?,
            Kind::Link(to) => out.write_all(&header(entry, 0, secs, mode, Some(to)))?,
            Kind::File => {
                // Ist daraus inzwischen eine Verknüpfung geworden, scheitert das.
                let file = OpenOptions::new().read(true).custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK).open(path)?;
                let size = opened_size(&file)?;
                out.write_all(&header(entry, size, secs, mode, None))?;
                // Wächst sie beim Lesen, was sie hatte; schrumpft sie, gilt es nicht.
                if io::copy(&mut file.take(size), &mut out)? != size {
                    return Err(io::ErrorKind::UnexpectedEof.into());
                }
                out.write_all(&TAR_END[..padding(size)])?;
            }
        }
    }
    out.write_all(&TAR_END)?;
    out.flush()
}

fn opened_size(file: &File) -> io::Result<u64> {
    let meta = file.metadata()?;
    match meta.is_file() {
        true => Ok(meta.len()),
        false => Err(io::ErrorKind::InvalidData.into()),
    }
}

/// Der Kopf aus `core`, dazu die Rechte des Macs und bei `link` die
/// Verknüpfung.
fn header(entry: &Entry, size: u64, mtime: u64, mode: u32, link: Option<&[u8]>) -> Vec<u8> {
    let mut out = tar_header(entry, size, mtime);
    let at = out.len() - BLOCK;
    out[at + 100..at + 107].copy_from_slice(format!("{mode:07o}").as_bytes());
    let mut before = Vec::new();
    if let Some(to) = link {
        out[at + 156] = b'2';
        let short = &to[..to.len().min(LINK_FIELD)];
        out[at + 157..at + 157 + short.len()].copy_from_slice(short);
        if to.len() > LINK_FIELD {
            before = long_link(to);
        }
    }
    seal(&mut out[at..]);
    before.extend(out);
    before
}

/// Ein langes Verweisziel geht in einem eigenen Eintrag voraus (GNU "K").
fn long_link(to: &[u8]) -> Vec<u8> {
    let size = to.len() as u64 + 1;
    let mut out = tar_header(&Entry { name: "n".into(), folder: false }, size, 0);
    out[156] = b'K';
    seal(&mut out[..BLOCK]);
    out.extend(to);
    out.push(0);
    out.resize(out.len() + padding(size), 0);
    out
}

/// Die Prüfsumme eines geänderten Kopfes.
fn seal(block: &mut [u8]) {
    block[148..156].copy_from_slice(b"        ");
    let sum: u32 = block.iter().map(|c| u32::from(*c)).sum();
    block[148..156].copy_from_slice(format!("{sum:06o}\0 ").as_bytes());
}

#[repr(C)]
struct CfRange {
    from: isize,
    len: isize,
}

#[link(name = "CoreFoundation", kind = "framework")]
extern "C" {
    fn CFStringCreateMutable(alloc: *const c_void, max: isize) -> *mut c_void;
    fn CFStringAppendCharacters(s: *mut c_void, chars: *const u16, n: isize);
    fn CFStringNormalize(s: *mut c_void, form: isize);
    fn CFStringGetLength(s: *const c_void) -> isize;
    fn CFStringGetCharacters(s: *const c_void, range: CfRange, into: *mut u16);
    fn CFRelease(s: *const c_void);
}

/// In zusammengesetzter Form (NFC): der Mac kennt Namen auch zerlegt, Windows
/// zeigt und vergleicht sie so falsch.
fn composed(name: &str) -> String {
    const FORM_C: isize = 2;
    if name.is_ascii() {
        return name.to_string();
    }
    let units: Vec<u16> = name.encode_utf16().collect();
    // SAFETY: der String gehört uns bis `CFRelease`; `out` hat seine Länge.
    unsafe {
        let s = CFStringCreateMutable(std::ptr::null(), 0);
        if s.is_null() {
            return name.to_string();
        }
        CFStringAppendCharacters(s, units.as_ptr(), units.len() as isize);
        CFStringNormalize(s, FORM_C);
        let len = CFStringGetLength(s);
        let mut out = vec![0u16; len as usize];
        CFStringGetCharacters(s, CfRange { from: 0, len }, out.as_mut_ptr());
        CFRelease(s);
        String::from_utf16_lossy(&out)
    }
}

/// Der freie Name, und ob die Zwischendatei dafür umbenannt wurde.
fn publish(part: &Path, target: &Path, name: &str) -> io::Result<(PathBuf, bool)> {
    for n in 1..1000 {
        let to = target.join(numbered(name, false, n));
        match fs::hard_link(part, &to) {
            Ok(()) => return Ok((to, false)),
            Err(e) if e.kind() == io::ErrorKind::AlreadyExists => {}
            // Ohne harte Verknüpfungen (exFAT, Netzlaufwerk).
            Err(_) if fs::symlink_metadata(&to).is_err() => return fs::rename(part, &to).map(|()| (to, true)),
            Err(_) => {}
        }
    }
    Err(io::ErrorKind::AlreadyExists.into())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn folder(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("brimsy-zip-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn a_part_that_is_not_ours_stays_and_gets_no_note() {
        let dir = folder("foreign");
        let (file, part, work) = (dir.join("a.txt"), dir.join(".brimsy-t.zip"), dir.join("work"));
        fs::write(&file, "a").unwrap();
        fs::write(&part, "fremd").unwrap();
        assert_eq!(make_as(&[file.to_string_lossy().into_owned()], "Dateien", &work, "t"), None);
        sweep(&work);
        assert_eq!(fs::read_to_string(&part).unwrap(), "fremd");
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn only_a_pipe_gives_no_zip_but_an_empty_folder_does() {
        let dir = folder("empty");
        let (pipe, empty, work) = (dir.join("pipe"), dir.join("leer"), dir.join("work"));
        let at = std::ffi::CString::new(pipe.as_os_str().as_bytes()).unwrap();
        // SAFETY: ein gültiger, abgeschlossener Pfad.
        assert_eq!(unsafe { libc::mkfifo(at.as_ptr(), 0o600) }, 0);
        fs::create_dir(&empty).unwrap();
        let as_text = |p: &Path| vec![p.to_string_lossy().into_owned()];
        assert_eq!(make(&as_text(&pipe), "Dateien", &work), None);
        assert_eq!(fs::read_dir(&dir).unwrap().count(), 2, "nichts angelegt");
        assert!(make(&as_text(&empty), "Dateien", &work).is_some_and(|z| z.is_file()));
        let _ = fs::remove_dir_all(&dir);
    }
}
