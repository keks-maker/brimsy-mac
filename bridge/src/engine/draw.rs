//! Zeit, Geometrie und Zeichnen.

use super::alerts::PEEK_LEAVE_S;
use super::{Engine, Frame, CLOSED_H, CLOSED_W};
use crate::commands::Command;
use crate::gfx::{TextStyle, Weight};
use crate::icons::Icon;
use crate::island::{shoulder_for, MAX_SHOULDER};
use crate::pages::{self, PageKind};
use crate::services::rusty_dock::Panel;
use crate::state::{AppState, Mode, PeekKind};
use crate::ui::{wid, Hit, Input, PillStyle, Ui};
use crate::{activities, clock, winfmt};
use notchi_core::crowd::MORE_W;
use notchi_core::geom::{palette, Color, Point, Rect};
use notchi_core::hover::HoverEvent;
use notchi_core::t;
use notchi_core::mascot::{rest_wait, Mascot, Pose, BREATH_FPS, SLEEP_AFTER_S};
use notchi_core::settings::{MascotKind, MascotTint};
use notchi_core::visit::{Moment, Visits, SIP_FPS, STAY_FPS};
use std::sync::PoisonError;

const MASCOT_FPS: f64 = 30.0;

/// Was das Zeichnen verlangt.
#[derive(Default)]
struct Asked {
    anim: bool,
    live: Option<f64>,
    focus: Option<bool>,
}

impl Engine {
    /// Ein Bild: Zeit und Ruhezeit kommen von der Oberfläche.
    pub fn frame(&mut self, now: f64, wall: f64, idle_s: f64) -> Frame {
        clock::set(now, wall);
        self.idle_s = idle_s;
        self.st.now = now;
        self.st.wall = clock::wall();
        self.st.local = clock::local_now();

        let (signals, events) = {
            let mut inbox = self.inbox.lock().unwrap_or_else(PoisonError::into_inner);
            (std::mem::take(&mut inbox.signals), std::mem::take(&mut inbox.events))
        };
        for s in &signals {
            self.on_agent(s);
        }
        for e in events {
            self.on_app_event(e);
        }
        self.tick(now);

        // Geometrie
        let target = self.target_geom();
        let kind = activities::content_key(&self.mode());
        if target != self.island.target() {
            let new = kind != self.island_kind;
            self.island.set_target(target, now, new);
        }
        self.island_kind = kind;
        let dt = (now - self.last_step).clamp(0.0, 0.05) as f32;
        self.island.step(if dt == 0.0 { 1.0 / 60.0 } else { dt }, now);
        self.last_step = now;

        let mut asked = Asked { anim: !self.island.settled(), ..Asked::default() };
        let mut frame = Frame::default();
        let mode = self.mode();
        let closed = matches!(mode, Mode::Rest | Mode::Closed);

        // Eine Form vom oberen Rand: zugeklappt, offen und dazwischen.
        self.canvas[0].clear();
        self.hits.clear();
        let g = self.island.current();
        let t = self.island.target();
        let (surface_w, surface_h) = if closed && self.island.settled() {
            // Nicht breiter als nötig: daneben liegt die Menüleiste.
            (g.w + 2.0 * shoulder_for(g.r), g.h)
        } else {
            (g.w.max(t.w) * 1.06 + 2.0 * MAX_SHOULDER, g.h.max(t.h) * 1.08 + 2.0)
        };
        self.surface_w = surface_w;
        frame.w = surface_w;
        frame.h = surface_h;
        let body = Rect::new((surface_w - g.w) / 2.0, 0.0, g.w, g.h);
        // Der Inhalt liegt in seiner Zielgröße; die Form wächst darüber.
        let lay = Rect::new((surface_w - t.w) / 2.0, 0.0, t.w, t.h);
        let alpha = self.island.content_alpha();
        let compact = self.compact();
        // Noch nicht eingeschaltet und nichts da: die Seite erklärt sich.
        let offer_clips = mode == Mode::Open(PageKind::Clipboard)
            && !self.clip_on
            && self.st.clips.items.is_empty()
            && self.st.clips.images.is_empty();
        let mut enable = false;
        self.draw_surface(now, &mut asked, |ui, st| {
            island_shape(ui, body, g.r);
            ui.c.clip(body);
            let before = ui.c.set_alpha_mul(alpha);
            if closed {
                draw_closed(ui, st, lay, &mode, compact);
            } else if offer_clips {
                enable = draw_clip_offer(ui, lay);
                pages::header::draw(ui, st, lay, false);
            } else {
                draw_mode(ui, st, &mode, lay);
            }
            ui.c.reset_alpha(before);
            ui.c.unclip();
        });
        self.input.end_frame();
        if enable {
            self.request(serde_json::json!({ "do": "clip_on" }));
        }
        let had = !self.st.cmds.is_empty();
        self.run_commands();
        asked.anim |= had;

        match asked.focus {
            Some(on) => self.text_focus = on,
            // Ein Feld, das nicht mehr gezeichnet wird, verliert die Tastatur.
            None if self.text_focus && !self.hits.iter().any(|h| Some(h.id) == self.input.focused) => {
                self.text_focus = false;
                self.input.focused = None;
                self.input.edit = None;
            }
            None => {}
        }

        frame.fps = if asked.anim { 60.0 } else { asked.live.unwrap_or(0.0) as f32 };
        frame.next_wake = self.next_wake(now, wall);
        frame.resting = u32::from(self.st.mascot.is_some());
        frame.open = u32::from(self.expanded);
        frame.open_settings = std::mem::take(&mut self.open_settings);
        // Die Tastatur nur, solange ein Feld angeklickt ist.
        frame.wants_keys = u32::from(self.expanded && self.text_focus);
        frame
    }

