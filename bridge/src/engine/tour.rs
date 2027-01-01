//! Die Tour für neue Nutzer in Betrieb (`app/tour.rs` des Originals): wann sie
//! sich anbietet, was als gemacht zählt und was jeder Knopf tut. Die Schritte
//! stehen in `notchi_core::tour`, das Gezeichnete in `pages::tour`,
//! `pages::coach` und `pages::stage` der Vorlage.
//!
//! Anders als dort: keine Taskleisten-Reihe (der Mac hat sein Menü), keine
//! Führung im Einstellungsfenster, und Wörter, die nur auf Windows passen,
//! werden beim Zeichnen ersetzt.

use super::draw::own;
use super::Engine;
use crate::clock;
use crate::commands::{ClipCmd, TourCmd};
use crate::demo::{self, Demo};
use crate::pages::tour::{aside_trigger, Phase, Photo};
use crate::pages::PageKind;
use crate::state::{Mode, PeekKind};
use notchi_core::agent_hooks::Helper;
use notchi_core::agent_hooks::Links;
use notchi_core::hush::Caller;
use notchi_core::step_aside::Trigger;
use notchi_core::tour::{Has, Step, Task, Tour, View, Won, OFFERS};
use notchi_core::{t, tf};
use serde_json::json;

/// So lange bleibt die Notch nach dem Ausschnitt offen (`SNIP_STAYS_S`).
const SNIP_STAYS_S: f64 = 12.0;
/// Die Beispieldaten weichen den echten: die Seite geht aus und kommt wieder.
const DIP_OUT_S: f64 = 0.15;
const DIP_IN_S: f64 = 0.22;

#[derive(Default)]
pub(super) struct TourState {
    /// Die Begrüßung wartet, bis die Notch frei ist.
    pub due: bool,
    /// Die Anmeldung wurde schon gemeldet: nur beim ersten Mal wird angeboten.
    pub login_seen: bool,
    /// Ob der Mac ein Trackpad hat (meldet die App).
    pub trackpad: bool,
    /// Ob Bildschirmfotos beobachtet werden (meldet die App).
    pub watches_snips: bool,
    /// Bis dahin bleibt sie nach dem Ausschnitt offen.
    pub snip_until: Option<f64>,
    /// Seit wann die Beispieldaten ausgeblendet werden.
    dip: Option<f64>,
}

impl Engine {
    /// Die Notch ist offen, ohne dass etwas anderes vorgeht.
    fn tour_free(&self) -> bool {
        self.expanded && !self.planner_open && self.st.drop_zone.is_none() && self.terminal.is_none()
    }

    /// Die Auswahlseite, die statt der Seite zu sehen ist.
    pub(super) fn tour_step(&self) -> Option<Step> {
        self.st.ui.tour.choice().filter(|_| self.tour_free() && self.st.panel.is_none())
    }

    /// Um so viel verlängert der Streifen die Notch in `m`.
    pub(super) fn coach_h(&self, m: &Mode) -> f32 {
        let over = matches!(m, Mode::Open(_) | Mode::Lyrics | Mode::Panel(_));
        if over && self.tour_free() && self.st.ui.tour.coaching() {
            crate::pages::coach::H
        } else {
            0.0
        }
    }

    /// Die Penumbra um die Notch: nicht, während man sieht, was man
    /// ausschneidet.
    pub(crate) fn tour_dims(&self) -> bool {
        let t = &self.st.ui.tour;
        t.phase == Phase::On && self.tour_free() && !self.fullscreen && t.asked() != Some(Task::Snap)
    }

    // ---- Anbieten ----

    /// Die erste Meldung der Anmeldung nach dem Start. `true`: die Tour fragt
    /// alles selbst.
    pub(super) fn tour_at_login(&mut self) -> bool {
        if std::mem::replace(&mut self.tour.login_seen, true) || self.st.settings.tour_offers == 0 {
            return self.tour.due || self.peek == Some(PeekKind::Tour);
        }
        self.tour.due = true;
        self.offer_tour();
        true
    }

