//! Was die Einstellungen und der Mac zusätzlich verlangen: Aussehen (auch das
//! von Rusty Files), Zurücksetzen, Tastenkürzel, Ausweichen, Start bei
//! Anmeldung und die Töne. Die Regeln selbst stehen in `notchi_core`.

use super::alerts::PEEK_LEAVE_S;
use super::draw::own;
use super::looks::glass_look;
use super::Engine;
use crate::clock;
use crate::commands::Command;
use crate::gfx::{TextStyle, Weight};
use crate::icons::Icon;
use crate::pages::PageKind;
use crate::state::{AppState, Did, HudKind, PeekKind};
use crate::ui::{wid, PillStyle, Ui};
use notchi_core::chime::{wav, Chime};
use notchi_core::geom::{palette, Color, Rect};
use notchi_core::glass_prefs::{GlassMode, GlassPrefs};
use notchi_core::look::{look_for, Look};
use notchi_core::rusty_skin::{notch_accent, parse_hex, style_for};
use notchi_core::settings::{AgentShow, Settings, Style};
use notchi_core::shortcuts::{Action, Shortcuts};
use notchi_core::step_aside::Around;
use serde_json::{json, Value};

/// So viel Platz bekommt jede Seite neben einer echten Notch.
pub const WING: f32 = 64.0;

/// Was Rusty Files eingestellt hat.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rusty {
    pub dark: bool,
    pub black: bool,
    pub material: Material,
    /// 0 bis 100: wie stark eigene Flächen das Glas decken.
    pub surface: u8,
    pub own_accent: Option<u32>,
    pub system_accent: Option<u32>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Material {
    Glass,
    Finder,
    Solid,
}

/// Wie die Form gerade aussieht.
pub(super) struct Skin {
    pub look: Look,
    pub accent: Option<Color>,
    pub glass: u32,
}

impl Engine {
    pub(super) fn skin(&self) -> Skin {
        let s = &self.st.settings;
        // Folgt die Form Rusty Files?
        let (style, dark, see, rim, accent) = match self.rusty.filter(|_| s.follow_rusty_alone) {
            Some(r) => {
                let style = match r.material {
                    _ if r.black => Style::Classic,
                    Material::Glass => style_for("glass", r.dark),
                    Material::Finder => style_for("acrylic", r.dark),
                    Material::Solid => style_for("solid", r.dark),
                };
                let accent = notch_accent(r.dark, None, r.own_accent.or(r.system_accent), None);
                (style, r.dark, 1.0 - f32::from(r.surface.min(100)) / 100.0, 1.0, Some(Color::hex(accent)))
            }
            None => {
                let prefs = self.glass_prefs(s.style);
                let dark = match prefs.mode {
                    GlassMode::Dark => true,
                    GlassMode::Light => false,
                    GlassMode::Auto => self.sys_dark,
                };
                (s.style, dark, prefs.see_through, prefs.rim, None)
            }
        };
        let glass = match style {
            Style::Frost => 1,
            Style::Liquid => 2,
            _ => 0,
        };
        let look = if glass == 0 {
            // Ab Werk genau `look_for`.
            s.solid_prefs(style).map_or(*look_for(style), |p| p.look(style))
        } else {
            glass_look(dark, see, rim)
        };
        Skin { look, accent, glass }
    }

    fn glass_prefs(&self, style: Style) -> GlassPrefs {
        match style {
            Style::Frost => self.st.settings.frost_glass,
            _ => self.st.settings.liquid_glass,
        }
    }

    pub(super) fn on_rusty(&mut self, v: &Value) {
        if v["off"].as_bool().unwrap_or(false) {
            self.rusty = None;
            return;
        }
        let color = |k: &str| v[k].as_str().and_then(parse_hex);
        self.rusty = Some(Rusty {
            dark: v["dark"].as_bool().unwrap_or(true),
            black: v["black"].as_bool().unwrap_or(false),
            material: match v["material"].as_str() {
                Some("finder") => Material::Finder,
                Some("solid") => Material::Solid,
                _ => Material::Glass,
            },
            surface: v["surface"].as_u64().unwrap_or(50).min(100) as u8,
            own_accent: color("accent"),
            system_accent: color("system_accent"),
        });
    }