    /// Alles, was mit der Zeit geschieht.
    fn tick(&mut self, now: f64) {
        match self.hover.tick(now) {
            Some(HoverEvent::Open) => {
                if !self.expanded && self.peek.is_none() {
                    self.expand();
                }
            }
            Some(HoverEvent::Close) if self.expanded => {
                if self.free_to_collapse() {
                    self.collapse();
                } else {
                    self.hover.open_now();
                    self.hover.pointer_outside(now);
                }
            }
            _ => {}
        }
        if self.auto_close_at.is_some_and(|t| now >= t) {
            self.auto_close_at = None;
            if !self.hovering && self.free_to_collapse() {
                self.collapse();
            }
        }
        if self.peek.is_some() && now >= self.peek_until {
            if self.hovering {
                self.peek_held = true;
                self.peek_until = now + PEEK_LEAVE_S;
            } else {
                self.end_peek();
            }
        }
        if self.hud.is_some() && now >= self.hud_until {
            self.hud = None;
            self.show_next_alert();
            self.waiting_visit();
            self.play_along();
        }
        if self.net.due().is_some_and(|t| now >= t) {
            let news = self.net.tick(now);
            self.net_news(news);
        }
        self.arm_visit();
        if self.st.agents.next_change(now).is_none() {
            // Ein verlorener oder beendeter Helfer verschwindet hier.
            if !self.st.crowd.is_empty() || self.st.visits.showing().is_some_and(|v| v.stays()) {
                self.play_along();
            }
        } else {
            self.play_along();
        }
        self.pomodoro_tick();
        self.check_minute();
        self.rest(now);
    }

    /// Wann wieder nachsehen.
    fn next_wake(&self, now: f64, wall: f64) -> f64 {
        let mut wakes: Vec<f64> = Vec::new();
        wakes.extend(self.hover.next_deadline());
        wakes.extend(self.peek.as_ref().map(|_| self.peek_until));
        wakes.extend(self.hud.as_ref().map(|_| self.hud_until));
        wakes.extend(self.auto_close_at);
        wakes.extend(self.net.due());
        wakes.extend(self.st.agents.next_change(now));
        wakes.extend(self.st.crowd.next_change());
        wakes.extend(self.st.visits.showing().filter(|v| !v.stays()).map(|v| v.until()));
        let timer_seen = self.expanded && self.st.page == PageKind::Pomodoro;
        wakes.extend(self.st.pomodoro.next_wake(clock::wall(), timer_seen).map(|w| now + w.max(0.02)));
        match &self.st.mascot {
            Some(m) => wakes.extend(m.next_change(now)),
            None if self.can_rest() => {
                let wait = rest_wait(self.idle_s, f64::from(self.st.settings.mascot_after_s));
                wakes.push(now + wait.max(0.05));
            }
            None => {}
        }
        // Die Uhr, Aufgaben und Wasser: zur nächsten Minute.
        let seconds = f64::from(self.st.local.second) + wall.fract().max(0.0);
        wakes.push(now + (60.0 - seconds).max(0.2));
        wakes.into_iter().filter(|t| *t > now).reduce(f64::min).unwrap_or(0.0)
    }