    /// Die Begrüßung, sobald die Notch frei ist. Sie zählt nur, wenn sie zu
    /// sehen war.
    pub(super) fn offer_tour(&mut self) {
        if !self.tour.due || self.held(Caller::Pc) || self.peek.is_some() || self.hud.is_some() {
            return;
        }
        self.tour.due = false;
        self.st.settings.tour_offers = self.st.settings.tour_offers.saturating_sub(1);
        self.save();
        self.st.ui.tour.greeted = clock::mono();
        self.show_peek(PeekKind::Tour, false);
    }

    /// Etwas verdeckte sie, bevor geantwortet wurde: sie kommt wieder, als
    /// dasselbe Mal.
    pub(super) fn requeue_tour(&mut self) {
        self.tour.due = true;
        self.st.settings.tour_offers = (self.st.settings.tour_offers + 1).min(OFFERS);
        self.save();
    }

    fn no_more_offers(&mut self) {
        self.tour.due = false;
        if self.st.settings.tour_offers != 0 {
            self.st.settings.tour_offers = 0;
            self.save();
        }
    }

    // ---- Ablauf ----

    /// Von der Begrüßung oder aus den Einstellungen.
    pub(super) fn take_tour(&mut self) {
        let found = self.found;
        let has = self.tour_has(found);
        self.open_tour(Tour::begin(has), found);
    }

    fn tour_has(&self, found: Links) -> Has {
        let s = &self.st.settings;
        Has {
            pages: crate::pages::bits(&s.pages).count_ones() > 1,
            snip: s.pages.clipboard && s.clip_images,
            aside: aside_trigger(s).is_some(),
            mascot: s.mascot,
            helpers: found.any(),
            startup: !s.autostart,
        }
    }

    fn open_tour(&mut self, tour: Tour, found: Links) {
        // Die Begrüßung ist beantwortet, nicht verdeckt.
        if self.peek == Some(PeekKind::Tour) {
            self.peek = None;
        }
        self.no_more_offers();
        self.planner_open = false;
        self.st.panel = None;
        self.text_focus = false;
        demo::drop_from(&mut self.st);
        self.st.touchpad.present = self.tour.trackpad;
        let now = clock::mono();
        self.st.ui.tour.start(tour, found, &self.st.settings, now);
        self.skip_row();
        self.set_the_stage();
        self.expand();
        // Das Öffnen konnte eine Seite verlangen: hier nicht.
        self.st.ui.tour.phase = Phase::On;
    }

    /// Die Zeile der Taskleiste gibt es auf dem Mac nicht: ihr Schritt wird
    /// übersprungen, das „Gut!“ davor bleibt.
    fn skip_row(&mut self) {
        if self.st.ui.tour.step() != Some(Step::Row) {
            return;
        }
        let now = clock::mono();
        let held = self.st.ui.tour.due().is_some();
        if held {
            // Weiter nimmt zuerst nur das Lob weg.
            self.st.ui.tour.turn(true, now);
        }
        self.st.ui.tour.turn(true, now);
        if held {
            self.st.ui.tour.cheer(Won::Task, self.st.page, 0, now);
        }
    }

    /// Nach jedem Bild: was gerade gemacht wurde, und ob das Nächste dran ist.
    /// `true`: etwas hat sich geändert, es braucht ein Bild.
    pub(super) fn look_at_tour(&mut self) -> bool {
        if self.st.ui.tour.step().is_none() && self.st.demo.is_none() {
            return false;
        }
        let before = self.tour_mark();
        let now = clock::mono();
        if self.st.ui.tour.phase == Phase::On && self.tour_free() {
            let v = View {
                page: self.st.page.index() as u8,
                pages: crate::pages::bits(&self.st.settings.pages),
                panel: self.st.panel,
                // Ohne Zeile und Windows-Taste; der Schritt wird übersprungen.
                row: false,
                key: false,
            };
            self.st.ui.tour.see(v, self.st.page, now);
        }
        self.st.ui.tour.settle(now);
        self.skip_row();
        self.set_the_stage();
        self.look_at_photo();
        self.look_at_chosen();
        before != self.tour_mark()
    }

