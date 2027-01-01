//! Der Ablauf der Leiste: welcher Zustand, welche Figur, was wird gezeichnet
//! und wann muss die Oberfläche wieder nachsehen. Vorlage ist `app.rs` des
//! Originals; die Regeln selbst stehen in `notchi_core`, die Seiten sind die
//! unveränderten aus `upstream/app`.
//!
//! - `engine/agents.rs`: KI-Helfer und Figuren
//! - `engine/alerts.rs`: Meldungen, HUDs, Erinnerungen, Pomodoro, Wasser
//! - `engine/commands.rs`: was die Seiten verlangen
//! - `engine/events.rs`: was der Mac meldet
//! - `engine/draw.rs`: Zeit und Zeichnen

mod agents;
mod alerts;
mod appointments;
mod clocks;
mod commands;
mod beside;
mod crowd;
mod doors;
mod downloads;
pub(crate) mod follow;
mod draw;
mod wording;
pub(crate) use draw::outline_segs;
pub use draw::equalizer_loop;
mod events;
mod full;
#[cfg(test)]
mod jump;
mod looks;
mod mac;
mod mic;
mod seats;
mod settings_io;
mod slide;
mod snip;
mod probe;
mod state_json;
mod terminal;
mod tour;
mod update;
mod zip;
#[cfg(test)]
mod news;
mod players;
#[cfg(test)]
mod scenes;
#[cfg(test)]
mod tests;

use crate::gfx::Canvas;
use crate::island::{shoulder_for, Geom, Island};
use crate::pages::{self, PageKind};
use crate::services::lyrics::LyricsService;
use crate::state::{AppState, Did, HudKind, Mode, PeekKind};
use crate::ui::{Hit, Input, KeyInput, MouseButton};
use crate::{clock, events::AppEvent, helper, link};
use notchi_core::store::LoadOutcome;
use notchi_core::agent::Signal;
use notchi_core::agent_hooks::Helper;
use notchi_core::alerts::TaskAlerts;
use notchi_core::cliphist::ClipHistory;
use notchi_core::geom::{Point, Rect};
use notchi_core::hover::HoverFsm;
use notchi_core::hush::Caller;
use notchi_core::i18n::{self, Lang};
use notchi_core::look::CLASSIC;
use notchi_core::settings::{Settings, Style};
use notchi_core::store::Store;
use notchi_core::sysnews::{ChargerWatch, NetWatch};
use notchi_core::visit::BatteryWatch;
use notchi_core::water::ReminderQueue;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};

pub const CLOSED_W: f32 = 150.0;
pub const CLOSED_H: f32 = 30.0;
/// So kurz nach dem Verlassen öffnet die Rückkehr sofort (`REOPEN_S` der Vorlage).
const REOPEN_S: f64 = 0.3;
/// So lange gilt ein Verlassen nach dem Schrumpfen als Folge davon.
const SHRANK_S: f64 = 1.0;
/// So lange gilt die Antwort, dass ein Bildschirmfoto läuft (`SNIP_MS`).
const SNIP_S: f64 = 0.2;
/// Ab so viel Weg auf dem Bildschirm hat sich der Zeiger bewegt.
const STILL: f32 = 0.5;
/// Die Figur allein, wenn die Lücke für mehr nicht reicht.
pub const FIGURE_W: f32 = 60.0;
/// Die Obergrenze, solange die Menüleiste nicht bekannt ist, samt Schultern.
pub const MAX_WIDTH: f32 = 250.0;

/// Was von außen kommt, während die App schläft.
#[derive(Default)]
struct Inbox {
    signals: Vec<(Signal, helper::Origin)>,
    /// Beendete Programme der Helfer.
    ended: Vec<i32>,
    events: Vec<AppEvent>,
}

pub type Wake = Arc<dyn Fn() + Send + Sync>;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
#[repr(C)]
pub struct Frame {
    /// Größe der Fläche: die Form samt Schultern und Platz für die Bewegung.
    pub w: f32,
    pub h: f32,
    /// Bilder pro Sekunde, solange sich etwas bewegt; 0: nichts.
    pub fps: f32,
    /// Wann wieder nachsehen (Uhr der Oberfläche); 0: nie von selbst.
    pub next_wake: f64,
    pub resting: u32,
    pub open: u32,
    /// 1 Einstellungen, 2 Einstellungen zu den KI-Helfern.
    pub open_settings: u32,
    /// Ein Textfeld will die Tastatur.
    pub wants_keys: u32,
    /// Was hinter der Form liegt: 0 nichts, 1 Milchglas, 2 Liquid Glass.
    pub glass: u32,
    /// Die Form hat hellen Grund.
    pub light: u32,
    /// Die Form in der Fläche: Breite, Höhe und unterer Radius.
    pub body_w: f32,
    pub body_h: f32,
    pub radius: f32,
    /// Zur Seite gewichen: nur ein Strich, der keine Klicks nimmt.
    pub away: u32,
    /// Ausweichen wartet noch auf Zeiger oder Taste.
    pub aside_watch: u32,
    /// Zählt jede gespeicherte Änderung der Einstellungen.
    pub rev: u32,
    /// Der Equalizer liegt auf einer eigenen Ebene (`eq_layer`) und fehlt in
    /// der Zeichenliste: linke Kante des ersten Balkens und Mitte.
    pub eq: u32,
    pub eq_x: f32,
    pub eq_y: f32,
    /// Ein Terminal ist offen.
    pub term: u32,
    /// Sein Platz in der Fläche, so weit die Form schon gewachsen ist, und
    /// seine volle Größe.
    pub term_x: f32,
    pub term_y: f32,
    pub term_w: f32,
    pub term_h: f32,
    pub term_full_w: f32,
    pub term_full_h: f32,
    /// Breite und Höhe der hohlen Schultern neben dem Körper (`radius` ist der
    /// wirklich gezeichnete).
    pub shoulder: f32,
    pub shoulder_h: f32,
    /// Die Tour: der Bildschirm um die Notch ist abgedunkelt.
    pub dim: u32,
}

/// Wo der Zeiger die Notch verließ. Die Seite und die Ansichten der Vorlage
/// bleiben ohnehin stehen, solange `expand` sie nicht zurücksetzt.
struct Left {
    at: f64,
    panel: Option<notchi_core::panels::Kind>,
    terminal: Option<u64>,
    /// Aufgeschlagene Sitzung und Blatt der Karten: Zeichnen vergisst sie,
    /// sobald die Seite nicht zu sehen ist.
    detail: Option<u64>,
    cards: usize,
}

