//! Wie `upstream/app/src/clock.rs`; die Zeit gibt die Oberfläche vor.

use notchi_core::datetime::LocalDateTime;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Mutex;
use std::time::Instant;

static NOW: AtomicU64 = AtomicU64::new(0);
static WALL: AtomicU64 = AtomicU64::new(0);
/// Wann die Zeit zuletzt gesetzt wurde.
static SET_AT: Mutex<Option<Instant>> = Mutex::new(None);

/// Die Zeit setzt die Oberfläche bei jedem Aufruf (Tests und Bilder geben
/// sie vor).
pub fn set(mono: f64, wall: f64) {
    NOW.store(mono.to_bits(), Ordering::Relaxed);
    WALL.store(wall.to_bits(), Ordering::Relaxed);
    *SET_AT.lock().unwrap_or_else(|e| e.into_inner()) = Some(Instant::now());
}

/// Zwischen zwei Bildern (in Ruhe auch Minuten) steht die Zeit still; vor
/// einem Befehl läuft sie nach, sonst wäre eine Anzeige schon abgelaufen.
pub fn catch_up() {
    let mut at = SET_AT.lock().unwrap_or_else(|e| e.into_inner());
    let Some(before) = *at else { return };
    let passed = before.elapsed().as_secs_f64();
    *at = Some(Instant::now());
    NOW.store((mono() + passed).to_bits(), Ordering::Relaxed);
    let wall = f64::from_bits(WALL.load(Ordering::Relaxed));
    if wall > 0.0 {
        WALL.store((wall + passed).to_bits(), Ordering::Relaxed);
    }
}

/// Als wären seit dem letzten Bild `secs` Sekunden vergangen.
#[cfg(test)]
pub fn age(secs: f64) {
    let mut at = SET_AT.lock().unwrap_or_else(|e| e.into_inner());
    *at = at.and_then(|t| t.checked_sub(std::time::Duration::from_secs_f64(secs)));
}

pub fn mono() -> f64 {
    f64::from_bits(NOW.load(Ordering::Relaxed))
}

/// Unix-Zeit mit Bruchteil (Pomodoro).
pub fn wall() -> f64 {
    match f64::from_bits(WALL.load(Ordering::Relaxed)) {
        w if w > 0.0 => w,
        _ => std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0.0, |d| d.as_secs_f64()),
    }
}

pub fn unix_now() -> i64 {
    wall() as i64
}

/// Seit wann der Nutzer angemeldet ist (Eintrag "console" von macOS); ohne
/// ihn zählen die Erinnerungen ab der Uhrzeit der Vorgabe.
#[cfg(not(test))]
pub fn signed_in() -> Option<LocalDateTime> {
    let mut at = None;
    // SAFETY: die Einträge gehören libc und werden sofort gelesen; gerufen wird
    // nur beim Start, auf einem Thread.
    unsafe {
        libc::setutxent();
        loop {
            let e = libc::getutxent();
            if e.is_null() {
                break;
            }
            let line: Vec<u8> = (*e).ut_line.iter().take_while(|c| **c != 0).map(|c| *c as u8).collect();
            if (*e).ut_type == libc::USER_PROCESS && line == b"console" {
                at = Some(local((*e).ut_tv.tv_sec as i64));
            }
        }
        libc::endutxent();
    }
    at
}

/// Die Prüfungen geben die Zeit vor; die echte Anmeldung hat darin nichts zu suchen.
#[cfg(test)]
pub fn signed_in() -> Option<LocalDateTime> {
    None
}

/// Ortszeit zu `unix`.
pub fn local(unix: i64) -> LocalDateTime {
    let t = unix as libc::time_t;
    // SAFETY: `tm` ist nur Zahlen und ein Zeiger, den niemand liest.
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    unsafe { libc::localtime_r(&t, &mut tm) };
    LocalDateTime {
        year: tm.tm_year + 1900,
        month: tm.tm_mon as u8 + 1,
        day: tm.tm_mday as u8,
        hour: tm.tm_hour as u8,
        minute: tm.tm_min as u8,
        second: tm.tm_sec.min(59) as u8,
    }
}

pub fn local_now() -> LocalDateTime {
    local(unix_now())
}