    fn draw_surface(&mut self, now: f64, asked: &mut Asked, f: impl FnOnce(&mut Ui, &mut AppState)) {
        let mut canvas = std::mem::take(&mut self.canvas[0]);
        let mut input = std::mem::take(&mut self.input);
        let mut hits: Vec<Hit> = std::mem::take(&mut self.hits);
        {
            let mut ui = Ui::new(&mut canvas, &mut input, &mut hits, now);
            f(&mut ui, &mut self.st);
            asked.anim |= ui.anim_requested() || ui.repaint_requested();
            if ui.live_requested() {
                let fps = ui.live_fps().unwrap_or(MASCOT_FPS);
                asked.live = Some(asked.live.map_or(fps, |f| f.max(fps)));
            }
            asked.focus = ui.focus_request().or(asked.focus);
        }
        self.canvas[0] = canvas;
        self.input = input;
        self.hits = hits;
    }

    /// Eine Figur für sich (Einstellungen und Bilder): 0 in Ruhe, 1
    /// arbeitend, 2 schlafend; `t` Sekunden in der Szene. Fläche 2.
    pub fn preview(&mut self, kind: MascotKind, tint: MascotTint, state: u32, t: f64) {
        let pose = match state {
            1 => {
                let mut v = Visits::default();
                v.here = true;
                v.stay(notchi_core::agent::Act::Write, 0.0);
                v.showing().map_or(Pose::awake(), |v| v.pose(t, (0.0, 0.0)))
            }
            2 => Mascot::new(0.0, 3, SLEEP_AFTER_S).pose(SLEEP_AFTER_S + 2.0 + t),
            _ => Mascot::new(0.0, 3, SLEEP_AFTER_S).pose(2.0 + t),
        };
        let mut canvas = std::mem::take(&mut self.canvas[1]);
        canvas.clear();
        let (mut input, mut hits) = (Input::default(), Vec::new());
        let mut ui = Ui::new(&mut canvas, &mut input, &mut hits, t);
        let body = Rect::new(10.0, 0.0, CLOSED_W, CLOSED_H);
        island_shape(&mut ui, body, 14.0);
        crate::mascot::draw_look(&mut ui, body, pose, kind, tint);
        self.canvas[1] = canvas;
    }
}

/// Die Zwischenablage ist ab Werk aus: kurz sagen, was sie tut, und ein Knopf.
fn draw_clip_offer(ui: &mut Ui, body: Rect) -> bool {
    let text = TextStyle::new(12.0).color(palette::TEXT_DIM).center();
    let line = |dy: f32| Rect::new(body.x + 20.0, body.y + dy, body.w - 40.0, 18.0);
    ui.c.text(t!("Brimsy merkt sich, was Sie kopieren.", "Brimsy keeps what you copy."), line(48.0), &text);
    ui.c.text(t!("macOS fragt dabei womöglich nach.", "macOS may ask you to allow it."), line(66.0), &text);
    let button = Rect::from_center(Point::new(body.center().x, body.y + 105.0), 100.0, 24.0);
    ui.pill(wid("mac.clip_on"), button, t!("Activar", "Turn on"), None, PillStyle::Primary(palette::BLUE)).clicked
}

