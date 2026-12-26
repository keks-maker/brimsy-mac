//! Das Rex-Terminal in der Notch: welche Sitzung offen ist, wie groß die Form
//! wird und was ihre Kopfzeile zeigt. Das Terminal selbst zeichnet Swift.

use super::draw::own;
use super::seats::Card;
use super::Engine;
use crate::gfx::{TextStyle, Weight};
use crate::helper::Pane;
use crate::island::Geom;
use crate::pages::PageKind;
use crate::state::AppState;
use crate::ui::{wid, PillStyle, Ui};
use notchi_core::agent_hooks::Helper;
use notchi_core::geom::{palette, Point, Rect};
use notchi_core::i18n::percent;
use notchi_core::mascot::Pose;
use serde_json::json;

/// Höhe der Kopfzeile und Rand um das Terminal.
pub const HEADER: f32 = 42.0;
pub const EDGE: f32 = 10.0;
const MIN_W: f32 = 520.0;
const MIN_H: f32 = 120.0;
const SIZE: (f32, f32) = (1100.0, 700.0);

#[derive(Clone, Debug)]
pub struct Open {
    pub session: u64,
    pub pane: Pane,
    pub size: (f32, f32),
    /// Die Tastatur liegt im Terminal: dann bleibt die Notch offen.
    pub focused: bool,
    /// Sitzung oder Block gibt es so nicht mehr: keine Eingabe.
    pub locked: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Click {
    Back,
    Rex,
}

/// Die Fläche des Terminals in der Form `body`.
pub fn room(body: Rect, cutout: f32) -> Rect {
    let top = cutout + HEADER;
    Rect::new(body.x + EDGE, body.y + top, (body.w - 2.0 * EDGE).max(0.0), (body.h - top - EDGE).max(0.0))
}

impl Engine {
    pub(super) fn has_terminals(&self) -> bool {
        self.rex && self.seats.live().any(|s| s.pane.is_some())
    }

    pub(super) fn set_rex(&mut self, on: bool) {
        self.rex = on;
        self.save_own();
        if on {
            self.st.settings.pages.agents = true;
            self.save();
        } else {
            self.close_terminal();
        }
    }

    pub(super) fn set_rex_zoom(&mut self, zoom: i32) {
        if self.rex_zoom != zoom {
            self.rex_zoom = zoom;
            self.save_own();
        }
    }

    /// Vor dem Aufklappen mit dem Zeiger: die Karten, wenn es Terminals gibt.
    pub(super) fn show_terminals(&mut self) {
        if !self.expanded && self.has_terminals() {
            self.set_page(PageKind::Agents);
        }
    }

    /// Klick auf eine Karte; `false`: dafür bleibt es bei der Detailansicht.
    pub(super) fn open_terminal(&mut self, session: u64) -> bool {
        let Some(pane) = self.seats.pane_of(session).filter(|_| self.rex).cloned() else { return false };
        let start = self.seats.start_of(session, pane.pids.first().copied());
        self.request(json!({ "do": "terminal_open", "block": pane.block, "server": pane.server, "pids": pane.pids,
                             "start": start, "zoom": self.rex_zoom }));
        self.terminal = Some(Open { session, pane, size: SIZE, focused: false, locked: false });
        true
    }

    pub(super) fn close_terminal(&mut self) {
        if self.terminal.take().is_some() {
            self.request(json!({ "do": "terminal_close" }));
        }
    }

    /// Sitzung beendet oder eine andere im selben Block: sofort sperren.
    pub(super) fn check_terminal(&mut self) {
        let Some(t) = self.terminal.as_mut().filter(|t| !t.locked) else { return };
        let same = self.seats.pane_of(t.session).is_some_and(|p| p.block == t.pane.block && p.server == t.pane.server);
        if !same {
            t.locked = true;
            self.request(json!({ "do": "terminal_lock" }));
        }
    }

    pub(super) fn terminal_size(&mut self, w: f32, h: f32) {
        if let Some(t) = self.terminal.as_mut() {
            t.size = (w, h);
        }
    }

    pub(super) fn terminal_focus(&mut self, on: bool) {
        let Some(t) = self.terminal.as_mut() else { return };
        t.focused = on;
        if !on && !self.hovering {
            self.hover.pointer_outside(crate::clock::mono());
        }
    }

    /// Die Tastatur liegt im Terminal: dann schließt nur noch ein Klick
    /// daneben, „Zurück“, „In Rex öffnen“ oder der Schalter, und nichts nimmt
    /// ihm den Platz.
    pub(super) fn terminal_focused(&self) -> bool {
        self.terminal.as_ref().is_some_and(|t| t.focused)
    }

    /// Der Block ist nicht (mehr) der der Sitzung: zurück zur Detailansicht.
    /// Mit der Tastatur darin bleibt das Terminal gesperrt stehen.
    pub(super) fn terminal_unavailable(&mut self) {
        if self.terminal_focused() {
            if let Some(t) = self.terminal.as_mut() {
                t.locked = true;
            }
            self.request(json!({ "do": "terminal_lock" }));
            return;
        }
        let Some(session) = self.terminal.as_ref().map(|t| t.session) else { return };
        self.close_terminal();
        self.seats.unplace(session);
        self.seats.detail = Some(session);
    }

