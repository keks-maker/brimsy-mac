//! Das Foto beim Bildschirmausschnitt (`offer_snip`, `snip_cmd` in `app.rs`).
//!
//! Unter Windows kommt der Ausschnitt über die Zwischenablage; auf dem Mac legt
//! `screencapture` eine Datei ab, die die App meldet. Ihre Kopie liegt wie ein
//! kopiertes Bild im Verlauf, die Datei selbst bleibt, wo sie ist.

use super::Engine;
use crate::clock;
use crate::commands::SnipCmd;
use crate::image_text::Reading;
use crate::snip_peek::{Kept, Snip};
use crate::state::PeekKind;
use notchi_core::activity::{arrive, Incoming, Verdict};
use notchi_core::cliphist::ClipImage;
use notchi_core::t;
use serde_json::{json, Value};

/// Manches legt dasselbe Foto zweimal ab (zwei Bildschirme).
const SAME_S: f64 = 2.0;

impl Engine {
    pub(super) fn on_snip(&mut self, v: &Value) {
        let name = v["name"].as_str().unwrap_or("").to_string();
        let s = &self.st.settings;
        if !s.snip_notice {
            // Liegt dasselbe Bild schon im Verlauf, bleibt seine Datei.
            if !self.st.clips.images.iter().any(|c| c.name == name) {
                self.delete_clip_files([name]);
            }
            return;
        }
        // Meldung, Bearbeiten, Sichern und Text kopieren brauchen die Seite
        // Zwischenablage nicht. Ohne sie oder ohne „Bilder“ ist die Kopie nur
        // für die Meldung da und steht nicht im Verlauf.
        let history = s.pages.clipboard && s.clip_images;
        let (w, h) = (v["w"].as_u64().unwrap_or(0) as u32, v["h"].as_u64().unwrap_or(0) as u32);
        let hash = v["hash"].as_u64().unwrap_or(0);
        let offered = self.takes_snip(clock::mono());
        // Bleibt die stehende Meldung, braucht sie ihre Kopie noch.
        let standing = !offered && self.peek == Some(PeekKind::Snip) && self.st.snip.clip == self.snip_temp;
        if !standing {
            self.drop_snip_copy(true);
        }
        let added = history.then(|| self.add_clip_picture(w, h, hash, &name));
        let id = match added {
            Some(id) => id,
            None if offered => self.keep_for_notice(w, h, hash, name),
            // Keine Meldung und kein Verlauf: die Kopie braucht niemand.
            None => {
                if !self.st.clips.images.iter().any(|c| c.name == name) {
                    self.delete_clip_files([name]);
                }
                return;
            }
        };
        if history && self.tour_takes_snip(id) {
            return;
        }
        self.offer_snip(id, v["path"].as_str().unwrap_or(""), v["folder"].as_str().unwrap_or(""));
    }

    /// Die Kopie nur für die Meldung: nicht über `add_image`, das dafür ein
    /// altes Bild des Verlaufs verdrängen könnte.
    fn keep_for_notice(&mut self, w: u32, h: u32, hash: u64, name: String) -> u64 {
        self.snip_temps += 1;
        let id = (1 << 62) + self.snip_temps;
        self.st.clips.images.insert(0, ClipImage { id, at: clock::unix_now(), pinned: false, w, h, hash, name });
        self.snip_temp = Some(id);
        id
    }

    /// Räumt die Kopie weg, sobald die Meldung weg und nichts mehr daran zu
    /// lesen ist; `now` ohne darauf zu warten.
    pub(super) fn drop_snip_copy(&mut self, now: bool) {
        let Some(id) = self.snip_temp else { return };
        let mine = self.st.snip.clip == Some(id);
        if !now && mine && (self.peek == Some(PeekKind::Snip) || self.st.snip.read == Some(Reading::Busy)) {
            return;
        }
        self.snip_temp = None;
        let name = self.st.clips.image(id).map(|c| c.name.clone());
        self.st.clips.images.retain(|c| c.id != id);
        if let Some(name) = name.filter(|n| !self.st.clips.images.iter().any(|c| c.name == *n)) {
            self.delete_clip_files([name]);
        }
    }

