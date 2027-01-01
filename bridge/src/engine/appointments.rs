//! Kalender per iCal-Adresse und die Meldung vor dem Termin, wie in `app.rs`
//! des Originals. Holen und Ablegen macht `services/calendars.rs` der Vorlage
//! in ihrem eigenen Thread; die macOS-Kalender liefert Swift dazu.

use super::Engine;
use crate::clock;
use crate::events::{AppEvent, EventSink};
use crate::pages::panels::PanelsUi;
use crate::services::calendars::{self, State};
use crate::services::panels::agenda;
use crate::services::{hooks, seal};
use crate::state::PeekKind;
use notchi_core::appointments::{accept_address, due, id_of, upcoming, Refusal, Upcoming, MAX_CALENDARS};
use notchi_core::datetime::Date;
use notchi_core::hush::Caller;
use notchi_core::ical::{Event, Occurrence};
use notchi_core::panels::Kind;
use serde_json::{json, Value};
use std::sync::{Arc, Mutex, PoisonError};

/// Auch wenn sich nichts ändert, sind die zwei Tage irgendwann verbraucht
/// (`LOOK_AGAIN_S` der Vorlage).
const LOOK_AGAIN_S: f64 = 12.0 * 3600.0;

/// `RECENT` der Vorlage: so lange nach einem Abruf übergeht sie ein Anstoßen,
/// gemessen mit `Instant`, also ohne den Schlaf.
const RECENT_S: f64 = 120.0;

/// Der Schlüssel zu den Adressen: noch nie gebraucht, angefragt (vielleicht
/// steht der Dialog des Schlüsselbunds), da oder verweigert.
#[derive(Clone, Copy, Default, PartialEq, Eq, Debug)]
enum Key {
    #[default]
    Idle,
    Asking,
    There,
    Refused,
}

#[derive(Default)]
struct Door {
    key: Key,
    /// Eingegeben, während der Schlüssel noch fehlte; nur im Speicher.
    waiting: Vec<String>,
}

/// Die iCal-Adressen sind gewollt.
struct Keys {
    door: Arc<Mutex<Door>>,
    fetch: fn() -> bool,
    forward: EventSink,
}

impl Keys {
    fn door(&self) -> std::sync::MutexGuard<'_, Door> {
        self.door.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Holt den Schlüssel und darf dabei auf den User warten: deshalb nicht
    /// auf dem Hauptthread und bevor die Vorlage ihre Sperre nimmt. Ohne ihn
    /// läuft ihr Dienst nicht, denn sie hielte die Liste für leer und räumte
    /// die Kopien weg.
    fn ask(&self, notice: bool) {
        self.door().key = Key::Asking;
        let (door, fetch, forward) = (self.door.clone(), self.fetch, self.forward.clone());
        let run = move || {
            let there = fetch();
            if there {
                calendars::init(forward.clone(), false, notice);
            }
            let waiting = {
                let mut door = door.lock().unwrap_or_else(PoisonError::into_inner);
                door.key = if there { Key::There } else { Key::Refused };
                std::mem::take(&mut door.waiting)
            };
            if there {
                waiting.into_iter().for_each(calendars::add);
            }
            forward.send(AppEvent::Calendars);
        };
        if let Err(e) = std::thread::Builder::new().name("calendar-key".into()).spawn(run) {
            crate::pwarn!("calendars: no thread ({e})");
        }
    }
}

/// Ob schon eine Liste gespeichert ist (`list_path` der Vorlage).
fn kept() -> bool {
    crate::paths::data_dir().join("calendars").join("list.bin").is_file()
}

/// Wohin der Kalender-Thread meldet: er kennt nur das erste Ziel.
static TARGET: Mutex<Option<EventSink>> = Mutex::new(None);