    fn tour_mark(&self) -> (Option<Step>, Option<Task>, Option<Step>, bool, u64) {
        let t = &self.st.ui.tour;
        let due = t.due().map_or(0, f64::to_bits);
        (t.step(), t.asked(), t.choice(), self.st.demo.is_some(), due)
    }

    /// Beispieldaten, solange geübt wird, sonst weg.
    fn set_the_stage(&mut self) {
        if self.st.ui.tour.staged() {
            if self.st.demo.is_none() {
                let st = &mut self.st;
                st.demo = Some(Box::new(Demo::new(&st.settings, st.now, st.wall, st.local)));
            }
            self.tour.dip = None;
            self.st.page_dip = 1.0;
        } else if self.st.demo.is_some() && self.tour.dip.is_none() {
            if self.expanded && !self.input.calm {
                self.tour.dip = Some(clock::mono());
            } else {
                demo::drop_from(&mut self.st);
            }
        }
    }

    /// Zu Beginn eines Bilds: die Seite auf halbem Weg. `true`: läuft noch.
    pub(super) fn step_dip(&mut self) -> bool {
        let Some(t0) = self.tour.dip else { return false };
        let t = clock::mono() - t0;
        self.st.page_dip = if t < DIP_OUT_S {
            1.0 - (t / DIP_OUT_S) as f32
        } else {
            demo::drop_from(&mut self.st);
            ((t - DIP_OUT_S) / DIP_IN_S).min(1.0) as f32
        };
        if t >= DIP_OUT_S + DIP_IN_S {
            self.tour.dip = None;
        }
        self.tour.dip.is_some()
    }

    /// Der Ausschnitt ist dran: die Bilder zeigen, und das Foto in seine Karte.
    fn look_at_photo(&mut self) {
        if self.st.ui.tour.asked() != Some(Task::Snap) || !self.tour_free() {
            return;
        }
        if !std::mem::replace(&mut self.st.ui.tour.at_images, true) {
            self.show_demo_images();
        }
        let now = clock::mono();
        let alone = self.input.calm || !self.st.settings.mascot;
        let wall = self.st.wall;
        let Some(p) = &mut self.st.ui.tour.photo else { return };
        let s = p.scene(now, alone);
        if !p.landed && s.photo.is_some_and(|k| k > 0.999) {
            p.landed = true;
            if let Some(d) = &mut self.st.demo {
                d.add_snip(p.size.0, p.size.1, p.hash, &p.name, wall);
            }
        }
        if p.landed && !s.moving && self.st.ui.tour.snapped(now) {
            self.tour.snip_until = Some(now + SNIP_STAYS_S);
            self.auto_close_at = self.tour.snip_until;
        }
    }

    /// Ob das Foto noch in Bewegung ist.
    pub(super) fn tour_photo_moving(&self) -> bool {
        let alone = self.input.calm || !self.st.settings.mascot;
        self.st.ui.tour.photo.as_ref().is_some_and(|p| p.scene(clock::mono(), alone).moving || !p.landed)
    }

    fn look_at_chosen(&mut self) {
        if !self.tour_free() || self.st.page != PageKind::Clipboard {
            return;
        }
        let Some(c) = self.st.demo.as_mut().map(|d| d.take_chosen()) else { return };
        self.st.ui.tour.chose(c, clock::mono());
        self.skip_row();
    }

    fn show_demo_images(&mut self) {
        if self.st.page != PageKind::Clipboard {
            self.set_page(PageKind::Clipboard);
        }
        if let Some(d) = &mut self.st.demo {
            d.show_images();
        }
    }

    /// Ein echtes Bildschirmfoto, während danach gefragt wird: es geht in die
    /// Tour, nicht in eine Meldung. `false`: jetzt nicht.
    pub(super) fn tour_takes_snip(&mut self, clip: u64) -> bool {
        if self.st.ui.tour.asked() != Some(Task::Snap) {
            return false;
        }
        if self.st.ui.tour.photo.is_none() {
            self.start_photo(Photo::default());
            self.photo_is(clip);
        }
        true
    }