    /// Ob ein Foto jetzt eine eigene Meldung bekommt.
    fn takes_snip(&self, now: f64) -> bool {
        let same = self.peek == Some(PeekKind::Snip) && now - self.st.snip.at < SAME_S;
        !same && arrive(self.covered(), self.showing(), Incoming::System) == Verdict::Show
    }

    fn offer_snip(&mut self, id: u64, path: &str, folder: &str) {
        let now = clock::mono();
        if !self.takes_snip(now) {
            return;
        }
        self.dismiss_peek();
        self.st.snip = Snip::new(now);
        self.st.snip.clip = Some(id);
        // Es liegt schon als Datei: nichts zu sichern.
        self.st.snip.saved = Kept::Done;
        self.snip_file = path.to_string();
        self.snip_folder = folder.to_string();
        self.snip_gone = false;
        self.snip_small = None;
        self.show_peek(PeekKind::Snip, false);
        let copy = self.clip_paths(&[id]);
        self.want_thumbs(copy);
    }

    /// Was die Meldung des Originals anders sagen muss: statt seines Ordners
    /// „Screenshots“ der, in dem die Datei liegt, an der abgelegten wie dort
    /// die Größe, und bei „Bearbeiten“ ohne Datei der Grund.
    pub(super) fn snip_labels(&self) -> Vec<(&'static str, String)> {
        let mut out = Vec::new();
        // Die zurückgeschriebene Datei ist kleiner als das Foto: das steht
        // statt „Gesichert“ da, mit den Maßen, die sie wirklich hat.
        if let Some((w, h)) = self.snip_small {
            let small = super::draw::own("Verkleinert", "Scaled down").to_string();
            out.push((t!("Guardado", "Saved"), small.clone()));
            out.push((t!("En el estante", "On the shelf"), small));
            out.push((t!("Capturas", "Screenshots"), format!("{w} × {h}")));
        } else if self.st.snip.shelved != Kept::No {
            if let Some(clip) = self.st.snip.clip.and_then(|id| self.st.clips.image(id)) {
                out.push((t!("Capturas", "Screenshots"), format!("{} × {}", clip.w, clip.h)));
            }
        } else if !self.snip_folder.is_empty() {
            out.push((t!("Capturas", "Screenshots"), self.snip_folder.clone()));
        }
        if self.snip_gone {
            out.push((t!("No se guardó", "Not saved"), super::draw::own("Datei nicht mehr da", "The file is gone").to_string()));
        }
        out
    }

    /// Die Datei des Fotos, solange sie noch da ist.
    fn snip_original(&self) -> Option<String> {
        std::path::Path::new(&self.snip_file).is_file().then(|| self.snip_file.clone())
    }