#[derive(Default)]
pub(super) struct Appointments {
    /// Gesetzt in der App, nicht in den Prüfungen; der Dienst läuft erst mit
    /// dem Schlüssel.
    keys: Option<Keys>,
    /// Nach dem Aufwachen noch einmal anstoßen (echte Zeit).
    later: Option<f64>,
    upcoming: Vec<Upcoming>,
    again: Option<Upcoming>,
    /// Wann zuletzt nach den macOS-Terminen gefragt wurde (Uhr an der Wand).
    asked: f64,
    /// Die Tage, die der offene Kalender zeigt, und die Termine der Adressen
    /// dafür: einmal je Öffnen gelesen.
    pub(super) days: Option<(Date, Date, Date)>,
    own: Option<Vec<Event>>,
}

/// Was aus einer eingegebenen Adresse wurde.
pub const ADDED: i32 = 0;
pub const NOT_AN_ADDRESS: i32 = 1;
pub const NOT_SAFE: i32 = 2;
pub const TWICE: i32 = 3;
pub const FULL: i32 = 4;
pub const KEY_LOCKED: i32 = 5;

impl Engine {
    fn notice_on(&self) -> bool {
        self.st.settings.appointment_notice > 0
    }

    fn key_state(&self) -> Key {
        self.appointments.keys.as_ref().map_or(Key::Idle, |k| k.door().key)
    }

    fn service(&self) -> bool {
        self.key_state() == Key::There
    }

    /// Warum die Adressen gerade nicht zu lesen sind, und ob es welche gibt.
    pub(super) fn calendars_locked(&self) -> Value {
        match self.key_state() {
            Key::Asking => json!({ "why": "waiting", "kept": kept() }),
            Key::Refused => json!({ "why": "refused", "kept": kept() }),
            Key::Idle | Key::There => Value::Null,
        }
    }

    /// Ab jetzt die eingetragenen Adressen holen. Vorher trägt die App ein, wie
    /// (`brimsy_set_calendar_hooks`).
    pub fn start_calendars(&mut self) {
        self.start_calendars_with(|| seal::seal(b"").is_some());
    }

    /// Ohne gespeicherte Liste bleibt der Schlüsselbund unberührt, bis eine
    /// Adresse eingetragen wird.
    fn start_calendars_with(&mut self, fetch: fn() -> bool) {
        *TARGET.lock().unwrap_or_else(PoisonError::into_inner) = Some(self.sink());
        let forward = EventSink(Arc::new(|ev: AppEvent| {
            let target = TARGET.lock().unwrap_or_else(PoisonError::into_inner).clone();
            if let Some(sink) = target {
                sink.send(ev);
            }
        }));
        let keys = Keys { door: Arc::default(), fetch, forward };
        if kept() {
            keys.ask(self.notice_on());
        }
        self.appointments.keys = Some(keys);
        self.ask_mac_appointments();
    }

    /// Eine Adresse, wie sie eingegeben wurde. Sie bleibt nirgends stehen; fehlt
    /// der Schlüssel noch, wartet sie im Speicher auf ihn.
    pub fn add_calendar(&mut self, text: &str) -> i32 {
        let address = match accept_address(text) {
            Ok(a) => a,
            Err(Refusal::NotAnAddress) => return NOT_AN_ADDRESS,
            Err(Refusal::NotSafe) => return NOT_SAFE,
        };
        let Some(keys) = &self.appointments.keys else { return FULL };
        let (id, rows) = (id_of(&address), calendars::rows());
        let notice = self.notice_on();
        let mut door = keys.door();
        if rows.iter().any(|r| r.id == id) || door.waiting.iter().any(|a| id_of(a) == id) {
            return TWICE;
        }
        if rows.len() + door.waiting.len() >= MAX_CALENDARS {
            return FULL;
        }
        match door.key {
            Key::Refused => return KEY_LOCKED,
            Key::There => calendars::add(address),
            Key::Idle | Key::Asking => {
                let first = door.key == Key::Idle;
                door.waiting.push(address);
                drop(door);
                if first {
                    keys.ask(notice);
                }
                self.on_calendars();
                return ADDED;
            }
        }
        drop(door);
        self.on_calendars();
        ADDED
    }