pub struct Engine {
    pub st: AppState,
    /// Die Notch und die Figur für sich.
    pub canvas: [Canvas<'static>; 2],
    input: Input,
    /// Der laufende Druck ist der zweite eines Doppelklicks.
    double_press: bool,
    /// Der Zeiger ging, die Notch blieb, weil etwas sie hielt.
    close_held: bool,
    /// Worauf der vorige Klick ging.
    clicked_last: Option<crate::ui::WidgetId>,
    hits: Vec<Hit>,
    island: Island,
    /// Ob gerade ein Ausschnitt des Bildschirms gewählt wird; Swift sieht nach.
    pub(crate) snipping: Option<Box<dyn Fn() -> bool>>,
    /// Bis dann gilt die letzte Antwort „ja“.
    snip_until: Option<f64>,
    /// Gleiten und Ausblenden beim Wechsel des Inhalts.
    transition: slide::Transition,
    last_step: f64,
    hover: HoverFsm,
    hovering: bool,
    /// Wo der Zeiger zuletzt war; bleibt beim Verlassen stehen.
    pointer_at: Option<Point>,
    /// Der Zeiger auf dem Bildschirm, wie ihn Swift vor jeder Meldung nennt:
    /// unabhängig von Fensterlage, Rundung und Skalierung.
    screen_now: Option<Point>,
    /// Wo er zuletzt gesehen wurde, ohne dass seine Landung noch aussteht.
    pointer_seen: Option<Point>,
    /// Wo er im Fenster liegt, auch neben der Notch; für die Augen der Figur.
    pointer_now: Option<Point>,
    /// Wo er lag, als sich die Form zuletzt änderte. Solange er nicht von
    /// dort weg ist, kommt er nicht hinein.
    still_at: Option<Point>,
    /// Wann die offene Notch zuletzt kleiner wurde.
    shrank_at: f64,
    peek: Option<PeekKind>,
    peek_until: f64,
    peek_held: bool,
    hud: Option<HudKind>,
    hud_until: f64,
    expanded: bool,
    /// Eine App im Vollbild: die Notch ist versteckt (`set_fullscreen`).
    fullscreen: bool,
    planner_open: bool,
    text_focus: bool,
    /// So breit darf die Notch zugeklappt sein, samt Schultern.
    max_width: f32,
    surface_w: f32,
    idle_s: f64,
    open_settings: u32,
    updates: update::Updates,
    /// Erster Start überhaupt: dann ist für niemanden etwas neu.
    fresh: bool,
    tour: tour::TourState,
    problem: Option<String>,
    found: notchi_core::agent_hooks::Links,
    inbox: Arc<Mutex<Inbox>>,
    wake: Wake,
    data_dir: PathBuf,
    /// Klangdateien, die in diesem Programmlauf schon geprüft sind.
    sounds_checked: std::collections::HashSet<PathBuf>,
    exe: String,
    system_lang: Lang,
    /// Aufträge an die Oberfläche (Mac-Dienste).
    out: Vec<Value>,
    lyrics: Option<LyricsService>,
    players: players::PlayerList,
    /// Der beobachtete Ordner Downloads, nur solange eingeschaltet.
    downloads: Option<downloads::Watch>,
    charger: ChargerWatch,
    net: NetWatch,
    last_wifi: Option<String>,
    battery_watch: BatteryWatch,
    charger_changed_at: Option<f64>,
    resumed_at: Option<f64>,
    /// Wann der Mac einschlief (Uhr an der Wand), ob er lange schlief und die Figur
    /// sich noch räkeln muss, und ob der Bildschirm gesperrt ist.
    slept_at: Option<f64>,
    long_sleep: bool,
    locked: bool,
    /// Kamera und Mikrofon, wie zuletzt gemeldet; nur das Mikrofon steht auch
    /// in `st.in_use`: den Punkt für die Kamera lässt der Mac weg.
    in_use: (bool, bool),
    /// Einmal nach der Ruhezeit nach den Akkus sehen.
    devices_recheck: Option<f64>,
    /// Welches verbundene Gerät eine Nachricht ist.
    gear: notchi_core::devices::news::GearWatch,
    /// Dateien, die sich nicht lesen ließen: nie darüber schreiben.
    keep_settings: bool,
    keep_data: bool,
    caps: Option<bool>,
    brightness: Option<u8>,
    task_alerts: TaskAlerts,
    water_queue: ReminderQueue,
    presence: notchi_core::water::Presence,
    last_minute: Option<u8>,
    pomodoro_pending: bool,
    /// Der lose Timer endete, als er nicht melden durfte.
    timer_pending: bool,
    /// Der wartende Wecker hat schon geklungen.
    clock_told: bool,
    /// Die Uhr, für die nach der stehenden Erinnerung geöffnet wird.
    open_later: Option<notchi_core::stopclock::Choice>,
    /// Bewegungspause oder Anmeldefrage, die verdeckt wurde: sie haben keine
    /// eigene Schlange.
    waiting_peek: Option<PeekKind>,
    /// Netz- und Downloadmeldung, die auf eine freie Notch warten, mit ihrer Zeit.
    late_net: Option<(notchi_core::sysnews::NetNews, f64)>,
    late_download: Option<(PeekKind, f64)>,
    auto_close_at: Option<f64>,
    /// Was beim Zuklappen durch den Zeiger zu sehen war (`left` der Vorlage).
    left: Option<Left>,
    /// Der Zeiger kam auf eine Figur: das Aufklappen wartet auf sie.
    figure_wait: bool,
    /// Der Zeiger liegt auf dem Punkt des Mikrofons.
    pointer_held: bool,
    seats: seats::Seats,
    watch: crate::proc::Watch,
    /// Wann zuletzt nach den Programmen gesehen wurde.
    swept: f64,
    /// Der Inhalt von `sessions.json`.
    saved_sessions: String,
    /// Kalender und die Meldung vor dem Termin.
    appointments: appointments::Appointments,
    /// Fertige Sitzungen auch zugeklappt zeigen.
    keep_done: bool,
    /// Siehe `OwnPrefs`.
    classic_line: bool,
    /// Was zuletzt nach Zielen gefragt wurde (`doors`).
    doors_asked: String,
    /// Die Sitzung, deren Figur allein in der Notch arbeitet.
    leading: Option<u64>,
    /// Wo zugeklappt die arbeitenden Figuren gezeichnet sind: Mitte, halbe
    /// Breite, Sitzung.
    workers: Vec<(f32, f32, u64)>,
    /// Statt `st.crowd`: die Reihe mit vier Plätzen.
    crowd: crowd::Crowd,
    /// Rusty Files, wie Swift es liest.
    rusty: Option<mac::Rusty>,
    sys_dark: bool,
    /// Selbst gemischte Looks, um nach dem Probieren zurückzukommen.
    own_looks: Vec<(notchi_core::settings::Style, looks::Own)>,
    aside: notchi_core::step_aside::Aside,
    rev: std::cell::Cell<u32>,
    /// Die Aussparung einer echten Notch (Breite, Höhe), sonst 0.
    cutout: (f32, f32),
    /// Ob Kopien mitgelesen werden (ab Werk nicht).
    clip_on: bool,
    /// Die Datei des Fotos, das die Meldung zeigt.
    snip_file: String,
    /// Der Ordner, in dem es liegt, wie der Finder ihn nennt.
    snip_folder: String,
    /// „Bearbeiten“ fand die Datei nicht mehr.
    snip_gone: bool,
    /// Die Maße der zurückgeschriebenen Datei, wenn sie verkleinert ist.
    snip_small: Option<(u32, u32)>,
    /// Die Kopie, die nur für die Meldung da ist (Verlauf aus).
    snip_temp: Option<u64>,
    snip_temps: u64,
    /// Gezogene Ablagekarten, die verschoben worden sein können.
    moved_watch: Vec<u64>,
    /// Ende des letzten Zugs hinaus und wann danach wieder nachgesehen wird.
    drag_out_at: f64,
    recheck_at: Option<f64>,
    /// Ob gerade ein Lied die Helfer verdrängt.
    helpers_aside: bool,
    /// Die Oberfläche bewegt den Equalizer auf einer eigenen Ebene.
    eq_layer: bool,
    /// Terminals aus Rex anzeigen und bedienen.
    rex: bool,
    /// Siehe `OwnPrefs`.
    rex_zoom: i32,
    /// Das offene Terminal.
    terminal: Option<terminal::Open>,
    /// Der Wechsel auf den Bildschirm des Benutzers.
    follow: follow::Following,
    /// Platz unter der Menüleiste.
    screen: (f32, f32),
}

/// Ob das Loslassen auf dem Knopf `id` als Klick zählt: der zweite eines
/// Doppelklicks nur beim Spulen, das man schnell hintereinander drückt
/// (`press_clicks` der Vorlage).
fn press_clicks(double: bool, id: crate::ui::WidgetId) -> bool {
    !double || id == crate::ui::wid("music.back") || id == crate::ui::wid("music.forward")
}

/// Sekunden bis zur nächsten Nachprüfung des Hinausgezogenen (`RECHECK_S`,
/// gezählt ab dem Ende des Zugs); `None` nach der letzten. Kommt eine etwas
/// zu früh, gilt sie nicht noch einmal (`next_recheck` der Vorlage).
fn next_recheck(elapsed: f64) -> Option<f64> {
    notchi_core::shelf::RECHECK_S.iter().find(|&&t| t > elapsed + 0.05).map(|t| t - elapsed)
}

/// Welche Uhr ein Wecker meldet.
fn choice_of(kind: &PeekKind) -> notchi_core::stopclock::Choice {
    match kind {
        PeekKind::TimerOver => notchi_core::stopclock::Choice::Timer,
        _ => notchi_core::stopclock::Choice::Focus,
    }
}

/// Die Seite, die ein Klick auf eine Meldung öffnet (`peek_page` der Vorlage;
/// die eines Helfers führt ohne sein Fenster zu den Karten).
fn peek_page(kind: &PeekKind) -> Option<PageKind> {
    match kind {
        PeekKind::Water => Some(PageKind::Water),
        PeekKind::Task(_) => Some(PageKind::Todo),
        PeekKind::Agent(_) => Some(PageKind::Agents),
        PeekKind::PhaseOver | PeekKind::TimerOver => Some(PageKind::Pomodoro),
        PeekKind::Download { .. } | PeekKind::Zip { .. } => Some(PageKind::Shelf),
        PeekKind::Snip => Some(PageKind::Clipboard),
        PeekKind::Gear { .. } => Some(PageKind::Devices),
        _ => None,
    }
}

/// Die Einstellungen, mit den Vorgaben des Macs, wo keine Datei sie liefert.
#[derive(serde::Deserialize)]
#[serde(transparent)]
struct MacSettings(Settings);

impl Default for MacSettings {
    fn default() -> Self {
        Self(mac::mac_defaults())
    }
}

/// Eine beschädigte Datei wird beiseitegelegt (die Sicherung gilt); eine
/// unlesbare bleibt liegen und wird nicht überschrieben (`true`).
fn load_file<T: serde::de::DeserializeOwned + Default>(path: &std::path::Path) -> (T, bool) {
    let (value, outcome) = notchi_core::store::load_json::<T>(path);
    match outcome {
        LoadOutcome::Unreadable(m) => {
            crate::pwarn!("{m}");
            (value, true)
        }
        LoadOutcome::Recovered(m) => {
            crate::pwarn!("{m}");
            (value, false)
        }
        _ => (value, false),
    }
}

/// Was nur die Brücke kennt (`bridge.json`). Fehlt ein Schlüssel, gilt
/// `default()`: das Verhalten von früher, damit sich für vorhandene Nutzer
/// nichts ändert. Neue Installationen bekommen `fresh()`.
#[derive(serde::Serialize, serde::Deserialize)]
#[serde(default)]
struct OwnPrefs {
    /// Terminals aus Rex anzeigen und bedienen; ab Werk aus.
    rex: bool,
    /// Schrift im Rex-Terminal: Punkte über oder unter der Größe aus Rex.
    rex_zoom: i32,
    /// Fertige Sitzungen auch zugeklappt zeigen; ab Werk aus.
    keep_done: bool,
    /// Die Randlinie von "Klassisch" richtet sich nach den Werten. Fehlt der
    /// Schlüssel, stammt die Installation aus der Zeit ohne Linie.
    classic_line: bool,
}

impl Default for OwnPrefs {
    fn default() -> Self {
        Self { rex: false, rex_zoom: 0, keep_done: true, classic_line: false }
    }
}

impl OwnPrefs {
    /// Ab Werk: die Extras der Mac-Version aus.
    fn fresh() -> Self {
        Self { keep_done: false, classic_line: true, ..Self::default() }
    }
}

impl Engine {
    /// `exe` ist das Programm, das die Hooks starten sollen.
    pub fn new(exe: String, system_lang: &str, wake: Wake) -> Self {
        let data_dir = link::data_dir();
        let now = clock::mono();
        let path = data_dir.join("settings.json");
        let new = !path.exists();
        let (MacSettings(settings), unreadable) = load_file(&path);
        // Wie im Original: die Datei einer neueren Version wird gelesen, aber
        // nie überschrieben. `sanitized` nimmt ihr die Nummer, also vorher.
        let keep_settings = unreadable || settings.from_a_newer_version();
        let mut settings = settings.sanitized();
        events::canonical_hidden(&mut settings);
        // Nur wer wirklich neu ist, bekommt die Tour angeboten: ohne
        // Einstellungen und ohne Daten.
        if new && !data_dir.join("bridge.json").exists() {
            let data = data_dir.join("data.json").exists() || data_dir.join("clipboard.json").exists();
            settings.tour_offers = notchi_core::tour::offers(false, data, false);
        }
        let (store, keep_data) = load_file::<Store>(&data_dir.join("data.json"));
        let store = store.migrated();
        // Neu ist eine Installation nur ohne beide Dateien. Ihre Vorgaben
        // werden gleich festgehalten, sonst gälte sie beim nächsten Start als
        // vorhandene.
        let own_path = data_dir.join("bridge.json");
        let fresh = new && !own_path.exists();
        let own = if fresh { OwnPrefs::fresh() } else { load_file::<OwnPrefs>(&own_path).0 };
        let mut st = AppState::new(settings, store);
        st.now = now;
        st.local = clock::local_now();
        st.wall = clock::wall();
        if st.settings.keep_clipboard {
            st.clips = notchi_core::store::load_json::<ClipHistory>(&data_dir.join("clipboard.json")).0;
        }
        let inbox: Arc<Mutex<Inbox>> = Default::default();
        let watch = {
            let (inbox, wake) = (inbox.clone(), wake.clone());
            crate::proc::Watch::new(Arc::new(move |pid| {
                inbox.lock().unwrap_or_else(PoisonError::into_inner).ended.push(pid);
                wake();
            }))
        };
        let mut e = Self {
            watch,
            swept: now,
            saved_sessions: String::new(),
            appointments: Default::default(),
            keep_done: own.keep_done,
            classic_line: own.classic_line,
            st,
            canvas: Default::default(),
            input: Default::default(),
            double_press: false,
            close_held: false,
            clicked_last: None,
            hits: Default::default(),
            island: Island::new(Geom::new(CLOSED_W, CLOSED_H, 14.0)),
            snipping: None,
            snip_until: None,
            transition: slide::Transition::default(),
            last_step: now,
            hover: HoverFsm::new(),
            hovering: false,
            pointer_at: None,
            screen_now: None,
            pointer_seen: None,
            pointer_now: None,
            still_at: None,
            shrank_at: f64::NEG_INFINITY,
            peek: None,
            peek_until: 0.0,
            peek_held: false,
            hud: None,
            hud_until: 0.0,
            expanded: false,
            fullscreen: false,
            planner_open: false,
            text_focus: false,
            max_width: MAX_WIDTH,
            surface_w: CLOSED_W,
            idle_s: 0.0,
            open_settings: 0,
            updates: Default::default(),
            fresh,
            problem: None,
            found: Default::default(),
            inbox,
            wake,
            data_dir,
            sounds_checked: Default::default(),
            exe,
            system_lang: Lang::from_tag(system_lang),
            out: Vec::new(),
            lyrics: None,
            players: Default::default(),
            downloads: None,
            charger: ChargerWatch::default(),
            net: NetWatch::default(),
            last_wifi: None,
            battery_watch: BatteryWatch::default(),
            charger_changed_at: None,
            resumed_at: None,
            slept_at: None,
            long_sleep: false,
            locked: false,
            in_use: (false, false),
            devices_recheck: None,
            gear: Default::default(),
            keep_settings,
            keep_data,
            caps: None,
            brightness: None,
            task_alerts: TaskAlerts::default(),
            water_queue: ReminderQueue::default(),
            presence: notchi_core::water::Presence::new(clock::signed_in()),
            last_minute: None,
            pomodoro_pending: false,
            timer_pending: false,
            clock_told: false,
            open_later: None,
            waiting_peek: None,
            late_net: None,
            late_download: None,
            auto_close_at: None,
            left: None,
            moved_watch: Vec::new(),
            drag_out_at: 0.0,
            recheck_at: None,
            helpers_aside: false,
            clip_on: false,
            snip_file: String::new(),
            snip_folder: String::new(),
            snip_gone: false,
            snip_small: None,
            snip_temp: None,
            snip_temps: 0,
            figure_wait: false,
            pointer_held: false,
            seats: Default::default(),
            doors_asked: String::new(),
            leading: None,
            workers: Vec::new(),
            crowd: Default::default(),
            rex: own.rex,
            rex_zoom: own.rex_zoom.clamp(-15, 15),
            terminal: None,
            follow: Default::default(),
            screen: (f32::MAX, f32::MAX),
            eq_layer: false,
            rusty: None,
            sys_dark: true,
            own_looks: Vec::new(),
            aside: Default::default(),
            cutout: (0.0, 0.0),
            rev: Default::default(),
            tour: Default::default(),
        };
        if fresh {
            // Die Zahl der Angebote muss den Neustart überstehen.
            e.save();
            e.save_own();
        } else {
            e.keep_classic_without_line();
        }
        e.apply_language();
        e.apply_hover();
        e.refresh_links(true);
        e.restore_sessions();
        if e.st.settings.pomodoro.start_on_launch && e.st.settings.pages.pomodoro {
            let wall = clock::wall();
            e.st.pomodoro.toggle(wall);
        }
        e
    }