    pub(super) fn snip_cmd(&mut self, c: SnipCmd) {
        let Some(id) = self.st.snip.clip else { return };
        let Some(copy) = self.clip_paths(&[id]).pop() else { return };
        match c {
            SnipCmd::Edit => match self.snip_original() {
                Some(path) => {
                    self.request(json!({ "do": "open", "path": path }));
                    self.end_peek();
                }
                // Nie die Kopie im Cache: was darin geändert wird, geht beim
                // Aufräumen verloren. Die Meldung sagt, warum nichts aufgeht.
                None => {
                    self.snip_gone = true;
                    self.st.snip.saved = Kept::Failed;
                    self.st.snip.read_last = false;
                }
            },
            // Ist schon gesichert; fehlt die Datei inzwischen, kommt die
            // behaltene Kopie an ihre Stelle.
            SnipCmd::Save => {
                if self.snip_original().is_none() {
                    let to = std::path::Path::new(&self.snip_file).with_extension("png");
                    let back = std::fs::File::open(&copy).and_then(|mut from| write_back(&mut from, &to));
                    self.snip_gone = back.is_err();
                    self.st.snip.saved = if back.is_ok() { Kept::Done } else { Kept::Failed };
                    if back.is_ok() {
                        // Sehr große Fotos hat der Verlauf nur verkleinert.
                        let shot = self.st.clips.image(id).map(|clip| (clip.w, clip.h));
                        self.snip_small = png_size(std::path::Path::new(&copy)).filter(|size| shot.is_some_and(|(w, h)| size.0 < w as u32 || size.1 < h as u32));
                        self.snip_file = to.to_string_lossy().into_owned();
                    }
                }
            }
            SnipCmd::Shelve => {
                self.st.snip.read_last = false;
                let kept = self.snip_original().is_some_and(|path| {
                    self.st.store.shelf.add(std::slice::from_ref(&path), clock::local_now());
                    self.st.store.shelf.items.iter().any(|i| i.path == path)
                });
                self.st.snip.shelved = if kept { Kept::Done } else { Kept::Failed };
                if kept {
                    self.refresh_shelf();
                    self.save_store();
                }
            }
            SnipCmd::Read => {
                self.st.snip.read = Some(Reading::Busy);
                self.st.snip.read_last = true;
                self.request(json!({ "do": "ocr", "id": id, "path": copy }));
            }
        }
    }

    /// Was am Bild des Fotos gelesen wurde, auch an der Meldung.
    pub(super) fn snip_read(&mut self, id: u64, state: Reading) {
        if self.st.snip.clip == Some(id) && self.st.snip.read == Some(Reading::Busy) {
            self.st.snip.read = Some(state);
        }
    }
}

/// Schreibt die behaltene Kopie nach `to`, ohne etwas zu überschreiben: erst
/// daneben, dann umbenennen, damit ein Abbruch keine halbe Datei hinterlässt.
pub(super) fn write_back(from: &mut dyn std::io::Read, to: &std::path::Path) -> std::io::Result<()> {
    let name = to.file_name().unwrap_or_default().to_string_lossy();
    let part = to.with_file_name(format!(".{name}.brimsy-part"));
    let _ = std::fs::remove_file(&part);
    let done = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&part)
        .and_then(|mut file| std::io::copy(from, &mut file).and_then(|_| file.sync_all()))
        .and_then(|()| rename_new(&part, to));
    if done.is_err() {
        let _ = std::fs::remove_file(&part);
    }
    done
}

/// Umbenennen, das nichts ersetzt. Kann das Dateisystem das nicht, wird
/// vorher nachgesehen.
fn rename_new(from: &std::path::Path, to: &std::path::Path) -> std::io::Result<()> {
    use std::os::unix::ffi::OsStrExt;
    let c = |p: &std::path::Path| std::ffi::CString::new(p.as_os_str().as_bytes()).map_err(std::io::Error::other);
    let (a, b) = (c(from)?, c(to)?);
    // SAFETY: zwei nullterminierte Pfade, die bis nach dem Aufruf leben.
    if unsafe { libc::renamex_np(a.as_ptr(), b.as_ptr(), libc::RENAME_EXCL) } == 0 {
        return Ok(());
    }
    let why = std::io::Error::last_os_error();
    match why.raw_os_error() {
        Some(libc::ENOTSUP) if !to.exists() => std::fs::rename(from, to),
        _ => Err(why),
    }
}

/// Breite und Höhe laut Kopf einer PNG-Datei.
fn png_size(path: &std::path::Path) -> Option<(u32, u32)> {
    use std::io::Read;
    let mut head = [0u8; 24];
    std::fs::File::open(path).ok()?.read_exact(&mut head).ok()?;
    let word = |at: usize| u32::from_be_bytes([head[at], head[at + 1], head[at + 2], head[at + 3]]);
    head.starts_with(b"\x89PNG").then(|| (word(16), word(20)))
}
