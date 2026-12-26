//! Wie `upstream/app/src/clock.rs`; die Zeit gibt die Oberfläche vor.

use notchi_core::datetime::LocalDateTime;
use std::sync::atomic::{AtomicU64, Ordering};

static NOW: AtomicU64 = AtomicU64::new(0);
static WALL: AtomicU64 = AtomicU64::new(0);

/// Die Zeit setzt die Oberfläche bei jedem Aufruf (Tests und Bilder geben
/// sie vor).
pub fn set(mono: f64, wall: f64) {
    NOW.store(mono.to_bits(), Ordering::Relaxed);
    WALL.store(wall.to_bits(), Ordering::Relaxed);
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