    /// Einmalig: früher hatte "Klassisch" in der Grundeinstellung keine Linie.
    /// Wer die so hatte, bekommt "Ohne Rand" und damit dasselbe Bild.
    fn keep_classic_without_line(&mut self) {
        if self.classic_line || self.keep_settings {
            return;
        }
        let classic = &mut self.st.settings.classic_look;
        if classic.look(Style::Classic) == CLASSIC {
            classic.edge = 0.0;
            self.save();
        }
        self.classic_line = true;
        self.save_own();
    }

    fn sink(&self) -> crate::events::EventSink {
        let (inbox, wake) = (self.inbox.clone(), self.wake.clone());
        crate::events::EventSink(Arc::new(move |ev| {
            inbox.lock().unwrap_or_else(PoisonError::into_inner).events.push(ev);
            wake();
        }))
    }

    /// Räumt wie das Original beim Start und beim Beenden auf: ohne
    /// gespeicherten Verlauf bleibt kein kopiertes Bild liegen, mit ihm nur,
    /// was darin steht.
    pub(crate) fn clean_clips(&mut self) {
        let dir = crate::paths::clip_images_dir();
        // Frühere Fassungen legten die Bilder zu den Daten.
        let _ = std::fs::remove_dir_all(self.data_dir.join("clips"));
        self.drop_snip_copy(true);
        if !self.st.settings.keep_clipboard {
            self.st.clips.clear_images();
            self.st.clips.images.clear();
            let _ = std::fs::remove_dir_all(dir);
            return;
        }
        // Ein Bild ohne seine Datei (der Cache kann geleert werden) ist nichts.
        self.st.clips.images.retain(|c| dir.join(&c.name).is_file());
        for f in std::fs::read_dir(&dir).into_iter().flatten().flatten() {
            if !self.st.clips.images.iter().any(|c| f.file_name() == c.name.as_str()) {
                let _ = std::fs::remove_file(f.path());
            }
        }
    }