    fn start_photo(&mut self, p: Photo) {
        self.st.ui.tour.photo = Some(p);
        if self.expanded {
            self.hover.open_now();
        } else {
            self.expand();
        }
        // Die Aufnahme beginnt, wenn man sie sieht.
        if let Some(p) = self.st.ui.tour.photo.as_mut() {
            p.at = clock::mono();
        }
        self.st.ui.tour.at_images = true;
        self.show_demo_images();
    }

    /// Das Bild, auf das das Foto wartete, ist gespeichert: es fehlt die
    /// Vorschau.
    fn photo_is(&mut self, id: u64) {
        let Some(c) = self.st.clips.image(id) else { return };
        let (name, size, hash) = (c.name.clone(), (c.w, c.h), c.hash);
        let Some(p) = self.st.ui.tour.photo.as_mut().filter(|p| p.name.is_empty()) else { return };
        (p.name, p.size, p.hash) = (name.clone(), size, hash);
        self.clip_cmd(ClipCmd::WantThumbs(vec![name]));
    }

    /// Solange das Foto läuft und eine Weile danach bleibt sie offen, auch
    /// wenn der Zeiger woanders ist.
    pub(super) fn tour_keeps_open(&self) -> bool {
        let t = &self.st.ui.tour;
        match t.asked() {
            Some(Task::Snap) => t.photo.is_some(),
            Some(Task::Found) => self.tour.snip_until.is_some_and(|u| clock::mono() < u),
            _ => false,
        }
    }

    // ---- Was anderes dazwischenkommt ----

    /// Eine verlangte Seite, die eine Auswahl verdecken würde, wartet, bis die
    /// Notch zu ist.
    pub(super) fn tour_gives_way(&mut self) {
        let t = &mut self.st.ui.tour;
        if t.choice().is_some() {
            t.phase = Phase::Aside;
        }
    }

    /// Beim nächsten Öffnen geht es dort weiter; der Abschied kommt nicht
    /// zweimal.
    pub(super) fn tour_comes_back(&mut self) {
        let t = &mut self.st.ui.tour;
        match t.phase {
            Phase::Aside => t.phase = Phase::On,
            Phase::On if t.step() == Some(Step::Done) => t.phase = Phase::Over,
            _ => {}
        }
    }

    /// Die Einstellungen wurden geöffnet, als danach gefragt wurde. Eine
    /// Führung darin gibt es auf dem Mac nicht: der Abschied wartet, bis die
    /// Notch wieder aufgeht.
    pub(super) fn tour_in_settings(&mut self) {
        let t = &mut self.st.ui.tour;
        if t.phase == Phase::On && t.step() == Some(Step::Settings) {
            t.turn(true, clock::mono());
        }
    }

    pub(super) fn tour_stepped_aside(&mut self, away: bool) {
        self.st.ui.tour.stepped_aside(away, clock::mono());
        self.skip_row();
    }

    /// Esc zählt, solange man sie sieht.
    pub(super) fn tour_takes_escape(&self) -> bool {
        let coached = self.coach_h(&self.mode()) > 0.0 && !self.text_focus;
        self.tour_step().is_some() || coached || (self.peek == Some(PeekKind::Tour) && self.hovering)
    }

    /// Kreuz, Fertig oder Esc.
    pub(super) fn end_tour(&mut self) {
        self.no_more_offers();
        if self.peek == Some(PeekKind::Tour) {
            return self.end_peek();
        }
        let Some(step) = self.st.ui.tour.step() else { return };
        if self.st.ui.tour.choice().is_some() {
            self.tour_passed(step);
        }
        self.st.ui.tour.phase = Phase::Over;
        self.st.ui.tour.photo = None;
        self.st.touchpad.present = false;
        demo::drop_from(&mut self.st);
        self.tour.dip = None;
        self.st.page_dip = 1.0;
        // Aus den Einstellungen geöffnet, ohne Zeiger darüber: sie schließt.
        if !self.hovering && self.expanded && self.free_to_collapse() {
            self.collapse();
        }
    }