    pub(super) fn remove_calendar(&mut self, id: &str) {
        if let Some(id) = u64::from_str_radix(id, 16).ok().filter(|_| self.service()) {
            calendars::remove(id);
            self.on_calendars();
        }
    }

    pub(super) fn calendars_json(&self) -> Value {
        let rows = if self.service() { calendars::rows() } else { Vec::new() };
        rows.into_iter()
            .map(|r| {
                let state = match r.state {
                    State::Waiting => "waiting",
                    State::Fine => "fine",
                    State::Failed { copy: true } => "failed_copy",
                    State::Failed { copy: false } => "failed",
                };
                json!({ "id": format!("{:016x}", r.id), "name": r.name, "state": state })
            })
            .collect()
    }

    /// Die Liste oder eine Kopie ist anders: Einstellungen und Kalender neu.
    pub(super) fn on_calendars(&mut self) {
        // Der Schalter kann sich bewegt haben, während der Schlüssel fehlte.
        if self.service() {
            calendars::set_notice(self.notice_on());
        }
        self.rev.set(self.rev.get().wrapping_add(1));
        self.appointments.own = None;
        if let (Some(Kind::Calendar), Some((from, to, day))) = (self.st.panel, self.appointments.days) {
            self.request(json!({ "do": "agenda", "from": from, "to": to, "day": day }));
        }
    }

    /// Was macOS für die gezeigten Tage fand, samt den eigenen Adressen.
    pub(super) fn with_own_calendars(&mut self, mac: Vec<Occurrence>) -> Vec<Occurrence> {
        let Some(days) = self.appointments.days else { return mac };
        let service = self.service();
        let own = self.appointments.own.get_or_insert_with(|| if service { calendars::events() } else { Vec::new() });
        agenda::merged(mac, own, days)
    }

    /// Der Kalender mit diesem Tag; was er zeigt, wird neu gelesen.
    pub(super) fn show_calendar_day(&mut self, day: Date) {
        self.st.ui.panels = PanelsUi::open_at(day);
        self.appointments.own = None;
        self.appointments.days = Some((day, day, day));
        self.request(json!({ "do": "agenda", "from": day, "to": day }));
    }

    /// Ein Klick auf die Meldung: der Kalender an ihrem Tag.
    pub(super) fn open_calendar_at(&mut self, day: Date) {
        self.end_peek();
        if self.terminal_focused() {
            return;
        }
        if !self.expanded {
            self.expand();
        }
        if self.expanded {
            self.planner_open = false;
            self.st.panel = Some(Kind::Calendar);
            self.show_calendar_day(day);
        }
    }

    pub(super) fn notice_changed(&mut self) {
        if self.service() {
            calendars::set_notice(self.notice_on());
        }
        if self.notice_on() {
            self.ask_mac_appointments();
        } else {
            self.appointments.upcoming.clear();
            self.appointments.again = None;
            if matches!(self.peek, Some(PeekKind::Appointment(_))) {
                self.end_peek();
            }
        }
    }

    /// Die Termine von gestern bis in drei Tagen, wie `upcoming` sie ansieht.
    pub(super) fn ask_mac_appointments(&mut self) {
        if !self.notice_on() {
            return;
        }
        self.appointments.asked = clock::wall();
        let today = Date::of(&self.st.local);
        self.request(json!({ "do": "upcoming", "from": today.add_days(-1), "to": today.add_days(3) }));
    }

    pub(super) fn refresh_upcoming(&mut self) {
        if self.appointments.later.is_some_and(|at| hooks::real_time() >= at) {
            self.appointments.later = None;
            if self.service() {
                calendars::nudge();
            }
        }
        if self.appointments.asked > 0.0 && clock::wall() - self.appointments.asked >= LOOK_AGAIN_S {
            self.ask_mac_appointments();
        }
    }