    /// Nimmt Schritte der Helfer über den Socket an. Erst wenn das gelingt,
    /// läuft kein anderes Brimsy und darf aufgeräumt werden.
    pub fn listen(&mut self) -> std::io::Result<()> {
        let (inbox, wake) = (self.inbox.clone(), self.wake.clone());
        helper::listen(move |s, from| {
            inbox.lock().unwrap_or_else(PoisonError::into_inner).signals.push((s, from));
            wake();
        })?;
        self.clean_clips();
        zip::sweep(&self.data_dir);
        Ok(())
    }

    fn apply_language(&mut self) {
        let lang = if self.st.settings.language_chosen { self.st.settings.language } else { self.system_lang };
        i18n::set_lang(lang);
        self.rename_players();
    }

    fn save(&self) {
        self.rev.set(self.rev.get().wrapping_add(1));
        if self.keep_settings {
            return;
        }
        if let Err(e) = notchi_core::store::save_json_atomic(&self.data_dir.join("settings.json"), &self.st.settings) {
            crate::pwarn!("settings not saved: {e}");
        }
    }

    /// Aufgaben, Wasser und Ablage (`data.json`).
    fn save_store(&mut self) {
        self.st.store_rev += 1;
        if self.keep_data || self.st.store.from_a_newer_version() {
            return;
        }
        if let Err(e) = notchi_core::store::save_json_atomic(&self.data_dir.join("data.json"), &self.st.store) {
            crate::pwarn!("data not saved: {e}");
        }
    }

    /// Der Verlauf der Zwischenablage liegt nur auf Wunsch auf der Platte.
    fn save_clips(&self) {
        let path = self.data_dir.join("clipboard.json");
        if !self.st.settings.keep_clipboard {
            let _ = std::fs::remove_file(path);
            return;
        }
        let mut clips = self.st.clips.clone();
        clips.images.retain(|c| Some(c.id) != self.snip_temp);
        if let Err(e) = notchi_core::store::save_json_compact_atomic(&path, &clips) {
            crate::pwarn!("clipboard history not saved: {e}");
        }
    }

    /// Was die Dateien der Helfer sagen, gilt.
    fn refresh_links(&mut self, heal: bool) {
        if heal {
            Helper::ALL.into_iter().for_each(|h| link::heal(h, &self.exe));
        }
        let (found, linked) = link::look();
        self.found = found;
        if self.st.settings.agent_links != linked {
            self.st.settings.agent_links = linked;
            self.save();
        }
    }

    fn request(&mut self, v: Value) {
        self.out.push(v);
    }

    /// Die Aufträge an die Oberfläche seit dem letzten Mal (JSON-Liste).
    pub fn take_requests(&mut self) -> String {
        Value::Array(std::mem::take(&mut self.out)).to_string()
    }

    // ---- Zustand ----

    fn open_mode(&self) -> Mode {
        if self.planner_open {
            Mode::Planner
        } else if let Some(k) = self.st.panel {
            Mode::Panel(k)
        } else if self.st.page == PageKind::Music && self.st.settings.lyrics_mode && self.st.media.is_some() && !self.st.ui.tour.staged() {
            Mode::Lyrics
        } else {
            Mode::Open(self.st.page)
        }
    }

    /// Ob Figuren statt der Uhr stehen (`rests` der Vorlage): mit Song gehen
    /// die Helfer daneben.
    fn figures_out(&self) -> bool {
        let came = self.st.visits.showing().is_some() || !self.crowd.is_empty();
        self.st.mascot.is_some() || (came && self.beside_w() == 0.0)
    }

    pub(crate) fn mode(&self) -> Mode {
        if self.expanded {
            if let Some(step) = self.tour_step() {
                return Mode::Tour(step);
            }
            self.open_mode()
        } else if self.st.carry {
            Mode::Carry
        } else if let Some(k) = &self.peek {
            Mode::Peek(k.clone())
        } else if let Some(h) = &self.hud {
            Mode::Hud(h.clone())
        } else if self.figures_out() {
            Mode::Rest
        } else {
            Mode::Closed
        }
    }

    fn closed_want(&self) -> f32 {
        let beside = self.beside_w();
        if beside > 0.0 {
            crate::activities::closed_base_w(&self.st) + beside
        } else if self.st.visits.showing().is_some() {
            CLOSED_W
        } else if !self.crowd.is_empty() {
            self.crowd.width()
        } else if self.st.mascot.is_some() {
            CLOSED_W
        } else {
            crate::activities::closed_base_w(&self.st)
        }
    }

    /// Die Form zugeklappt: nur ihre Breite ist begrenzt.
    fn closed_body_max(&self) -> f32 {
        (self.max_width - 2.0 * shoulder_for(14.0)).max(FIGURE_W)
    }

    /// Nur Platz für die Figur allein.
    fn compact(&self) -> bool {
        self.closed_body_max() < CLOSED_W * 0.7
    }

    /// So breit ist die Notch geschlossen, auch mit echter Aussparung.
    fn shut_w(&self) -> f32 {
        if self.cutout.0 > 0.0 {
            self.cutout.0 + 2.0 * mac::WING
        } else {
            self.closed_w()
        }
    }

    fn closed_w(&self) -> f32 {
        let want = if self.compact() { FIGURE_W } else { self.closed_want() };
        want.min(self.closed_body_max())
    }

