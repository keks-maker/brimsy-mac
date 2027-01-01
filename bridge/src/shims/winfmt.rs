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
        Lang::Zh => format!("{}/{}/{}", t.year, t.month, t.day),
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
        Lang::Zh => ["周日", "周一", "周二", "周三", "周四", "周五", "周六"],
        Lang::En => ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"],
    };
    days[weekday(t)].to_string()
}

/// Die Worte der Tabellen der Vorlage; Spanisch und Englisch haben dort keine.
fn long_names(lang: Lang) -> ([&'static str; 7], [&'static str; 12]) {
    if let Some(n) = i18n::names(lang) {
        return (*n.weekdays, *n.months);
    }
    if lang == Lang::Es {
        (
            ["domingo", "lunes", "martes", "miércoles", "jueves", "viernes", "sábado"],
            ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre",
             "noviembre", "diciembre"],
        )
    } else {
        (
            ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"],
            ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
             "November", "December"],
        )
    }
}

pub fn date_long(t: &LocalDateTime, f: DateFormat) -> String {
    let lang = i18n::lang();
    let (days, months) = long_names(lang);
    let month = months[usize::from(t.month.clamp(1, 12) - 1)];
    let day_month = match lang {
        Lang::De => format!("{}. {month}", t.day),
        Lang::En => format!("{month} {}", t.day),
        Lang::Es => format!("{} de {month}", t.day),
        Lang::Nl | Lang::Fr => format!("{} {month}", t.day),
        Lang::Zh => format!("{month}{}日", t.day),
    };
    match f {
        // Chinesisch: erst der Monat, der Wochentag am Ende.
        DateFormat::Full if lang == Lang::Zh => format!("{day_month}{}", days[weekday(t)]),
        DateFormat::Short if lang == Lang::Zh => format!("{day_month} {}", weekday_short(t)),
        DateFormat::Full => format!("{}, {day_month}", days[weekday(t)]),
        DateFormat::Short => {
            let m: String = match i18n::names(lang).filter(|_| lang != Lang::De) {
                Some(n) => n.months_short[usize::from(t.month.clamp(1, 12) - 1)].to_string(),
                None => month.chars().take(3).collect(),
            };
            match lang {
                Lang::De => format!("{} {}. {m}", weekday_short(t), t.day),
                Lang::En => format!("{} {m} {}", weekday_short(t), t.day),
                _ => format!("{} {} {m}", weekday_short(t), t.day),
            }
        }
        DateFormat::DayMonth => day_month,
        DateFormat::Numeric => date_short(t),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn long_dates_in_every_language() {
        let t = LocalDateTime { year: 2026, month: 11, day: 3, hour: 9, minute: 0, second: 0 };
        for (lang, full, short) in [
            (Lang::En, "Tuesday, November 3", "Tue Nov 3"),
            (Lang::De, "Dienstag, 3. November", "Di 3. Nov"),
            (Lang::Es, "martes, 3 de noviembre", "mar 3 nov"),
            (Lang::Nl, "dinsdag, 3 november", "di 3 nov"),
            (Lang::Fr, "mardi, 3 novembre", "mar. 3 nov."),
            (Lang::Zh, "11月3日星期二", "11月3日 周二"),
        ] {
            let _scope = i18n::scoped(lang);
            assert_eq!((date_long(&t, DateFormat::Full), date_long(&t, DateFormat::Short)), (full.into(), short.into()));
        }
    }
}