    pub(super) fn on_mac_appointments(&mut self, found: Vec<Occurrence>) {
        agenda::set_mac(&found);
        if !self.notice_on() {
            return;
        }
        if self.service() {
            // Der Thread rechnet sie mit denen der Adressen zusammen.
            calendars::look_again();
        } else {
            let list = upcoming(&agenda::as_events(&found), clock::unix_now().div_euclid(60), &agenda::local);
            self.on_upcoming(list);
        }
    }

    pub(super) fn on_upcoming(&mut self, list: Vec<Upcoming>) {
        // Eine, die sich mit dem Ausschalten kreuzte, zählt nicht mehr.
        if self.notice_on() {
            self.appointments.upcoming = list;
            self.check_appointments();
        }
    }

    /// Aufgewacht oder das Netz ist zurück. Was kurz vor dem Schlaf abgerufen
    /// wurde, gilt der Vorlage noch als frisch: dann später noch einmal.
    pub(super) fn nudge_calendars(&mut self) {
        if !self.service() {
            return;
        }
        calendars::nudge();
        let now = hooks::real_time();
        if now - hooks::fetched_at() >= RECENT_S {
            self.appointments.later = Some(now + RECENT_S + 1.0);
        }
    }

    /// Uhr oder Zeitzone sind anders: die Termine fallen auf andere Momente.
    pub(super) fn on_time_change(&mut self) {
        // SAFETY: liest nur die Zeitzone neu ein.
        unsafe { tzset() };
        self.st.local = clock::local_now();
        self.last_minute = None;
        if self.service() {
            calendars::look_again();
        }
        self.ask_mac_appointments();
        self.check_appointments();
    }

    /// Die Meldung, wenn eine fällig ist und die Notch frei; sonst wartet sie,
    /// solange der Termin nicht zu lange läuft. Auch bei gesperrtem Mac: beim
    /// Aufschließen sähe sie sonst niemand.
    pub(super) fn check_appointments(&mut self) -> bool {
        let lead = self.st.settings.appointment_notice;
        if lead == 0 || self.locked || self.must_wait(Caller::Reminders) {
            return false;
        }
        let now = clock::unix_now().div_euclid(60);
        let told = &mut self.st.store.appointments_told;
        let Some(u) = due(&self.appointments.upcoming, told, now, lead).cloned() else {
            return false;
        };
        told.add(&u, now);
        self.save_store();
        let sound = self.appointments.again.take().as_ref() != Some(&u);
        self.show_peek(PeekKind::Appointment(u.what), sound);
        true
    }

    /// Was verdeckt wurde, kommt wieder, ohne noch einmal zu klingen.
    pub(super) fn requeue_appointment(&mut self) {
        let Some(PeekKind::Appointment(a)) = &self.peek else { return };
        if let Some(u) = self.appointments.upcoming.iter().find(|u| u.what == *a) {
            self.st.store.appointments_told.forget(u);
            self.appointments.again = Some(u.clone());
        }
    }

    /// Wann die nächste Meldung fällig wird (Uhr der Oberfläche).
    pub(super) fn appointment_wake(&self, now: f64, wall: f64) -> Option<f64> {
        let again = self.appointments.later.map(|at| now + (at - hooks::real_time()).max(0.0) + 0.05);
        let lead = i64::from(self.st.settings.appointment_notice);
        if lead == 0 {
            return again;
        }
        let wall = if wall > 0.0 { wall } else { clock::wall() };
        let told = &self.st.store.appointments_told;
        let waiting = self.appointments.upcoming.iter().filter(|u| !told.has(u));
        let notice = waiting.map(|u| ((u.start - lead) * 60) as f64 - wall).filter(|s| *s > 0.0).reduce(f64::min).map(|s| now + s + 0.05);
        notice.into_iter().chain(again).reduce(f64::min)
    }
}