    pub(super) fn turn_tour(&mut self, forward: bool) {
        if let Some(left) = self.st.ui.tour.turn(forward, clock::mono()) {
            if forward {
                self.tour_passed(left);
            }
        }
        self.skip_row();
    }

    /// Eine Frage hinter sich zu lassen heißt, sie zu beantworten.
    fn tour_passed(&mut self, step: Step) {
        let s = &mut self.st.settings;
        let asked = match step {
            Step::Startup => &mut s.autostart_asked,
            Step::Helpers => &mut s.links_asked,
            _ => return,
        };
        if !std::mem::replace(asked, true) {
            self.save();
        }
    }

    pub(super) fn tour_cmd(&mut self, c: TourCmd) {
        match c {
            TourCmd::Begin => self.take_tour(),
            TourCmd::End => self.end_tour(),
            TourCmd::Turn(forward) => self.turn_tour(forward),
            TourCmd::Jumped => {
                self.st.ui.tour.jumped(clock::mono());
                self.skip_row();
            }
            TourCmd::Snap => {
                if self.st.ui.tour.photo.is_none() {
                    self.start_photo(demo::photo());
                }
            }
            // Ohne Zeile nie gefragt.
            TourCmd::Keep(_) => self.turn_tour(true),
            TourCmd::Face(kind) => {
                let mut s = self.st.settings.clone();
                s.mascot_kind = kind;
                self.apply_settings(s);
                self.st.ui.tour.picked(clock::mono());
            }
            TourCmd::Link(h, on) => self.tour_link(h, on),
            TourCmd::Startup(on) => {
                self.st.settings.autostart = on;
                self.st.settings.autostart_asked = true;
                self.save();
                if on {
                    self.request(json!({ "do": "login", "on": true }));
                }
                self.turn_tour(true);
            }
        }
    }

    fn tour_link(&mut self, h: Helper, on: bool) {
        self.st.ui.tour.show_link(h, on);
        self.on_link(Some(h), on);
        let linked = self.st.settings.agent_links.get(h);
        self.st.ui.tour.link_is(h, linked);
    }

    // ---- Wörter ----

    /// Was die Zeichendateien der Vorlage auf dem Mac anders sagen müssen.
    pub(super) fn tour_words(&self) -> Vec<(&'static str, String)> {
        let t = &self.st.ui.tour;
        if t.step().is_none() {
            return Vec::new();
        }
        let mut out: Vec<(&'static str, String)> = Vec::new();
        let pc = |s: &'static str| (s, s.replace("PC", "Mac"));
        match t.choice() {
            Some(Step::Face) => out.push(pc(t!(
                "Le enseña qué pasa en su PC. En Configuración hay más, con colores y nombre.",
                "It shows you what your PC is up to. Settings has more of them, with colors and a name."
            ))),
            Some(Step::Startup) => out.push((
                t!("¿Iniciar con Windows?", "Start with Windows?"),
                own("Beim Anmelden starten?", "Start at login?").to_string(),
            )),
            _ => {}
        }
        match t.asked() {
            Some(Task::Snap) => {
                out.push((t!("Mayús", "Shift"), "⇧".to_string()));
                out.push(("S", "4".to_string()));
                if !self.tour.watches_snips {
                    out.push((t!("Haga un recorte", "Take a snip"), own("Ausschneiden", "Taking a snip").to_string()));
                    out.push((t!("O mire cómo lo hago yo.", "Or watch me do it."), own("Ich mache es vor.", "Watch me do it.").to_string()));
                }
            }
            Some(Task::Several) => {
                out.push((t!("Mantenga Ctrl y pulse otro.", "Hold Ctrl and click another."), own("⌘ halten und ein weiteres anklicken.", "Hold ⌘ and click another.").to_string()));
                out.push(("Ctrl", "⌘".to_string()));
            }
            Some(Task::Aside) => {
                let mac = |k: Trigger| match k {
                    Trigger::Ctrl => Some("⌃"),
                    Trigger::Alt => Some("⌥"),
                    Trigger::Shift => Some("⇧"),
                    _ => None,
                };
                let trigger = aside_trigger(&self.st.settings);
                if let Some((sign, name)) = trigger.and_then(mac).zip(trigger.and_then(crate::pages::tour::trigger_name)) {
                    // Die Zeile kommt fertig mit dem Namen der Taste.
                    let from = tf!("Mantenga {} y suelte: vuelvo solo.", "Hold {} and let go: I come right back.", name);
                    let to = tf!("Mantenga {} y suelte: vuelvo solo.", "Hold {} and let go: I come right back.", sign);
                    out.push((leak(from), to));
                    out.push((name, sign.to_string()));
                }
            }
            _ => {}
        }
        out
    }
}

/// Die Ersetzungen brauchen feste Texte; die der Tasten sind wenige und stets
/// dieselben, je Wort nur einmal angelegt.
fn leak(s: String) -> &'static str {
    use std::sync::Mutex;
    static KNOWN: Mutex<Vec<&'static str>> = Mutex::new(Vec::new());
    let mut known = KNOWN.lock().unwrap_or_else(std::sync::PoisonError::into_inner);
    if let Some(found) = known.iter().find(|k| **k == s) {
        return found;
    }
    let s: &'static str = Box::leak(s.into_boxed_str());
    known.push(s);
    s
}

