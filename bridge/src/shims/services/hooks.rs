//! Was die Kalender nur in Swift können: abrufen (`URLSession`) und
//! verschlüsseln (Schlüsselbund). Die App trägt beides ein, bevor sie die
//! Kalender startet; ohne Eintrag geht nichts ins Netz und nichts auf die Platte.

use std::ffi::c_void;
use std::sync::{Mutex, PoisonError};

/// Antwort: HTTP-Status (Rumpf, bei 3xx die ganze Zieladresse, über
/// `brimsy_bytes_put`), oder -1 Zeit um, -2 kein Netz, -3 zu groß, -4 sonst.
pub type FetchFn = extern "C" fn(url: *const u8, len: usize, timeout: f64, max: u64, out: *mut c_void) -> i32;
/// Ver- (`seal`) oder entschlüsselt; `false`: geht nicht.
pub type CryptFn = extern "C" fn(data: *const u8, len: usize, seal: bool, out: *mut c_void) -> bool;

static HOOKS: Mutex<Option<(FetchFn, CryptFn)>> = Mutex::new(None);

/// Wann zuletzt abgerufen wurde, nach der Uhr an der Wand.
static FETCHED: Mutex<f64> = Mutex::new(0.0);

/// Die echte Zeit, Schlaf mitgezählt: weder `Instant` noch die Uhr der
/// Oberfläche tun das zwischen zwei Bildern.
pub fn real_time() -> f64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0.0, |d| d.as_secs_f64())
}

pub fn fetched_at() -> f64 {
    *FETCHED.lock().unwrap_or_else(PoisonError::into_inner)
}

pub fn note_fetch(at: f64) {
    *FETCHED.lock().unwrap_or_else(PoisonError::into_inner) = at;
}

pub fn set(fetch: FetchFn, crypt: CryptFn) {
    *HOOKS.lock().unwrap_or_else(PoisonError::into_inner) = Some((fetch, crypt));
}

fn get() -> Option<(FetchFn, CryptFn)> {
    *HOOKS.lock().unwrap_or_else(PoisonError::into_inner)
}

pub fn fetch(url: &str, timeout: f64, max: u64) -> (i32, Vec<u8>) {
    let Some((f, _)) = get() else { return (-4, Vec::new()) };
    note_fetch(real_time());
    let mut out = Vec::new();
    let code = f(url.as_ptr(), url.len(), timeout, max, (&mut out as *mut Vec<u8>).cast());
    (code, out)
}

/// In den Prüfungen ersetzt `seal` sie.
#[cfg_attr(test, allow(dead_code))]
pub fn crypt(data: &[u8], seal: bool) -> Option<Vec<u8>> {
    let (_, f) = get()?;
    let mut out = Vec::new();
    f(data.as_ptr(), data.len(), seal, (&mut out as *mut Vec<u8>).cast()).then_some(out)
}

/// # Safety
/// `out` ist der Zeiger aus dem laufenden Aufruf, `data` zeigt auf `len` Byte.
#[no_mangle]
pub unsafe extern "C" fn brimsy_bytes_put(out: *mut c_void, data: *const u8, len: usize) {
    // SAFETY: laut Vertrag der `Vec` aus `fetch` oder `crypt`.
    let Some(out) = (unsafe { out.cast::<Vec<u8>>().as_mut() }) else { return };
    if !data.is_null() && len > 0 {
        out.extend_from_slice(unsafe { std::slice::from_raw_parts(data, len) });
    }
}