extern "C" {
    fn tzset();
}

#[cfg(test)]
mod tests {
    use super::super::tests::{requests, run, Sandbox};
    use super::*;
    use crate::commands::Command;
    use crate::state::Mode;

    /// 10. März 2027, 12:00 in UTC: fern von jeder Zeitumstellung.
    const WALL: f64 = 1_804_680_000.0;

    /// Ein Termin `ahead` Minuten nach `WALL`, wie Swift ihn meldet.
    fn event(ahead: i64, title: &str) -> Value {
        let t = clock::local(WALL as i64 + ahead * 60);
        json!({ "day": Date::of(&t), "time": u16::from(t.hour) * 60 + u16::from(t.minute), "title": title, "place": "Room 4" })
    }

    fn at(e: &mut Engine, now: f64, later: f64) -> crate::engine::Frame {
        e.frame(now, WALL + later, 0.0)
    }

    fn told(e: &Engine) -> Option<&str> {
        match &e.peek {
            Some(PeekKind::Appointment(a)) => Some(a.title.as_str()),
            _ => None,
        }
    }

    fn engine(sb: &Sandbox, lead: u32) -> Engine {
        let mut e = sb.engine();
        // Die Trink-Erinnerung wäre zu dieser vorgegebenen Zeit fällig.
        e.command(&json!({ "cmd": "set", "settings": { "pages": { "water": false } } }));
        at(&mut e, 100.0, 0.0);
        e.command(&json!({ "cmd": "set", "settings": { "appointment_notice": lead } }));
        e
    }

    #[test]
    fn a_notice_comes_the_lead_before_and_only_once() {
        let sb = Sandbox::new("appointment");
        let mut e = engine(&sb, 10);
        assert!(requests(&mut e).iter().any(|r| r["do"] == "upcoming"));
        e.command(&json!({ "cmd": "upcoming", "events": [event(30, "Dentist")] }));
        let f = at(&mut e, 101.0, 1.0);
        assert_eq!(told(&e), None);
        assert!(f.next_wake > 101.0 && f.next_wake <= 1300.0, "{}", f.next_wake);
        let wake = e.appointment_wake(101.0, WALL + 1.0).unwrap();
        assert!((wake - (101.0 + 20.0 * 60.0 - 1.0)).abs() < 1.0, "{wake}");
        at(&mut e, 1300.0, 20.0 * 60.0);
        assert_eq!(told(&e), Some("Dentist"));
        assert!(matches!(e.mode(), Mode::Peek(PeekKind::Appointment(_))));
        e.end_peek();
        at(&mut e, 1400.0, 21.0 * 60.0);
        assert_eq!(told(&e), None, "nur einmal");
        let saved = std::fs::read_to_string(sb.dir.join("data.json")).unwrap();
        assert!(!saved.contains("Dentist") && !saved.contains("Room"));
    }

    #[test]
    fn a_missed_one_is_not_told_later_and_off_means_off() {
        let sb = Sandbox::new("appointment-missed");
        let mut e = engine(&sb, 5);
        e.command(&json!({ "cmd": "upcoming", "events": [event(10, "Gone")] }));
        e.command(&json!({ "cmd": "sleep" }));
        at(&mut e, 101.0, 16.0 * 60.0 + 1.0);
        e.command(&json!({ "cmd": "resumed" }));
        at(&mut e, 102.0, 16.0 * 60.0 + 2.0);
        assert_eq!(told(&e), None);
        e.command(&json!({ "cmd": "set", "settings": { "appointment_notice": 0 } }));
        e.command(&json!({ "cmd": "upcoming", "events": [event(20, "Off")] }));
        at(&mut e, 103.0, 20.0 * 60.0);
        assert_eq!(told(&e), None);
        assert!(e.appointments.upcoming.is_empty());
    }