/// Die Leiste zugeklappt: Figuren, sonst Uhr, Akku und Equalizer.
fn draw_closed(ui: &mut Ui, st: &mut AppState, body: Rect, mode: &Mode, compact: bool) {
    let now = clock::mono();
    let who = st.visits.showing().and_then(|v| v.who);
    crate::mascot::choose(&st.settings.mascot_look(who));
    let calm_pose = |mut p: Pose| {
        if compact {
            p.extra = None;
        }
        p
    };
    ui.c.clip(body);
    if let Some(v) = st.visits.showing() {
        let pose = calm_pose(v.pose(now, (0.0, 0.0)));
        crate::mascot::draw_mascot(ui, body, pose);
        if v.stays() && !v.changing(now) && pose.hidden == 0.0 {
            ui.request_live_fps(STAY_FPS);
        } else if v.moment == Moment::Sip {
            ui.request_live_fps(SIP_FPS);
        } else {
            ui.request_live();
        }
    } else if !st.crowd.is_empty() && !compact && squeeze(st, body.w) >= SQUEEZE_MIN {
        draw_crowd(ui, st, body);
    } else if let Some((_, v)) = st.crowd.seats(now).next() {
        // Nur Platz für eine: die erste, daneben wie viele es noch sind.
        let look = st.settings.mascot_look(v.who);
        let pose = calm_pose(v.pose(now, (0.0, 0.0)));
        let others = st.crowd.seats(now).count() - 1 + st.crowd.more();
        let face = if others > 0 { body.offset(-MORE_W / 2.0, 0.0) } else { body };
        crate::mascot::draw_look(ui, face, pose, look.kind, look.tint);
        draw_more(ui, body, others);
        ui.request_live_fps(STAY_FPS);
    } else if let (Some(m), Mode::Rest) = (&st.mascot, mode) {
        crate::mascot::draw_mascot(ui, body, calm_pose(m.pose(now)));
        if m.animating(now) {
            if m.asleep(now) {
                ui.request_live_fps(BREATH_FPS);
            } else {
                ui.request_live();
            }
        }
    } else if compact && st.settings.mascot {
        crate::mascot::draw_mascot(ui, body, Pose::awake());
    } else {
        // Ein langer Text (Datum) macht die Leiste breiter.
        let w = ui.c.measure(&activities::closed_label(st), &activities::closed_style(), 10_000.0).0;
        if (w - st.closed_text_w).abs() > 0.5 {
            st.closed_text_w = w;
            ui.request_repaint();
        }
        activities::draw_closed(ui, st, body);
    }
    ui.c.unclip();
}

/// Enger rücken die Figuren nicht: darunter nur noch eine und die Zahl.
const SQUEEZE_MIN: f32 = 0.6;

/// Der Anteil, auf den die Abstände der Figuren schrumpfen, damit sie in `w`
/// passen: die Figuren bleiben, wie sie sind.
pub(super) fn squeeze(st: &AppState, w: f32) -> f32 {
    if st.crowd.is_empty() || w >= st.crowd.width() {
        return 1.0;
    }
    // Ränder und "+2" bleiben, die Plätze werden schmaler.
    let fixed = 28.0 + if st.crowd.more() > 0 { MORE_W } else { 0.0 };
    ((w - fixed) / (st.crowd.width() - fixed)).clamp(0.1, 1.0)
}

fn draw_more(ui: &mut Ui, body: Rect, more: usize) {
    if more == 0 {
        return;
    }
    let at = Rect::new(body.right() - MORE_W - 6.0, body.y, MORE_W, body.h);
    let style = TextStyle::new(12.0).weight(Weight::Semibold).color(Color::white(0.6)).center();
    ui.c.text(&format!("+{more}"), at, &style);
}

/// Wie `crowd::draw` des Originals, mit zusammengerückten Plätzen.
fn draw_crowd(ui: &mut Ui, st: &AppState, body: Rect) {
    let now = clock::mono();
    let q = squeeze(st, body.w);
    let mut calm = !st.crowd.sliding(now);
    for (x, visit) in st.crowd.seats(now) {
        let pose = visit.pose(now, (0.0, 0.0));
        calm &= visit.stays() && !visit.changing(now) && pose.hidden == 0.0;
        let look = st.settings.mascot_look(visit.who);
        crate::mascot::draw_look(ui, body.offset(x * q, 0.0), pose, look.kind, look.tint);
    }
    draw_more(ui, body, st.crowd.more());
    if calm {
        ui.request_live_fps(STAY_FPS);
    } else {
        ui.request_live();
    }
}

