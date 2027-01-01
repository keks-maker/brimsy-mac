//! Wie `upstream/app/src/services/panels/agenda.rs`, soweit die Kalender es
//! brauchen: alle Termine zusammen und die Ortszeit. Statt der Kopien von
//! Rusty Files kommen die Termine der macOS-Kalender dazu.

use std::path::{Path, PathBuf};
use std::sync::{Mutex, PoisonError};

use notchi_core::datetime::Date;
use notchi_core::ical::{occurrences, parse, Event, Occurrence};
use notchi_core::panels::one_line;

/// Die Termine mit Uhrzeit aus den macOS-Kalendern, wie Swift sie zuletzt las.
static MAC: Mutex<Vec<Event>> = Mutex::new(Vec::new());

pub fn set_mac(found: &[Occurrence]) {
    *MAC.lock().unwrap_or_else(PoisonError::into_inner) = as_events(found);
}

/// Als iCal in Ortszeit, damit `core` sie wie alle anderen rechnet.
pub fn as_events(found: &[Occurrence]) -> Vec<Event> {
    let escape = |s: &str| s.replace('\\', "\\\\").replace(';', "\\;").replace(',', "\\,").replace('\r', "").replace('\n', "\\n");
    let mut text = String::from("BEGIN:VCALENDAR\n");
    for o in found {
        let Some(t) = o.time else { continue };
        text += &format!(
            "BEGIN:VEVENT\nSUMMARY:{}\nLOCATION:{}\nDTSTART:{:04}{:02}{:02}T{:02}{:02}00\nEND:VEVENT\n",
            escape(&o.title),
            escape(&o.place),
            o.day.year,
            o.day.month,
            o.day.day,
            t / 60,
            t % 60
        );
    }
    text += "END:VCALENDAR\n";
    parse(&text)
}

/// Die der eigenen Adressen und die von macOS; was in beiden steht, macht
/// `occurrences` zu einem.
pub fn everything() -> Vec<Event> {
    let mut out = super::calendars::events();
    out.extend(MAC.lock().unwrap_or_else(PoisonError::into_inner).iter().cloned());
    out
}

/// Kopien von Rusty Files gibt es auf dem Mac nicht.
pub fn files(_dir: &Path) -> Vec<PathBuf> {
    Vec::new()
}

/// Für den Kalender: die Tage von macOS samt denen der eigenen Adressen, wie
/// `Agenda::read` des Originals (auch der gewählte Tag eines anderen Monats),
/// jedes nur einmal.
pub fn merged(mac: Vec<Occurrence>, own: &[Event], (from, to, day): (Date, Date, Date)) -> Vec<Occurrence> {
    // Wie die Texte aus iCal, sonst steht derselbe Termin zweimal da.
    let tidy = |o: Occurrence| Occurrence { title: one_line(&o.title), place: one_line(&o.place), ..o };
    let mut out: Vec<_> = mac.into_iter().map(tidy).collect();
    out.extend(occurrences(own, from, to, &local));
    if !(from..=to).contains(&day) {
        out.extend(occurrences(own, day, day, &local));
    }
    out.sort_by(|a, b| (a.day, a.time, &a.title, &a.place).cmp(&(b.day, b.time, &b.title, &b.place)));
    out.dedup();
    out
}

/// Von UTC in die Ortszeit dieses Macs.
pub fn local(day: Date, minute: u16) -> (Date, u16) {
    let t = crate::clock::local((day.days() * 1440 + i64::from(minute)) * 60);
    (Date::of(&t), u16::from(t.hour) * 60 + u16::from(t.minute))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn feed(lines: &str) -> Vec<Event> {
        parse(&format!("BEGIN:VCALENDAR\nBEGIN:VEVENT\n{lines}\nEND:VEVENT\nEND:VCALENDAR"))
    }

    fn d(day: u8) -> Date {
        Date { year: 2026, month: 12, day }
    }

    fn mac(day: u8, time: Option<u16>, title: &str, place: &str) -> Occurrence {
        Occurrence { day: d(day), time, title: title.into(), place: place.into() }
    }

    #[test]
    fn what_both_sources_have_shows_once() {
        let mut own = feed("SUMMARY:Choir\\, big\nLOCATION:Hall\nDTSTART:20261203T190000\nRRULE:FREQ=WEEKLY;COUNT=3");
        own.extend(feed("SUMMARY:Holiday\nDTSTART;VALUE=DATE:20261204"));
        let from_mac = vec![mac(3, Some(19 * 60), "Choir, big", "Hall"), mac(4, None, "Holiday", ""), mac(5, Some(600), "Dentist", "")];
        let all = merged(from_mac, &own, (d(1), d(12), d(17)));
        let shown: Vec<(u8, &str)> = all.iter().map(|o| (o.day.day, o.title.as_str())).collect();
        assert_eq!(shown, [(3, "Choir, big"), (4, "Holiday"), (5, "Dentist"), (10, "Choir, big"), (17, "Choir, big")]);
    }

    #[test]
    fn breaks_and_spaces_in_a_mac_text_do_not_double_it() {
        let long = "x".repeat(250);
        let own = feed(&format!("SUMMARY:Lunch \nLOCATION:Praxis\\nHauptstr. 1\nDTSTART:20261203T120000\nEND:VEVENT\nBEGIN:VEVENT\nSUMMARY:{long}\nDTSTART:20261203T130000"));
        let from_mac = vec![mac(3, Some(720), "Lunch ", "Praxis\nHauptstr. 1"), mac(3, Some(780), &long, "")];
        let all = merged(from_mac, &own, (d(1), d(12), d(3)));
        assert_eq!(all.len(), 2, "{all:?}");
        assert_eq!((all[0].title.as_str(), all[0].place.as_str()), ("Lunch", "Praxis Hauptstr. 1"));
    }

    #[test]
    fn a_mac_appointment_survives_the_way_through_ical() {
        let title = "a;b,c\\d";
        let list = occurrences(&as_events(&[mac(3, Some(615), title, "x, y"), mac(3, None, "all day", "")]), d(3), d(3), &local);
        assert_eq!(list, [mac(3, Some(615), title, "x, y")]);
    }
}
