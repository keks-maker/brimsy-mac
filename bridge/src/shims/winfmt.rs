//! Datum und Uhrzeit wie `upstream/app/src/winfmt.rs`, ohne die Windows-API.

use notchi_core::datetime::LocalDateTime;
use notchi_core::i18n::{self, Lang};
use notchi_core::settings::{DateFormat, TimeFormat};
use std::sync::atomic::{AtomicBool, Ordering};

static TWELVE: AtomicBool = AtomicBool::new(false);

/// Ob der Mac die Uhr mit AM/PM schreibt.
pub fn set_twelve_hours(on: bool) {
    TWELVE.store(on, Ordering::Relaxed);
}

pub fn time_short(t: &LocalDateTime, f: TimeFormat) -> String {
    let twelve = match f {
        TimeFormat::System => TWELVE.load(Ordering::Relaxed),
        TimeFormat::H24 => false,
        _ => true,
    };
    if twelve {
        let h = (t.hour + 11) % 12 + 1;
        format!("{h}:{:02} {}", t.minute, if t.hour < 12 { "AM" } else { "PM" })
    } else {
        format!("{:02}:{:02}", t.hour, t.minute)
    }
}

pub fn date_short(t: &LocalDateTime) -> String {
    match i18n::lang() {
        Lang::En => format!("{}/{}/{}", t.month, t.day, t.year),
        Lang::De => format!("{:02}.{:02}.{}", t.day, t.month, t.year),
        _ => format!("{:02}/{:02}/{}", t.day, t.month, t.year),
    }
}

/// 0 ist Sonntag.
fn weekday(t: &LocalDateTime) -> usize {
    usize::from(t.weekday()) % 7
}

pub fn weekday_short(t: &LocalDateTime) -> String {
    let days = match i18n::lang() {
        Lang::De => ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"],
        Lang::Es => ["dom", "lun", "mar", "mié", "jue", "vie", "sáb"],
        Lang::Nl => ["zo", "ma", "di", "wo", "do", "vr", "za"],
        Lang::Fr => ["dim.", "lun.", "mar.", "mer.", "jeu.", "ven.", "sam."],
        Lang::En => ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"],
    };
    days[weekday(t)].to_string()
}

pub fn date_long(t: &LocalDateTime, f: DateFormat) -> String {
    let de = i18n::lang() == Lang::De;
    let days = if de {
        ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
    } else {
        ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    };
    let months = if de {
        ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
    } else {
        ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
    };
    let month = months[usize::from(t.month.clamp(1, 12) - 1)];
    let day_month = if de { format!("{}. {month}", t.day) } else { format!("{month} {}", t.day) };
    match f {
        DateFormat::Full => format!("{}, {day_month}", days[weekday(t)]),
        DateFormat::Short => {
            let m: String = month.chars().take(3).collect();
            if de {
                format!("{} {}. {m}", weekday_short(t), t.day)
            } else {
                format!("{} {m} {}", weekday_short(t), t.day)
            }
        }
        DateFormat::DayMonth => day_month,
        DateFormat::Numeric => date_short(t),
    }
}