#[cfg(test)]
mod tests {
    use super::super::tests::{requests, run, Sandbox};
    use super::*;
    use serde_json::Value;

    /// Ein Ordner ohne alles, wie bei einem neuen Nutzer.
    fn new_user(name: &str) -> Sandbox {
        let sb = Sandbox::new(name);
        std::fs::remove_file(sb.dir.join("bridge.json")).unwrap();
        sb
    }

    fn login(e: &mut Engine) {
        e.command(&json!({ "cmd": "login_state", "on": false }));
        run(e, 101.0, 0.5);
    }

    fn greets(e: &Engine) -> bool {
        e.peek == Some(PeekKind::Tour)
    }

    fn next(e: &mut Engine, at: f64) {
        e.command(&json!({ "cmd": "tour_next" }));
        run(e, at, 1.5);
    }

    #[test]
    fn a_new_user_is_greeted_and_not_asked_about_the_login_beside_it() {
        let sb = new_user("tour-new");
        let mut e = sb.engine();
        login(&mut e);
        assert!(greets(&e));
        assert_eq!(e.st.settings.tour_offers, OFFERS - 1);
    }

    #[test]
    fn whoever_has_settings_or_data_is_never_offered_it() {
        for (i, (file, content)) in
            [("settings.json", "{}"), ("data.json", "{}"), ("clipboard.json", "{}"), ("bridge.json", "{}")].into_iter().enumerate()
        {
            let sb = new_user(&format!("tour-old{i}"));
            std::fs::write(sb.dir.join(file), content).unwrap();
            let mut e = sb.engine();
            login(&mut e);
            assert!(!greets(&e), "{file}");
            assert_eq!(e.st.settings.tour_offers, 0, "{file}");
        }
    }

    #[test]
    fn unanswered_it_is_offered_once_more_at_the_next_start_and_then_never() {
        let sb = new_user("tour-twice");
        for (start, shown) in [(1, true), (2, true), (3, false)] {
            let mut e = sb.engine();
            login(&mut e);
            assert_eq!(greets(&e), shown, "Start {start}");
        }
    }