    /// Wie breit die Notch zugeklappt samt Schultern sein darf.
    pub fn set_max_width(&mut self, w: f32) {
        self.max_width = w;
    }

    /// Der Platz unter der Leiste (für den Planer) und die Pixeldichte.
    pub fn set_screen(&mut self, w: f32, h: f32, scale: f32) {
        self.st.planner_size = (pages::PLANNER_W.min(w - 40.0), pages::PLANNER_H.min(h - 20.0));
        self.screen = (w, h);
        self.canvas.iter_mut().for_each(|c| c.pixel_scale = scale);
    }

    fn target_geom(&self) -> Geom {
        let g = self.resting_geom();
        // Auf dem Weg zum anderen Bildschirm bleibt nichts zu sehen.
        if self.gliding() {
            Geom::new(g.w, 0.0, 0.0)
        } else {
            g
        }
    }

    /// Die Form, wie sie ohne Umzug stünde.
    fn resting_geom(&self) -> Geom {
        let st = &self.st;
        let g = match self.mode() {
            _ if self.terminal.is_some() && self.expanded && !self.aside.away() => self.terminal_geom(),
            // Ausgewichen bleibt ein Strich; wer die Notch versteckt, sieht auch ihn nicht.
            _ if self.aside.away() => {
                let hidden = st.settings.hidden() && !st.ui.tour.teaches_aside();
                let (h, r) = if hidden { (0.0, 0.0) } else { (4.0, 2.0) };
                return Geom::new(self.closed_w().min(80.0), h, r);
            }
            // Versteckt: nichts am Schirm, nur der Rand, an dem sie herauskommt.
            Mode::Closed if st.settings.hidden() => {
                return Geom::new(CLOSED_W.min(self.closed_body_max()).max(self.cutout.0), 0.0, 0.0)
            }
            Mode::Closed if st.settings.minimal => {
                return Geom::new(CLOSED_W.min(self.closed_body_max()).max(self.cutout.0), 6.0 + self.cutout.1, 3.0)
            }
            Mode::Rest | Mode::Closed if self.cutout.0 > 0.0 => {
                return Geom::new(self.cutout.0 + 2.0 * mac::WING, CLOSED_H.max(self.cutout.1), 12.0)
            }
            Mode::Rest | Mode::Closed => {
                let g = Geom::new(self.closed_w(), CLOSED_H, 14.0);
                return if st.settings.lift_on_hover && self.hovering {
                    let w = (g.w + 12.0).min(self.closed_body_max()).max(g.w);
                    Geom::new(w, g.h + 4.0, g.r + 2.0)
                } else {
                    g
                };
            }
            // Mit den Beispielen wächst die Ablage wie im Original.
            Mode::Open(p) if st.demo.is_some() => Geom::new(st.settings.notch_width.dp(), pages::PAGE_H + pages::extra(p, st), 32.0),
            Mode::Open(_) => Geom::new(st.settings.notch_width.dp(), pages::PAGE_H, 32.0),
            Mode::Tour(s) => Geom::new(st.settings.notch_width.dp(), pages::PAGE_H + st.ui.tour.extra(s), 32.0),
            Mode::Lyrics => Geom::new(pages::LYRICS_W, pages::PAGE_H, 32.0),
            Mode::Peek(PeekKind::Snip) => Geom::new(crate::snip_peek::W, 60.0, 19.0),
            // Was der Mac meldet, ist so breit wie sein Text, aber nie
            // schmaler als die geschlossene Notch: beim Melden schrumpft sie nicht.
            Mode::Peek(ref k) => {
                let fit = st.peek_fit.as_ref().filter(|(of, w)| of == k && *w > 0.0);
                let w = fit.map(|(_, w)| w.max(self.shut_w())).unwrap_or_else(|| crate::acting::peek_width(k, &st.settings));
                Geom::new(w, 60.0, 19.0)
            }
            Mode::Hud(ref k) => Geom::new(crate::acting::hud_width(k, st.scene).max(crate::acting::said_width(k, st)), 36.0, 16.0),
            Mode::Carry => Geom::new(pages::shelf::CARRY.0, pages::shelf::CARRY.1, pages::shelf::CARRY.2),
            Mode::Planner => Geom::new(st.planner_size.0, st.planner_size.1, 32.0),
            Mode::Panel(k) => Geom::new(
                st.settings.notch_width.dp(),
                (pages::panels::height(k, &st.panels, &st.ui.panels) + pages::panels::foot(st)).min(st.planner_size.1),
                32.0,
            ),
        };
        // Unter der Aussparung einer echten Notch, nicht dahinter. Darunter der
        // Streifen der Tour, ohne über den Bildschirm zu ragen.
        let mut h = g.h + self.cutout.1;
        let coach = self.coach_h(&self.mode());
        if coach > 0.0 {
            h = (h + coach).min(st.planner_size.1.max(pages::PAGE_H + coach) + self.cutout.1);
        }
        Geom::new(g.w.max(self.cutout.0), h, g.r)
    }

    // ---- Zeiger und Tastatur ----

    fn pettable(&self) -> bool {
        self.peek.is_none()
            && !self.expanded
            && self.st.settings.antics().petted
            && (self.st.visits.showing().is_some()
                || self.crowd.busy()
                || self.st.mascot.as_ref().is_some_and(|m| m.greeting()))
    }

    /// Die Sitzung, für die die Figur an `p` arbeitet, wenn es von ihr aus
    /// ein Ziel gibt (`worker_at` der Vorlage; anders als dort nur auf der
    /// Figur selbst, nicht auf der ganzen Notch).
    fn worker_at(&self, p: Point) -> Option<u64> {
        if self.expanded || self.peek.is_some() || self.hud.is_some() || self.away() || !self.on_drawn(p) {
            return None;
        }
        let x = p.x - self.surface_w / 2.0;
        let near = self.workers.iter().filter(|w| (x - w.0).abs() <= w.1);
        let session = near.min_by(|a, b| (x - a.0).abs().total_cmp(&(x - b.0).abs()))?.2;
        self.has_door(session).then_some(session)
    }

    /// Liegt `p` auf der Form `g` samt Schultern? Die durchsichtigen Ränder
    /// der Fläche daneben zählen nicht.
    fn in_shape(&self, p: Point, g: Geom) -> bool {
        let s = shoulder_for(g.r);
        // Versteckt neben einer echten Notch zählt das Zeigen auf diese.
        let tall = if g.h < 1.0 { self.cutout.1.max(g.h) } else { g.h };
        Rect::new((self.surface_w - g.w) / 2.0 - s, -1.0, g.w + 2.0 * s, tall + 3.0).contains(p)
    }

    /// Liegt `p` im Fenster über der gezeichneten Form, also ohne den
    /// Spielraum darunter? Nur dort meldet AppKit ein `mouseEntered`.
    fn on_drawn(&self, p: Point) -> bool {
        p.y < self.island.current().h && self.in_shape(p, self.island.current())
    }

    /// Auf der Form, wie sie gerade ist oder gleich sein wird.
    fn over_shape(&self, p: Point) -> bool {
        self.surface_w <= 0.0 || self.in_shape(p, self.island.current()) || self.in_shape(p, self.target_geom())
    }

    fn just_left(&self, now: f64) -> bool {
        !self.expanded && self.peek.is_none() && self.left.as_ref().is_some_and(|l| now - l.at < REOPEN_S)
    }

    /// Zählt der Zeiger bei `p` als auf der Notch? Neu dazu kommt er bei
    /// zugeklappter Notch ohne Meldung nur auf ihrer Zielform: was von einer
    /// schrumpfenden Meldung noch steht, öffnet nichts (D78 der Vorlage).
    fn on_notch(&self, p: Point, now: f64) -> bool {
        if self.input.down || self.st.drop_zone.is_some() || self.surface_w <= 0.0 {
            return true;
        }
        if self.hovering || self.expanded || self.peek.is_some() || self.just_left(now) {
            self.over_shape(p)
        } else {
            self.in_shape(p, self.target_geom())
        }
    }

    pub fn screen_pointer(&mut self, p: Point) {
        self.screen_now = Some(p);
    }

