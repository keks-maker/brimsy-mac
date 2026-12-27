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
mod commands;
mod crowd;
mod draw;
pub use draw::equalizer_loop;
mod events;
mod mac;
mod seats;
mod state_json;
mod terminal;
#[cfg(test)]
mod tests;

use crate::gfx::Canvas;
use crate::island::{shoulder_for, Geom, Island};
use crate::pages::{self, PageKind};
use crate::services::lyrics::LyricsService;
use crate::state::{AppState, HudKind, Mode, PeekKind};
use crate::ui::{Hit, Input, KeyInput, MouseButton};
use crate::{clock, events::AppEvent, helper, link};
use notchi_core::store::LoadOutcome;
use notchi_core::agent::Signal;
use notchi_core::agent_hooks::Helper;
use notchi_core::alerts::TaskAlerts;
use notchi_core::cliphist::ClipHistory;
use notchi_core::geom::Point;
use notchi_core::hover::HoverFsm;
use notchi_core::i18n::{self, Lang};
use notchi_core::settings::Settings;
use notchi_core::store::Store;
use notchi_core::sysnews::{ChargerWatch, NetWatch};
use notchi_core::visit::BatteryWatch;
use notchi_core::water::ReminderQueue;
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};

pub const CLOSED_W: f32 = 150.0;
pub const CLOSED_H: f32 = 30.0;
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
}

pub struct Engine {
    pub st: AppState,
    /// Die Notch und die Figur für sich.
    pub canvas: [Canvas<'static>; 2],
    input: Input,
    hits: Vec<Hit>,
    island: Island,
    island_kind: u32,
    last_step: f64,
    hover: HoverFsm,
    hovering: bool,
    peek: Option<PeekKind>,
    peek_until: f64,
    peek_held: bool,
    hud: Option<HudKind>,
    hud_until: f64,
    expanded: bool,
    planner_open: bool,
    text_focus: bool,
    /// So breit darf die Notch zugeklappt sein, samt Schultern.
    max_width: f32,
    surface_w: f32,
    idle_s: f64,
    open_settings: u32,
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
    charger: ChargerWatch,
    net: NetWatch,
    last_wifi: Option<String>,
    battery_watch: BatteryWatch,
    charger_changed_at: Option<f64>,
    resumed_at: Option<f64>,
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
    auto_close_at: Option<f64>,
    seats: seats::Seats,
    watch: crate::proc::Watch,
    /// Wann zuletzt nach den Programmen gesehen wurde.
    swept: f64,
    /// Der Inhalt von `sessions.json`.
    saved_sessions: String,
    /// Fertige Sitzungen auch zugeklappt zeigen.
    keep_done: bool,
    /// Statt `st.crowd`: die Reihe mit vier Plätzen.
    crowd: crowd::Crowd,
    /// Jede Sitzung eine eigene Figur (eigene Einstellung der Brücke).
    per_session: bool,
    /// Rusty Files, wie Swift es liest.
    rusty: Option<mac::Rusty>,
    sys_dark: bool,
    aside: notchi_core::step_aside::Aside,
    rev: std::cell::Cell<u32>,
    /// Die Aussparung einer echten Notch (Breite, Höhe), sonst 0.
    cutout: (f32, f32),
    /// Ob Kopien mitgelesen werden (ab Werk nicht).
    clip_on: bool,
    /// Gezogene Ablagekarten, die verschoben worden sein können.
    moved_watch: Vec<u64>,
    /// Die Oberfläche bewegt den Equalizer auf einer eigenen Ebene.
    eq_layer: bool,
    /// Terminals aus Rex anzeigen und bedienen.
    rex: bool,
    /// Siehe `OwnPrefs`.
    rex_zoom: i32,
    /// Das offene Terminal.
    terminal: Option<terminal::Open>,
    /// Platz unter der Menüleiste.
    screen: (f32, f32),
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
    /// Jede Sitzung eine eigene Figur; ab Werk aus.
    per_session: bool,
    /// Terminals aus Rex anzeigen und bedienen; ab Werk aus.
    rex: bool,
    /// Schrift im Rex-Terminal: Punkte über oder unter der Größe aus Rex.
    rex_zoom: i32,
    /// Fertige Sitzungen auch zugeklappt zeigen; ab Werk aus.
    keep_done: bool,
}

impl Default for OwnPrefs {
    fn default() -> Self {
        Self { per_session: true, rex: false, rex_zoom: 0, keep_done: true }
    }
}

impl OwnPrefs {
    /// Ab Werk: die Extras der Mac-Version aus.
    fn fresh() -> Self {
        Self { per_session: false, keep_done: false, ..Self::default() }
    }
}

impl Engine {
    /// `exe` ist das Programm, das die Hooks starten sollen.
    pub fn new(exe: String, system_lang: &str, wake: Wake) -> Self {
        let data_dir = link::data_dir();
        let now = clock::mono();
        let path = data_dir.join("settings.json");
        let new = !path.exists();
        let (mut settings, keep_settings) = load_file::<Settings>(&path);
        if new {
            settings = mac::mac_defaults();
        }
        let settings = settings.sanitized();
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
            keep_done: own.keep_done,
            st,
            canvas: Default::default(),
            input: Default::default(),
            hits: Default::default(),
            island: Island::new(Geom::new(CLOSED_W, CLOSED_H, 14.0)),
            island_kind: 0,
            last_step: now,
            hover: HoverFsm::new(),
            hovering: false,
            peek: None,
            peek_until: 0.0,
            peek_held: false,
            hud: None,
            hud_until: 0.0,
            expanded: false,
            planner_open: false,
            text_focus: false,
            max_width: MAX_WIDTH,
            surface_w: CLOSED_W,
            idle_s: 0.0,
            open_settings: 0,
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
            charger: ChargerWatch::default(),
            net: NetWatch::default(),
            last_wifi: None,
            battery_watch: BatteryWatch::default(),
            charger_changed_at: None,
            resumed_at: None,
            keep_settings,
            keep_data,
            caps: None,
            brightness: None,
            task_alerts: TaskAlerts::default(),
            water_queue: ReminderQueue::default(),
            presence: notchi_core::water::Presence::new(clock::signed_in()),
            last_minute: None,
            pomodoro_pending: false,
            auto_close_at: None,
            moved_watch: Vec::new(),
            clip_on: false,
            seats: Default::default(),
            crowd: Default::default(),
            per_session: own.per_session,
            rex: own.rex,
            rex_zoom: own.rex_zoom.clamp(-15, 15),
            terminal: None,
            screen: (f32::MAX, f32::MAX),
            eq_layer: false,
            rusty: None,
            sys_dark: true,
            aside: Default::default(),
            cutout: (0.0, 0.0),
            rev: Default::default(),
        };
        if fresh {
            e.save_own();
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
        Ok(())
    }