    #[test]
    fn covered_it_waits_and_comes_as_the_same_offer() {
        let sb = new_user("tour-full");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "fullscreen", "on": true }));
        login(&mut e);
        assert!(!greets(&e));
        assert_eq!(e.st.settings.tour_offers, OFFERS);
        e.command(&json!({ "cmd": "fullscreen", "on": false }));
        run(&mut e, 102.0, 1.0);
        assert!(greets(&e));
        e.command(&json!({ "cmd": "open", "on": true }));
        assert_eq!(e.st.settings.tour_offers, OFFERS, "verdeckt, nicht verbraucht");
    }

    #[test]
    fn it_goes_through_without_the_taskbar_row_and_switches_nothing_on() {
        let sb = new_user("tour-walk");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "set", "settings": { "mascot": true } }));
        login(&mut e);
        let before = (e.st.settings.agent_links, e.st.settings.autostart, e.st.settings.snip_notice);
        e.command(&json!({ "cmd": "tour" }));
        run(&mut e, 110.0, 1.5);
        assert!(e.st.demo.is_some(), "Beispiele");
        assert!(e.tour_dims());
        assert_eq!(e.st.settings.tour_offers, 0);
        let mut steps = Vec::new();
        for i in 0..30 {
            let Some(step) = e.st.ui.tour.step() else { break };
            if steps.last() != Some(&step) {
                steps.push(step);
            }
            if step == Step::Done {
                break;
            }
            next(&mut e, 120.0 + 3.0 * f64::from(i));
        }
        run(&mut e, 300.0, 3.0);
        let said = super::super::tests::texts(&e);
        assert!(said.contains("¡Eso es todo!"), "Abschied: {said:?} {:?} {:?}", e.st.ui.tour.phase, e.st.ui.tour.coaching());
        run(&mut e, 300.0, 3.0);
        assert!(super::super::tests::texts(&e).contains("¡Eso es todo!"), "der Abschied steht da");
        assert!(!steps.contains(&Step::Row), "{steps:?}");
        assert!(steps.contains(&Step::Snip) && steps.ends_with(&[Step::Settings, Step::Done]), "{steps:?}");
        assert!(e.st.demo.is_none(), "am Ende die eigenen Daten");
        assert_eq!((e.st.settings.agent_links, e.st.settings.autostart, e.st.settings.snip_notice), before);
        let asked: Vec<Value> = requests(&mut e);
        assert!(!asked.iter().any(|r| r["do"] == "login" || r["do"] == "clip_on"), "{asked:?}");
        assert!(!sb.dir.join("data.json").exists() || !std::fs::read_to_string(sb.dir.join("data.json")).unwrap().contains("Ejemplo"));
    }

    #[test]
    fn closing_the_notch_keeps_the_step_and_escape_ends_it() {
        let sb = Sandbox::new("tour-pause");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "tour" }));
        run(&mut e, 110.0, 1.0);
        next(&mut e, 112.0);
        let at = e.st.ui.tour.step();
        e.command(&json!({ "cmd": "open", "on": false }));
        run(&mut e, 115.0, 3.0);
        assert!(e.st.demo.is_none() || !e.expanded);
        e.command(&json!({ "cmd": "open", "on": true }));
        run(&mut e, 120.0, 1.0);
        assert_eq!(e.st.ui.tour.step(), at);
        e.escape();
        run(&mut e, 122.0, 1.0);
        assert_eq!(e.st.ui.tour.step(), None);
        assert!(e.st.demo.is_none());
    }

    #[test]
    fn a_startup_yes_is_the_only_way_to_the_login_item() {
        let sb = Sandbox::new("tour-login");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "tour" }));
        run(&mut e, 110.0, 1.0);
        e.tour_cmd(TourCmd::Startup(true));
        assert!(e.st.settings.autostart && e.st.settings.autostart_asked);
        assert!(requests(&mut e).iter().any(|r| r["do"] == "login"));
    }

    #[test]
    fn a_real_snip_counts_only_while_it_is_asked_for() {
        let sb = Sandbox::new("tour-snip");
        let mut e = sb.engine();
        assert!(!e.tour_takes_snip(1));
        e.command(&json!({ "cmd": "tour" }));
        run(&mut e, 110.0, 1.0);
        while e.st.ui.tour.step() != Some(Step::Snip) {
            next(&mut e, 112.0);
        }
        run(&mut e, 130.0, 2.0);
        e.tour_cmd(TourCmd::Snap);
        run(&mut e, 140.0, 8.0);
        assert_eq!(e.st.ui.tour.asked(), Some(Task::Found), "das Foto liegt in seiner Karte");
    }
}