    /// Ob der Zeiger sich bewegt hat und das nicht das von macOS
    /// nachgelieferte `mouseEntered` eines ruhenden ist (`is_real_move` der
    /// Vorlage).
    fn is_real_move(&self) -> bool {
        let (Some(q), Some(p)) = (self.still_at, self.screen_now) else { return true };
        (q.x - p.x).abs() >= STILL || (q.y - p.y).abs() >= STILL
    }

    /// Eine Meldung ging, ohne die Notch zu öffnen: der Zeiger ist wieder
    /// draußen und kommt erst mit seiner nächsten Bewegung (`end_peek` der
    /// Vorlage).
    fn release_pointer(&mut self) {
        if self.expanded {
            return;
        }
        if self.hovering {
            self.input.mouse = None;
            self.pointer_left(clock::mono());
        }
        self.still_at = self.pointer_seen;
    }

    pub fn pointer_move(&mut self, p: Option<Point>) {
        clock::catch_up();
        let now = clock::mono();
        let mut still = false;
        if let Some(p) = p {
            still = !self.hovering && !self.is_real_move();
            self.pointer_at = Some(p);
            self.pointer_seen = self.screen_now;
        }
        let p = p.filter(|p| !still && (self.aside.away() || self.on_notch(*p, now)));
        let was = std::mem::replace(&mut self.input.mouse, p);
        if self.aside.away() {
            return;
        }
        let inside = p.is_some();
        // Der Punkt des Mikrofons und die Helfer neben dem Song halten sie zu.
        let held = p.is_some_and(|p| self.over_mic(p) || self.on_beside(p));
        let left_held = std::mem::replace(&mut self.pointer_held, held) && !held;
        if inside == self.hovering {
            if inside && held {
                self.hover.pointer_outside(now);
                return;
            }
            // Erst daneben, jetzt auf der Figur mit Ziel: nicht vorher aufklappen.
            let onto = |e: &Self| p.is_some_and(|p| e.worker_at(p).is_some()) && was.is_none_or(|q| e.worker_at(q).is_none());
            if !self.expanded && self.peek.is_none() && onto(self) {
                self.hover.pointer_outside(now);
                self.hold_for_figure(now);
            } else if inside && left_held && !self.expanded && self.peek.is_none() {
                // Vom Punkt oder den Helfern auf den Rest der Notch: wie eben angekommen.
                self.hover.pointer_inside(now);
            }
            return;
        }
        if !inside {
            if !self.snip_delays_close() {
                self.pointer_left(now);
            }
            return;
        }
        let back = self.just_left(now) && self.st.settings.hover.open_delay_s().is_some();
        self.hovering = true;
        self.still_at = None;
        self.auto_close_at = None;
        let on_figure = p.is_some_and(|p| self.pettable() && self.in_pet_zone(p) || self.worker_at(p).is_some());
        if held {
        } else if !self.expanded && self.peek.is_none() && on_figure {
            self.hold_for_figure(now);
        } else if !self.expanded && self.peek.is_some() {
            self.peek_held = false;
        } else if back {
            // Zurück, während sie sich noch schließt.
            self.come_back();
        } else {
            self.hover.pointer_inside(now);
        }
    }

    /// Auf der Figur (`on_mascot` der Vorlage): kurz Zeit zum Streicheln oder
    /// Klicken, dann klappt sie auf.
    fn hold_for_figure(&mut self, now: f64) {
        self.st.visits.hurry(now);
        self.crowd.hurry(now);
        self.figure_wait = true;
        self.arm_visit();
    }

    /// Hielt etwas die Notch offen, während der Zeiger ging, und ist das weg,
    /// beginnt jetzt die gewohnte Schließfrist.
    fn let_go(&mut self, now: f64) {
        if self.close_held && (!self.expanded || self.hovering) {
            self.close_held = false;
        } else if self.close_held && self.free_to_collapse() {
            self.close_held = false;
            self.hover.pointer_outside(now);
        }
    }

    fn pointer_left(&mut self, now: f64) {
        self.hovering = false;
        // Nicht der Zeiger ging: die offene Notch ist unter ihm geschrumpft.
        let g = self.target_geom();
        let below = self.expanded
            && now - self.shrank_at < SHRANK_S
            && self.pointer_at.is_some_and(|p| p.y > g.h && (p.x - self.surface_w / 2.0).abs() < g.w / 2.0);
        if below {
            self.hover.left_behind(now, self.st.settings.way_up.seconds());
        } else {
            self.hover.pointer_outside(now);
        }
    }

    /// Die offene Notch soll gerade schließen: ist, was sich dazwischen schob,
    /// die Auswahl eines Bildschirmfotos, bleibt sie, wie sie aufgenommen
    /// werden soll (`held_by_snip` der Vorlage). Gefragt wird in Abständen,
    /// solange sie das hält.
    fn held_by_snip(&mut self) -> bool {
        if !self.expanded || self.st.settings.hide_in_capture {
            return false;
        }
        let now = clock::mono();
        if self.snip_until.is_none_or(|t| now >= t) {
            self.snip_until = self.snipping.as_ref().is_some_and(|f| f()).then(|| now + SNIP_S);
        }
        self.snip_until.is_some()
    }

    /// Für das Schließen von selbst: gefragt wird nur, wenn sie sonst jetzt
    /// wirklich zuginge. Hält sie etwas anderes offen, endet auch das Fragen.
    fn snip_delays_close(&mut self) -> bool {
        if !self.free_to_collapse() {
            self.snip_until = None;
            return false;
        }
        self.held_by_snip()
    }

    /// Wo der Zeiger wirklich ist. AppKit meldet das Verlassen nicht immer,
    /// wenn sich das Fenster unter einem ruhenden Zeiger ändert; das wird hier
    /// nachgeholt. Hinein führt dieser Weg nie. `true`: nachgeholt.
    pub fn pointer_check(&mut self, p: Point) -> bool {
        clock::catch_up();
        self.pointer_now = Some(p);
        // Liegt er unangemeldet auf der gezeichneten Form, steht sein
        // `mouseEntered` noch aus: der Bezugspunkt bleibt der davor.
        if self.hovering || !self.on_drawn(p) {
            self.pointer_seen = self.screen_now;
        }
        if !self.hovering || self.aside.away() || self.input.down || self.st.drop_zone.is_some() {
            return false;
        }
        self.pointer_at = Some(p);
        if self.over_shape(p) {
            // Wieder darauf: nichts wird mehr gehalten.
            self.snip_until = None;
            return false;
        }
        if self.snip_delays_close() {
            return false;
        }
        self.input.mouse = None;
        self.pointer_left(clock::mono());
        true
    }

    /// Umschalt- und Befehlstaste beim nächsten Klick (Mehrfachauswahl).
    pub fn modifiers(&mut self, shift: bool, ctrl: bool) {
        self.input.shift = shift;
        self.input.ctrl = ctrl;
    }

    pub fn pointer_down(&mut self, p: Point) {
        clock::catch_up();
        self.double_press = false;
        let hit = self.hits.iter().rev().find(|h| h.rect.contains(p)).map(|h| h.id);
        self.input.mouse = Some(p);
        self.input.down = true;
        self.input.just_pressed = true;
        self.input.press_pos = Some(p);
        self.input.pressed_id = hit;
        // Auf einer arbeitenden Figur geht die Notch beim Drücken nicht auf.
        if self.worker_at(p).is_some() {
            self.hover.force_close();
        }
        // Ein Klick neben das Feld gibt die Tastatur zurück.
        if self.text_focus && self.input.focused.is_some() && self.input.focused != hit {
            self.input.focused = None;
            self.input.edit = None;
            self.text_focus = false;
        }
    }

    /// Der zweite Druck eines Doppelklicks; ein dritter zählt wieder einfach.
    pub fn double_down(&mut self, p: Point) {
        self.pointer_down(p);
        self.double_press = true;
    }