fn draw_mode(ui: &mut Ui, st: &mut AppState, m: &Mode, body: Rect) {
    crate::mascot::choose(&st.settings.mascot_look(None));
    match m {
        Mode::Open(page) => {
            pages::draw_open(ui, st, body, *page);
            date_opens_calendar(ui, st, body);
        }
        Mode::Lyrics => pages::draw_lyrics_mode(ui, st, body),
        Mode::Peek(PeekKind::Water) => activities::draw_water_peek(ui, st, body),
        Mode::Peek(PeekKind::Task(id)) => activities::draw_task_peek(ui, st, body, *id),
        Mode::Peek(PeekKind::Move) => crate::move_peek::draw(ui, st, body),
        Mode::Peek(k) => {
            let told = matches!(k, PeekKind::Agent(n) if crate::agent_peek::draw(ui, st, body, n));
            if !told {
                activities::draw_system_peek(ui, st, body, k);
            }
        }
        Mode::Hud(k) => activities::draw_hud(ui, st, body, k),
        Mode::Planner => pages::planner::draw(ui, st, body),
        Mode::Panel(k) => {
            pages::panels::draw(ui, st, body, *k);
            panel_top(ui, st, body);
        }
        Mode::Rest | Mode::Closed => {}
    }
    crate::tips::draw(ui, body);
}

/// Ein Klick auf Datum und Uhrzeit in der Kopfzeile öffnet den Kalender (im
/// Original tut das die Uhr der Taskleisten-Reihe, die der Mac selbst hat).
fn date_opens_calendar(ui: &mut Ui, st: &mut AppState, body: Rect) {
    let r = Rect::from_center(Point::new(body.center().x, body.y + 18.0), 130.0, 20.0);
    if ui.button(wid("mac.calendar"), r).clicked {
        st.cmd(Command::OpenPanel(Panel::Calendar));
    }
}

/// Die Kopfzeile des Kalenders: Datum und Zurück.
fn panel_top(ui: &mut Ui, st: &mut AppState, body: Rect) {
    let cy = body.y + 18.0;
    let text = format!(
        "{}  {}",
        winfmt::date_long(&st.local, st.settings.date_format),
        winfmt::time_short(&st.local, st.settings.time_format)
    );
    let style = TextStyle::footnote().weight(Weight::Semibold).center();
    ui.c.text(&text, Rect::from_center(Point::new(body.center().x, cy), 260.0, 20.0), &style);
    let back = Rect::from_center(Point::new(body.x + 28.0, cy), 22.0, 22.0);
    if ui.icon_button(wid("mac.back"), back, Icon::ChevronLeft, palette::TEXT_DIM, 14.0).clicked {
        st.cmd(Command::ClosePanel);
    }
}

/// Die schwarze Form: oben bündig, mit hohlen Schultern, unten rund.
fn island_shape(ui: &mut Ui, b: Rect, radius: f32) {
    use notchi_core::svgpath::Seg;
    if b.h < 0.5 {
        return;
    }
    let s = shoulder_for(radius).min(b.h / 2.0);
    let r = radius.min(b.h - s).min(b.w / 2.0).max(0.0);
    let (x0, x1, y1) = (b.x, b.right(), b.bottom());
    let segs = [
        Seg::MoveTo(x0 - s, b.y),
        Seg::QuadTo(x0, b.y, x0, b.y + s),
        Seg::LineTo(x0, y1 - r),
        Seg::ArcTo(r, r, 0.0, false, false, x0 + r, y1),
        Seg::LineTo(x1 - r, y1),
        Seg::ArcTo(r, r, 0.0, false, false, x1, y1 - r),
        Seg::LineTo(x1, b.y + s),
        Seg::QuadTo(x1, b.y, x1 + s, b.y),
        Seg::Close,
    ];
    ui.c.path(&segs, Some(if ui.c.look().light { Color::white(1.0) } else { palette::ISLAND }), None);
}