    fn apply_language(&mut self) {
        let lang = if self.st.settings.language_chosen { self.st.settings.language } else { self.system_lang };
        i18n::set_lang(lang);
    }

    fn save(&self) {
        self.rev.set(self.rev.get().wrapping_add(1));
        if self.keep_settings || self.st.settings.from_a_newer_version() {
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
        if let Err(e) = notchi_core::store::save_json_compact_atomic(&path, &self.st.clips) {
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
        } else if self.st.page == PageKind::Music && self.st.settings.lyrics_mode && self.st.media.is_some() {
            Mode::Lyrics
        } else {
            Mode::Open(self.st.page)
        }
    }

    fn figures_out(&self) -> bool {
        self.st.mascot.is_some() || self.st.visits.showing().is_some() || !self.crowd.is_empty()
    }

    pub(crate) fn mode(&self) -> Mode {
        if self.expanded {
            self.open_mode()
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
        if self.st.visits.showing().is_some() {
            CLOSED_W
        } else if !self.crowd.is_empty() {
            self.crowd.width()
        } else if self.st.mascot.is_some() {
            CLOSED_W
        } else {
            crate::activities::closed_width(self.st.closed_text_w, crate::activities::closed_side(&self.st))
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
        let st = &self.st;
        let g = match self.mode() {
            _ if self.terminal.is_some() && self.expanded && !self.aside.away() => self.terminal_geom(),
            _ if self.aside.away() => return Geom::new(self.closed_w().min(80.0), 4.0, 2.0),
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
            Mode::Open(_) => Geom::new(st.settings.notch_width.dp(), pages::PAGE_H, 32.0),
            Mode::Lyrics => Geom::new(pages::LYRICS_W, pages::PAGE_H, 32.0),
            Mode::Peek(_) => Geom::new(310.0, 60.0, 19.0),
            Mode::Hud(_) => Geom::new(220.0, 36.0, 16.0),
            Mode::Planner => Geom::new(st.planner_size.0, st.planner_size.1, 32.0),
            Mode::Panel(k) => Geom::new(
                st.settings.notch_width.dp(),
                (pages::panels::height(k, &st.panels, &st.ui.panels) + pages::panels::foot(st)).min(st.planner_size.1),
                32.0,
            ),
        };
        // Unter der Aussparung einer echten Notch, nicht dahinter.
        Geom::new(g.w.max(self.cutout.0), g.h + self.cutout.1, g.r)
    }

    // ---- Zeiger und Tastatur ----

    fn pettable(&self) -> bool {
        self.peek.is_none()
            && !self.expanded
            && self.st.settings.mascot_mood != notchi_core::settings::MascotMood::Quiet
            && (self.st.visits.showing().is_some()
                || self.crowd.busy()
                || self.st.mascot.as_ref().is_some_and(|m| m.greeting()))
    }

    pub fn pointer_move(&mut self, p: Option<Point>) {
        clock::catch_up();
        let now = clock::mono();
        self.input.mouse = p;
        if self.aside.away() {
            return;
        }
        let inside = p.is_some();
        if inside == self.hovering {
            return;
        }
        self.hovering = inside;
        if !inside {
            self.hover.pointer_outside(now);
            return;
        }
        self.auto_close_at = None;
        if !self.expanded && self.peek.is_none() && self.pettable() {
            // Auf der Figur: kurz streicheln lassen, dann klappt sie auf.
            self.st.visits.hurry(now);
            self.crowd.hurry(now);
            self.arm_visit();
        } else if !self.expanded && self.peek.is_some() {
            self.peek_held = false;
        } else {
            self.hover.pointer_inside(now);
        }
    }

    /// Umschalt- und Befehlstaste beim nächsten Klick (Mehrfachauswahl).
    pub fn modifiers(&mut self, shift: bool, ctrl: bool) {
        self.input.shift = shift;
        self.input.ctrl = ctrl;
    }

    pub fn pointer_down(&mut self, p: Point) {
        clock::catch_up();
        let hit = self.hits.iter().rev().find(|h| h.rect.contains(p)).map(|h| h.id);
        self.input.mouse = Some(p);
        self.input.down = true;
        self.input.just_pressed = true;
        self.input.press_pos = Some(p);
        self.input.pressed_id = hit;
        // Ein Klick neben das Feld gibt die Tastatur zurück.
        if self.text_focus && self.input.focused.is_some() && self.input.focused != hit {
            self.input.focused = None;
            self.input.edit = None;
            self.text_focus = false;
        }
    }

    /// Rechtsklick auf einen Knopf; `false`: dort ist keiner.
    pub fn right_click(&mut self, p: Point) -> bool {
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
        if pressed.is_some() && pressed == hit {
            self.input.clicked = hit.map(|id| (id, MouseButton::Left));
            return;
        }
        let now = clock::mono();
        if self.expanded || pressed.is_some() {
            return;
        }
        if let Some(kind) = self.peek.clone() {
            // Ein Klick auf die Meldung öffnet ihre Seite.
            let page = match kind {
                PeekKind::Water => Some(PageKind::Water),
                PeekKind::Task(_) => Some(PageKind::Todo),
                PeekKind::Agent(_) => Some(PageKind::Agents),
                PeekKind::Gear { .. } => Some(PageKind::Devices),
                _ => None,
            };
            if let Some(p) = page.filter(|p| pages::page_on(*p, &self.st.settings.pages)) {
                self.set_page(p);
            }
            self.expand();
        } else if self.pettable() {
            self.st.mascot = None;
            self.hover.force_close();
            if self.st.visits.showing().is_none() && self.crowd.busy() {
                let n = self.crowd.seats(now).count().max(1);
                let q = draw::fit(self.closed_w(), n, self.crowd.more()).1;
                let x = (p.x - self.surface_w / 2.0) / q;
                self.crowd.pet(x, now);
            } else {
                if self.st.visits.showing().is_none() {
                    self.visits_by(None);
                }
                self.st.visits.pet(now);
            }
            self.arm_visit();
        } else {
            self.hover.open_now();
            self.show_terminals();
            self.expand();
        }
    }

    /// Esc: ein offenes Menü im Planer, sonst schließt die Notch.
    pub fn escape(&mut self) {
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

    fn expand(&mut self) {
        if self.terminal_focused() {
            return;
        }
        self.close_terminal();
        self.leave_rest(false);
        self.st.ui.devices.back();
        self.seats.detail = None;
        self.seats.page = 0;
        self.st.ui.agents.back();
        self.st.visits.clear();
        self.crowd.clear();
        self.peek = None;
        self.hud = None;
        self.expanded = true;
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
        self.planner_open = false;
        self.st.panel = None;
        self.st.drop_zone = None;
        self.auto_close_at = None;
        self.text_focus = false;
        self.input = Input::default();
        self.hits.clear();
        self.hover.force_close();
        self.show_next_alert();
        self.waiting_visit();
        self.play_along();
    }

    /// Nichts hält die Leiste offen: kein Textfeld, kein Druck, kein Planer,
    /// keine Datei darüber.
    fn free_to_collapse(&self) -> bool {
        !self.terminal.as_ref().is_some_and(|t| t.focused) && !self.text_focus && self.input.pressed_id.is_none() && !self.planner_open && self.st.drop_zone.is_none()
    }

    fn set_page(&mut self, p: PageKind) {
        self.st.panel = None;
        if p != self.st.page {
            self.st.page = p;
            self.st.store.last_page = p.key().to_string();
        }
    }
}