    /// Rechtsklick auf einen Knopf; `false`: dort ist keiner.
    pub fn right_click(&mut self, p: Point) -> bool {
        // Die Karten der Beispiele haben kein Menü.
        if self.st.demo.is_some() {
            return false;
        }
        let Some(id) = self.hits.iter().rev().find(|h| h.rect.contains(p)).map(|h| h.id) else { return false };
        // Eine Karte der Ablage: das Menü des Macs.
        if self.st.page == PageKind::Shelf && self.expanded {
            let card = self.st.store.shelf.items.iter().find(|i| crate::ui::wid_n("shelf.card", i.id) == id);
            if let Some(path) = card.map(|i| i.path.clone()) {
                self.request(json!({ "do": "shelf_menu", "path": path }));
                return true;
            }
        }
        self.input.mouse = Some(p);
        self.input.clicked = Some((id, MouseButton::Right));
        true
    }

    pub fn pointer_up(&mut self, p: Point) {
        clock::catch_up();
        self.input.down = false;
        let pressed = self.input.pressed_id.take();
        if let Some(id) = pressed {
            self.input.released = Some((id, p));
        }
        let hit = self.hits.iter().rev().find(|h| h.rect.contains(p)).map(|h| h.id);
        let double = std::mem::take(&mut self.double_press);
        // Draußen losgelassen, was gehalten war: beim Ziehen kam der Zeiger als
        // „darauf“ an, ein weiteres Verlassen meldet AppKit nicht.
        if pressed.is_some() && self.hovering && !self.over_shape(p) && !self.snip_delays_close() {
            self.pointer_left(clock::mono());
        }
        if pressed.is_some() && pressed == hit {
            self.input.clicked = hit.filter(|id| press_clicks(double, *id)).map(|id| (id, MouseButton::Left));
            // Beide Drücke auf demselben Widget: das meldet die Oberfläche als
            // Doppelklick (`input.doubled`).
            let first = std::mem::replace(&mut self.clicked_last, hit);
            self.input.doubled = hit.filter(|_| double && first == hit);
            return;
        }
        let now = clock::mono();
        if self.expanded || pressed.is_some() {
            return;
        }
        // Die durchsichtigen Ränder öffnen nichts, auch nicht beim Loslassen.
        let off = |q: Point| self.surface_w > 0.0 && !self.in_shape(q, self.island.current());
        if off(p) || self.input.press_pos.is_some_and(off) {
            return;
        }
        // Der zweite Klick öffnet nichts noch einmal; streicheln darf er.
        if double && (self.peek.is_some() || !self.pettable() || !self.in_pet_zone(p)) {
            return;
        }
        if let Some(session) = self.worker_at(p) {
            // Die Figur führt zu ihrer Sitzung; ein zweiter Klick nicht noch
            // einmal.
            self.hover.force_close();
            let from = self.input.press_pos.and_then(|q| self.worker_at(q));
            if !double && from == Some(session) {
                self.go_to_worker(session);
            }
            return;
        }
        if let Some(kind) = self.peek.clone() {
            // Die eines Helfers holt sein Fenster.
            if let PeekKind::Agent(n) = &kind {
                if self.go_to_agent(n.kind, &n.folder) {
                    return;
                }
            }
            // Ein Klick auf die Meldung öffnet ihre Seite.
            if let Some(p) = peek_page(&kind).filter(|p| pages::page_on(*p, &self.st.settings.pages)) {
                self.set_page(p);
                // Von einem Ausschnitt geht es zu den Bildern, wo er liegt.
                if kind == PeekKind::Snip {
                    self.st.ui.clipboard.images = true;
                }
            }
            self.expand();
            // Die Seite zeigt die Uhr, von der der Wecker sprach.
            if self.expanded && matches!(kind, PeekKind::PhaseOver | PeekKind::TimerOver) {
                self.st.clocks.chosen = choice_of(&kind);
            }
        } else if self.pettable() && self.in_pet_zone(p) {
            self.st.mascot = None;
            self.hover.force_close();
            if self.st.visits.showing().is_none() && self.crowd.busy() {
                let n = self.crowd.seats(now).count().max(1);
                let (x, w) = self.in_row(p.x - self.surface_w / 2.0);
                let q = draw::fit(w, n, self.crowd.more()).1;
                let x = x / q;
                self.crowd.pet(x, now, self.st.settings.antics());
            } else {
                if self.st.visits.showing().is_none() {
                    self.visits_by(None);
                }
                self.st.visits.pet(now, self.st.settings.antics());
            }
            self.arm_visit();
        } else {
            self.come_back();
        }
    }

    /// Esc: ein offenes Menü im Planer, sonst schließt die Notch.
    pub fn escape(&mut self) {
        if self.tour_takes_escape() {
            return self.end_tour();
        }
        if self.planner_open {
            let p = &mut self.st.ui.planner;
            if p.menu.take().is_some() || p.list_edit.take().is_some() {
                return;
            }
        }
        self.close();
    }

    /// Esc oder ein Klick daneben: schließt immer. Getipptes bleibt in den
    /// Feldern (Titel und Notizen sind schon gespeichert).
    pub fn close(&mut self) {
        if self.expanded {
            self.collapse();
        } else if self.peek.is_some() {
            self.end_peek();
        }
    }

    /// Wischen zur Seite: nächste Seite.
    pub fn swipe(&mut self, forward: bool) {
        clock::catch_up();
        if !self.expanded || self.planner_open || self.st.panel.is_some() {
            return;
        }
        if self.tour_step().is_some() {
            return self.turn_tour(forward);
        }
        let p = self.st.settings.pages;
        let next = if forward { self.st.page.next_on(&p) } else { self.st.page.prev_on(&p) };
        self.set_page(next);
    }

    /// Mausrad über dem aufgeklappten Teil (Rasten, + weg vom Nutzer).
    pub fn wheel(&mut self, notches: f32) {
        self.input.wheel += notches;
    }

    pub fn key(&mut self, k: KeyInput) {
        self.input.keys.push(k);
    }

    /// Text, den ein Feld kopiert hat.
    fn take_copy(&mut self) {
        if let Some(text) = self.input.copy_out.take() {
            self.request(json!({ "do": "copy_text", "text": text }));
        }
    }

    // ---- Auf und zu ----

    /// Der Zeiger öffnet: innerhalb der eingestellten Zeit mit dem, was beim
    /// Verlassen zu sehen war (`come_back` der Vorlage).
    fn come_back(&mut self) {
        let keep = self.st.settings.keep_place.seconds();
        let Some(left) = self.left.take().filter(|l| clock::mono() - l.at < keep) else {
            self.show_terminals();
            return self.expand();
        };
        if self.terminal_focused() {
            return;
        }
        self.unfold();
        if !self.expanded {
            return;
        }
        (self.seats.detail, self.seats.page) = (left.detail, left.cards);
        self.st.panel = left.panel;
        if let Some(session) = left.terminal.filter(|_| self.st.page == PageKind::Agents) {
            self.open_terminal(session);
        }
    }

    /// Zuklappen, weil der Zeiger ging: nur dann wird die Stelle gemerkt.
    fn slip_off(&mut self) {
        let terminal = self.terminal.as_ref().map(|t| t.session);
        let (detail, cards) = (self.seats.detail, self.seats.page);
        let left = Left { at: clock::mono(), panel: self.st.panel, terminal, detail, cards };
        self.collapse();
        self.left = Some(left);
    }

    /// Öffnet die Notch vom Anfang der Seite.
    fn expand(&mut self) {
        if self.terminal_focused() {
            return;
        }
        self.left = None;
        if !self.expanded && self.st.page == PageKind::Pomodoro {
            self.st.open_clocks();
        }
        self.st.ui.devices.back();
        self.seats.detail = None;
        self.seats.page = 0;
        self.st.ui.agents.back();
        self.unfold();
    }