    pub(super) fn terminal_geom(&self) -> Geom {
        let (w, h) = self.terminal.as_ref().map_or(SIZE, |t| t.size);
        let (sw, sh) = self.screen;
        // Nur der Bildschirm begrenzt: das ganze Terminal soll zu sehen sein.
        let w = w.max(MIN_W).min(sw - 40.0);
        let h = h.max(MIN_H).min(sh - 10.0);
        Geom::new(w.max(self.cutout.0), h + self.cutout.1, 24.0)
    }

    /// Was die Kopfzeile zeigt; `None`: kein Terminal.
    pub(super) fn terminal_header(&self) -> Option<Header> {
        let t = self.terminal.as_ref().filter(|_| self.expanded && !self.aside.away())?;
        let card = self.all_cards().into_iter().find(|c| c.session == t.session);
        let limits = (self.st.settings.claude_limits && self.st.settings.agent_page.limits)
            .then(|| self.st.usage.iter().find(|(h, _)| *h == Helper::Claude))
            .flatten()
            .filter(|_| self.seats.of(t.session).is_some_and(|s| s.who == Helper::Claude.into()));
        let limits = limits.map_or_else(Vec::new, |(_, u)| {
            u.limits.iter().take(2).map(|l| (if l.minutes >= 1440 { "7d" } else { "5h" }, l.used)).collect()
        });
        Some(Header { card, limits })
    }

    pub(super) fn on_header(&mut self, click: Click) {
        match click {
            Click::Back => self.close_terminal(),
            Click::Rex => self.request(json!({ "do": "terminal_rex" })),
        }
    }
}

pub struct Header {
    card: Option<Card>,
    limits: Vec<(&'static str, f32)>,
}

pub fn draw_header(ui: &mut Ui, _st: &mut AppState, body: Rect, h: &Header) -> Option<Click> {
    let cy = body.y + HEADER / 2.0;
    let mut click = None;
    let back = Rect::from_center(Point::new(body.x + 24.0, cy), 24.0, 22.0);
    if ui.pill(wid("mac.term_back"), back, "‹", None, PillStyle::Neutral).clicked {
        click = Some(Click::Back);
    }
    let open_w = 100.0;
    let open = Rect::new(body.right() - 14.0 - open_w, cy - 12.0, open_w, 24.0);
    if ui.pill(wid("mac.term_rex"), open, own("In Rex öffnen", "Open in Rex"), None, PillStyle::Neutral).clicked {
        click = Some(Click::Rex);
    }
    let mut right = open.x - 12.0;
    let dim = TextStyle::new(10.0).color(palette::TEXT_DIM).tabular();
    for (name, used) in h.limits.iter().rev() {
        let r = Rect::new(right - 46.0, cy - 7.0, 46.0, 14.0);
        ui.c.text(&format!("{name} {}", percent(used.round().max(0.0) as u32)), r, &dim.right());
        right = r.x - 6.0;
    }
    let Some(card) = &h.card else {
        let r = Rect::new(body.x + 48.0, cy - 8.0, (right - body.x - 56.0).max(0.0), 16.0);
        ui.c.text(own("Sitzung beendet", "Session ended"), r, &TextStyle::new(12.0).color(palette::TEXT_DIM));
        return click;
    };
    let at = Point::new(body.x + 64.0, cy + 1.0);
    let outer = ui.c.save_transform();
    ui.c.scale_about(at, 0.72);
    let pose = match card.act {
        Some(_) => Pose::awake(),
        None if card.done => Pose::happy(),
        None => Pose { asleep: 1.0, ..Pose::awake() },
    };
    crate::mascot::draw_look(ui, Rect::from_center(at, 150.0, 30.0), pose, card.look.kind, card.look.tint);
    ui.c.restore_transform(outer);
    if let Some(share) = card.context {
        let r = Rect::new(right - 30.0, cy - 7.0, 30.0, 14.0);
        ui.c.text(&percent((share * 100.0).round() as u32), r, &dim.right());
        let bar = Rect::new(r.x - 40.0, cy - 2.0, 36.0, 4.0);
        ui.c.fill_rrect(bar, 2.0, palette::TRACK);
        ui.c.fill_rrect(Rect::new(bar.x, bar.y, (bar.w * share).max(4.0), bar.h), 2.0, palette::TEXT);
        right = bar.x - 10.0;
    }
    let x = body.x + 92.0;
    let width = (right - x).max(0.0);
    let name = TextStyle::new(12.0).weight(Weight::Semibold).color(palette::TEXT);
    ui.c.text(&card.folder, Rect::new(x, cy - 15.0, width, 16.0), &name);
    let ink = if card.act == Some(notchi_core::agent::Act::Wait) { palette::ORANGE } else { palette::TEXT_DIM };
    ui.c.text(&super::seats::doing(card), Rect::new(x, cy + 1.0, width, 14.0), &TextStyle::new(10.0).color(ink));
    click
}