    /// Die Abschnitte `keys` zurück auf Werk oder, zum Rückgängigmachen, auf
    /// den Stand `from`.
    pub(super) fn on_reset(&mut self, v: &Value) {
        let keys: Vec<&str> = v["keys"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
        let from = serde_json::from_value::<Settings>(v["from"].clone()).unwrap_or_else(|_| mac_defaults());
        let next = notchi_core::defaults::take(&keys, &from, &self.st.settings);
        self.apply_settings(next);
    }

    /// `keys` wie "Ctrl+Alt+N"; ohne: das Kürzel entfällt.
    pub(super) fn on_shortcut_set(&mut self, v: &Value) {
        let Some(name) = v["action"].as_str() else { return };
        let Some(action) = action_named(name) else { return };
        let chord = v["keys"]
            .as_str()
            .and_then(|k| serde_json::from_value::<Shortcuts>(json!({ name: k })).ok().and_then(|s| s.get(action)));
        if v["keys"].is_string() && chord.is_none() {
            return;
        }
        self.st.settings.shortcuts.set(action, chord);
        self.save();
    }

    /// Ein gedrücktes Tastenkürzel.
    pub(super) fn on_action(&mut self, name: &str) {
        let Some(action) = action_named(name) else { return };
        // Wer im Terminal tippt, verliert es nicht an ein Kürzel.
        if self.terminal_focused() && !matches!(action, Action::Dnd | Action::Timer | Action::Drink | Action::Minimal | Action::Mic) {
            return;
        }
        let pages = self.st.settings.pages;
        // Versteckt oder ausgewichen öffnet kein Kürzel etwas.
        let away = self.away();
        match action {
            Action::Open if !away => match self.expanded {
                true => self.collapse(),
                false => self.expand(),
            },
            Action::Close => self.collapse(),
            Action::Settings => {
                self.collapse();
                self.open_settings = 1;
            }
            Action::Page(i) if !away => {
                let mut opened = None;
                if let Some(p) = PageKind::ALL.get(i as usize).copied().filter(|p| p.enabled(&pages)) {
                    if self.expanded && self.st.page == p && !self.planner_open {
                        self.collapse();
                    } else {
                        self.planner_open = false;
                        self.set_page(p);
                        self.expand();
                        opened = Some(p);
                    }
                }
                // Mit der Taste geholt: was man tippt, sucht schon.
                if opened == Some(PageKind::Clipboard) && self.expanded && crate::pages::clipboard::can_find(&self.st) {
                    self.input.edit = None;
                    self.input.focused = Some(crate::pages::clipboard::keys());
                    self.text_focus = true;
                }
            }
            Action::Planner if !away && pages.todo => {
                if self.planner_open {
                    self.collapse();
                } else {
                    self.open_planner(None);
                }
            }
            Action::NewTask if !away && pages.todo => {
                self.planner_open = false;
                self.set_page(PageKind::Todo);
                self.expand();
                let text = self.st.ui.todo.add_buf.clone();
                self.input.focus_field(wid("todo.add"), &text, notchi_core::todo::MAX_TITLE);
                self.text_focus = true;
            }
            Action::Dnd => self.set_dnd(!self.st.settings.dnd),
            Action::Mic => self.press_mic(),
            Action::Timer if pages.pomodoro => {
                self.toggle_chosen_clock();
            }
            Action::Drink if pages.water => self.drink(),
            Action::Aside => self.toggle_aside_lock(&Value::Null),
            Action::Minimal => {
                self.st.settings.minimal = !self.st.settings.minimal;
                self.save();
            }
            _ => {}
        }
    }

    fn around(&self, v: &Value) -> Around {
        let flag = |k: &str| v[k].as_bool().unwrap_or(false);
        Around {
            near: flag("near"),
            // In der Tour wird losgelassen, damit sie zurückkommt, und der
            // Zeiger liegt noch dort.
            over: flag("over") && !self.st.ui.tour.teaches_aside(),
            close: flag("close"),
            // Was offen ist, wurde so gewollt: Ausweichen gilt nur, bevor die
            // Notch sich öffnet (Umschalt heißt darin Großschreiben, Markieren).
            busy: self.expanded || self.input.down || self.st.drop_zone.is_some(),
            open: self.expanded,
        }
    }

    /// Weg: die Meldung bleibt stehen und läuft ungesehen nicht ab. Zurück:
    /// sie hat noch etwas Zeit, sonst kommt, was wartete.
    fn after_aside(&mut self, changed: Option<bool>) {
        match changed {
            Some(true) => {
                self.collapse();
                self.hud = None;
                self.hovering = false;
                self.tour_stepped_aside(true);
            }
            Some(false) => {
                self.tour_stepped_aside(false);
                if self.peek.is_some() {
                    self.peek_until = self.peek_until.max(clock::mono() + PEEK_LEAVE_S);
                }
                self.show_next_alert();
                self.waiting_visit();
                self.play_along();
            }
            None => {}
        }
    }

    /// Taste und Seitentaste, und wo der Zeiger ist.
    pub(super) fn on_aside_input(&mut self, v: &Value) {
        self.aside.key = v["key"].as_bool().unwrap_or(false);
        self.aside.button = v["button"].as_bool().unwrap_or(false);
        let at = self.around(v);
        let changed = self.aside.step(at);
        self.after_aside(changed);
    }

    pub(super) fn toggle_aside_lock(&mut self, v: &Value) {
        if self.terminal.is_some() || self.fullscreen {
            return;
        }
        let at = self.around(v);
        let changed = self.aside.toggle_lock(at);
        self.after_aside(changed);
        self.offer_hud(HudKind::Did(Did::Aside(self.aside.locked())));
    }

    /// Öffnen und Schließen: Warten und Tempo wie eingestellt.
    pub(super) fn apply_hover(&mut self) {
        let (open, close) = (self.st.settings.hover, self.st.settings.hover_close);
        self.hover.set_open_delay(open.open_delay_s());
        self.hover.set_close_delay(close.close_delay_s());
        self.island.set_speed(open.speed(), close.speed());
    }

    /// Ob der Mac Brimsy bei der Anmeldung startet. Wurde noch nie gefragt,
    /// fragt die Notch einmal.
    pub(super) fn on_login_state(&mut self, on: bool) {
        self.st.settings.autostart = on;
        if on {
            self.st.settings.autostart_asked = true;
        }
        self.save();
        if self.tour_at_login() {
            return;
        }
        if !self.st.settings.autostart_asked && !self.expanded && self.peek.is_none() {
            self.offer_system(PeekKind::AskAutostart);
        }
    }

    pub(super) fn answer_autostart(&mut self, on: bool) {
        self.st.settings.autostart_asked = true;
        self.st.settings.autostart = on;
        self.save();
        if on {
            self.request(json!({ "do": "login", "on": true }));
        }
        if self.peek == Some(PeekKind::AskAutostart) {
            self.end_peek();
        }
    }

    /// Spielt `c` im gewählten Klang. Je Programmlauf wird die Datei einmal mit
    /// dem Erzeugten verglichen, damit neue Melodien die alten ersetzen.
    pub(super) fn chime(&mut self, c: Chime) {
        let Some(voice) = self.st.settings.alert_sound.voice() else { return };
        let dir = self.data_dir.join("sounds");
        let path = dir.join(format!("{voice:?}-{c:?}.wav"));
        if !self.sounds_checked.contains(&path) || !path.is_file() {
            let fresh = wav(c, voice);
            if std::fs::read(&path).ok().as_ref() != Some(&fresh) {
                let _ = std::fs::create_dir_all(&dir);
                // Umbenennen ersetzt in einem Schritt: wer gerade abspielt,
                // behält die alte Datei ganz.
                let tmp = path.with_extension(format!("{}.tmp", std::process::id()));
                if std::fs::write(&tmp, &fresh).and_then(|()| std::fs::rename(&tmp, &path)).is_err() {
                    let _ = std::fs::remove_file(&tmp);
                    // Die alte Datei taugt noch zum Abspielen.
                    if !path.is_file() {
                        return;
                    }
                }
            }
            self.sounds_checked.insert(path.clone());
        }
        self.request(json!({ "do": "sound", "path": path }));
    }
}

/// Die Vorgaben ab Werk auf dem Mac: die Figur bleibt, solange gearbeitet
/// wird.
pub(super) fn mac_defaults() -> Settings {
    let mut s = Settings::default();
    s.agents.show = AgentShow::Always;
    // Der Downloads-Ordner fragt nach einer Erlaubnis: erst beim Einschalten.
    s.shelf_downloads = false;
    s
}

fn action_named(name: &str) -> Option<Action> {
    // Der Name ist der, unter dem das Kürzel gespeichert wird.
    let probe: Shortcuts = serde_json::from_value(json!({ name: "Ctrl+Alt+A" })).ok()?;
    let action = probe.iter().next().map(|(a, _)| a);
    action
}

/// "Beim Anmelden starten?" mit Nein und Ja.
pub(super) fn draw_login_question(ui: &mut Ui, st: &mut AppState, body: Rect) {
    let at = |x: f32, y: f32, w: f32, h: f32| Rect::new(body.x + x, body.y + y, w, h);
    let no_at = at(body.w - 96.0, 19.0, 40.0, 22.0);
    let yes_at = at(body.w - 52.0, 19.0, 42.0, 22.0);
    let mut near = |key: &str, r: Rect| {
        let to = if ui.hovered(r) { 1.0 } else { 0.0 };
        ui.ease(wid(key), 0.0, to, 0.18)
    };
    let lean = (near("peek.ask_yes.near", yes_at), near("peek.ask_no.near", no_at));
    // Die Figur, der man ansieht, zu welchem Knopf der Zeiger geht (`draw_question`).
    let x = if crate::acting::draw_side(ui, st, body, &PeekKind::AskAutostart, lean) {
        crate::acting::ASK_X
    } else {
        ui.c.icon(Icon::Bolt, at(21.0, 20.0, 20.0, 20.0), palette::TEXT);
        50.0
    };
    let title = TextStyle::new(12.5).weight(Weight::Semibold);
    ui.c.text(own("Beim Anmelden starten?", "Start at login?"), at(x, 12.0, 160.0, 18.0), &title);
    let sub = TextStyle::new(11.0).color(palette::TEXT_DIM);
    ui.c.text(own("Änderbar in Einstellungen", "Change it in Settings"), at(x, 31.0, 160.0, 14.0), &sub);
    let no = ui.pill(wid("peek.ask_no"), no_at, own("Nein", "No"), None, PillStyle::Neutral);
    let style = PillStyle::Primary(palette::BLUE);
    let yes = ui.pill(wid("peek.ask_yes"), yes_at, own("Ja", "Yes"), None, style);
    if no.clicked || yes.clicked {
        st.cmds.push(Command::AnswerAutostart(yes.clicked));
    }
}