    fn unfold(&mut self) {
        // Versteckt oder ausgewichen öffnet nichts: es stünde unbemerkt offen.
        if self.away() {
            return;
        }
        self.close_terminal();
        self.leave_rest(false);
        self.st.visits.clear();
        self.crowd.clear();
        // Bewusst geöffnet: die Meldung kommt nach dem Schließen wieder. Ein
        // Wecker gilt dagegen als gesehen.
        if !matches!(self.peek, Some(PeekKind::PhaseOver | PeekKind::TimerOver)) {
            self.requeue_peek();
        }
        self.open_later = None;
        self.peek = None;
        self.hud = None;
        self.expanded = true;
        // Erst hier: wer nur darum bittet, lässt den Zeiger-Zustand in Ruhe.
        self.hover.open_now();
        let now = clock::mono();
        if self.st.settings.devices.enabled && notchi_core::devices::schedule::stale(self.st.devices_round_s, now) {
            self.st.devices_round_s = Some(now);
            self.request(json!({ "do": "devices" }));
        }
        self.request_lyrics();
    }

    fn collapse(&mut self) {
        if self.terminal_focused() {
            return;
        }
        self.close_terminal();
        self.expanded = false;
        self.snip_until = None;
        self.planner_open = false;
        self.st.panel = None;
        self.st.drop_zone = None;
        self.auto_close_at = None;
        self.text_focus = false;
        self.input = Input { calm: self.input.calm, ..Input::default() };
        self.hits.clear();
        self.hover.force_close();
        self.show_next_alert();
        self.waiting_visit();
        self.play_along();
        self.tour_comes_back();
    }

    /// Nichts hält die Leiste offen: kein Textfeld, kein Druck, kein Planer,
    /// keine Datei darüber.
    fn free_to_collapse(&self) -> bool {
        !self.terminal.as_ref().is_some_and(|t| t.focused) && !self.text_focus && self.input.pressed_id.is_none() && !self.planner_open && self.st.drop_zone.is_none()
    }

    // ---- Zurückhalten und Nachholen ----

    /// Offen, im Vollbild oder zur Seite gewichen: was jetzt käme, sähe
    /// niemand (`covered` der Vorlage).
    fn covered(&self) -> bool {
        self.expanded || self.away() || self.st.carry
    }

    /// Im Vollbild oder zur Seite gewichen.
    fn away(&self) -> bool {
        self.fullscreen || self.aside.away()
    }

    /// Verdeckt oder von "Nicht stören" zurückgehalten (`held` der Vorlage):
    /// Erinnerungen warten und alles andere geht verloren.
    fn held(&self, who: Caller) -> bool {
        self.covered() || self.st.settings.hushes(who)
    }

    /// Die sichtbare Erinnerung kommt wieder, ohne zweiten Ton.
    fn requeue_peek(&mut self) {
        match self.peek {
            Some(PeekKind::Water) => self.water_queue.hidden_by_auto_open(),
            Some(PeekKind::Task(id)) => self.task_alerts.requeue_front(id),
            Some(PeekKind::Appointment(_)) => self.requeue_appointment(),
            Some(PeekKind::Tour) => self.requeue_tour(),
            Some(PeekKind::PhaseOver) => (self.pomodoro_pending, self.clock_told) = (true, true),
            Some(PeekKind::TimerOver) => (self.timer_pending, self.clock_told) = (true, true),
            Some(PeekKind::Move | PeekKind::AskAutostart) => self.waiting_peek = self.peek.clone(),
            _ => {}
        }
    }

    /// Nimmt die Meldung weg, ohne die nächste zu holen.
    fn dismiss_peek(&mut self) {
        self.peek_held = false;
        if self.peek.take().is_some() {
            self.release_pointer();
        }
    }

    /// Das Ende einer Phase, das auf eine sichtbare Notch wartete.
    fn release_pomodoro(&mut self) {
        if self.fullscreen || self.st.settings.hushes(Caller::Reminders) {
            return;
        }
        // Wurde er inzwischen wieder gestartet, gibt es nichts mehr zu sagen.
        let timer = std::mem::take(&mut self.timer_pending) && self.st.clocks.timer.rang();
        let phase = std::mem::take(&mut self.pomodoro_pending);
        let sound = !std::mem::take(&mut self.clock_told);
        // Nur eine Meldung: der Pomodoro zählt an seiner Stelle weiter.
        if timer {
            self.timer_alert(sound);
        } else if phase {
            self.pomodoro_alert(sound);
        }
    }

    /// "Nicht stören" vom Kürzel oder aus der Kopfzeile: zugeklappt sagt die
    /// Notch, wie es steht.
    fn set_dnd(&mut self, on: bool) {
        let mut s = self.st.settings.clone();
        s.dnd = on;
        // Beim Ausschalten kommt, was wartete: erst die Antwort.
        if !on {
            self.offer_hud(HudKind::Did(Did::Dnd(on)));
        }
        self.apply_settings(s);
        if on {
            self.offer_hud(HudKind::Did(Did::Dnd(on)));
        }
    }

    /// Frisch eingeschaltet, geht das Sichtbare zurück in seine Schlange;
    /// ausgeschaltet, kommt, was wartete.
    fn dnd_changed(&mut self) {
        let s = &self.st.settings;
        let hushed = self.peek.as_ref().and_then(alerts::caller_of).is_some_and(|c| s.hushes(c));
        if s.hushes(Caller::Mascot) || s.hushes(Caller::Helpers) {
            // Die eines Helfers, der darf, kommt von selbst wieder.
            self.st.visits.clear();
            self.crowd.clear();
        }
        if hushed {
            self.requeue_peek();
            self.dismiss_peek();
        }
        self.release_pomodoro();
        self.show_next_alert();
        self.waiting_visit();
        self.play_along();
    }

    /// Ins Vollbild: alles Offene schließt, die sichtbare Erinnerung geht
    /// zurück in ihre Schlange. Heraus: was wartete, kommt. Swift meldet nie
    /// ein Vollbild, während im Terminal getippt wird.
    fn set_fullscreen(&mut self, on: bool) {
        if on == self.fullscreen {
            return;
        }
        self.fullscreen = on;
        if on {
            self.st.carry = false;
            if self.expanded {
                self.collapse();
            }
            self.requeue_peek();
            self.dismiss_peek();
            self.hud = None;
            self.hover.force_close();
            self.hovering = false;
            self.input = Input { calm: self.input.calm, ..Input::default() };
            self.st.mascot = None;
            // Versteckt nichts bewegen: beim Zurückkommen ist sie schon zu.
            let g = self.target_geom();
            self.island.snap(g);
            self.transition.reset();
        } else {
            self.release_pomodoro();
            self.show_next_alert();
            self.waiting_visit();
            self.play_along();
        }
    }

    // ---- Eine Datei in der Luft ----

    /// Seit einem Moment zieht jemand eine Datei: die Notch kommt mit dem
    /// Ablageplatz hervor (`look_at_carry` der Vorlage). `at` ist der Zeiger,
    /// dem die Figur folgt. „Nicht stören“ hält das nicht auf.
    fn carry_here(&mut self, at: Option<Point>) {
        self.pointer_now = at.or(self.pointer_now);
        let s = &self.st.settings;
        if self.st.carry || !s.shelf_hint || !s.pages.shelf || self.locked || self.aside.locked() {
            return;
        }
        if self.fullscreen || self.expanded || self.aside.away() {
            return;
        }
        // Der Ablageplatz verdeckt die Erinnerung: statt dahinter abzulaufen,
        // kommt sie danach wieder.
        if self.showing() == notchi_core::activity::Showing::Reminder {
            self.requeue_peek();
            self.dismiss_peek();
        }
        self.st.carry = true;
        self.st.carry_since = clock::mono();
        self.leave_rest(false);
    }

    /// Das Ziehen ist vorbei: die Notch geht zurück, und was wartete, kommt.
    fn carry_over(&mut self) {
        if !std::mem::take(&mut self.st.carry) {
            return;
        }
        if !self.expanded {
            self.st.drop_zone = None;
            self.show_next_alert();
            self.waiting_visit();
        }
    }

    fn set_page(&mut self, p: PageKind) {
        self.st.panel = None;
        self.tour_gives_way();
        if p != self.st.page {
            self.st.page = p;
            match p {
                PageKind::Clipboard => self.st.ui.clipboard.start_over(),
                PageKind::Pomodoro => {
                    self.st.ui.clipboard.fold();
                    self.st.open_clocks();
                }
                _ => {}
            }
            self.st.store.last_page = p.key().to_string();
        }
    }
}