    #[test]
    fn a_locked_mac_or_do_not_disturb_keeps_it_waiting() {
        let sb = Sandbox::new("appointment-locked");
        let mut e = engine(&sb, 15);
        e.command(&json!({ "cmd": "locked", "on": true }));
        e.command(&json!({ "cmd": "upcoming", "events": [event(10, "Call")] }));
        at(&mut e, 101.0, 1.0);
        assert_eq!(told(&e), None);
        e.command(&json!({ "cmd": "locked", "on": false }));
        assert_eq!(told(&e), Some("Call"));
    }

    #[test]
    fn a_click_opens_the_calendar_on_its_day() {
        let sb = Sandbox::new("appointment-click");
        let mut e = engine(&sb, 15);
        e.command(&json!({ "cmd": "upcoming", "events": [event(10, "Call")] }));
        run_at(&mut e, 101.0);
        requests(&mut e);
        let day = match &e.peek {
            Some(PeekKind::Appointment(a)) => a.day,
            _ => panic!("keine Meldung"),
        };
        e.st.cmds.push(Command::OpenCalendar(day));
        e.run_commands();
        assert_eq!((e.st.panel, e.peek.clone()), (Some(Kind::Calendar), None));
        assert!(requests(&mut e).iter().any(|r| r["do"] == "agenda"));
    }

    fn run_at(e: &mut Engine, from: f64) {
        for i in 0..30 {
            e.frame(from + f64::from(i) / 60.0, WALL + 1.0, 0.0);
        }
    }

    fn settled(e: &Engine) {
        for _ in 0..200 {
            if e.key_state() != Key::Asking {
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
    }

    #[test]
    fn the_keychain_is_asked_only_for_an_address_and_a_refusal_holds() {
        static ASKED: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
        let asked = || ASKED.load(std::sync::atomic::Ordering::SeqCst);
        let sb = Sandbox::new("appointment-key");
        let mut e = sb.engine();
        e.start_calendars_with(|| {
            ASKED.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
            false
        });
        settled(&e);
        assert_eq!((asked(), e.calendars_locked()), (0, Value::Null));
        assert_eq!(e.add_calendar("webcal://example.com/made-up.ics"), ADDED);
        settled(&e);
        assert_eq!((asked(), e.calendars_locked()), (1, json!({ "why": "refused", "kept": false })));
        assert_eq!(e.add_calendar("webcal://example.com/other.ics"), KEY_LOCKED);
        assert_eq!((asked(), e.calendars_json()), (1, json!([])));
    }

    #[test]
    fn what_was_read_just_before_sleep_is_asked_again_after_waking() {
        let sb = Sandbox::new("appointment-woke");
        let mut e = sb.engine();
        at(&mut e, 100.0, 0.0);
        let door = Door { key: Key::There, ..Door::default() };
        e.appointments.keys = Some(Keys { door: Arc::new(Mutex::new(door)), fetch: || true, forward: e.sink() });
        hooks::note_fetch(hooks::real_time() - 3600.0);
        e.command(&json!({ "cmd": "resumed" }));
        let wake = e.appointment_wake(100.0, WALL).expect("noch einmal wecken");
        assert!((220.0..222.0).contains(&wake), "{wake}");
        e.appointments.later = Some(hooks::real_time() - 1.0);
        at(&mut e, 230.0, 130.0);
        assert_eq!(e.appointments.later, None);
    }

    #[test]
    fn what_is_typed_as_an_address_is_checked_and_stays_nowhere() {
        let sb = Sandbox::new("appointment-address");
        let mut e = sb.engine();
        run(&mut e, 100.0, 0.1);
        assert_eq!(e.add_calendar("nonsense"), NOT_AN_ADDRESS);
        assert_eq!(e.add_calendar("http://example.com/x.ics"), NOT_SAFE);
        assert_eq!(e.add_calendar("webcal://example.com/made-up.ics"), FULL, "ohne Dienst nichts");
        assert!(!e.state_json().contains("made-up") && !e.settings_export().contains("made-up"));
    }
}
