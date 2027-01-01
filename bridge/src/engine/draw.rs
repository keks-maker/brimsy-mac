//! Zeit, Geometrie und Zeichnen.

use super::alerts::PEEK_LEAVE_S;
use super::mac;
use super::slide::{Shown, Transition};
use super::{Engine, Frame, CLOSED_H, CLOSED_W};
use crate::commands::Command;
use crate::gfx::{op, DrawCmd, TextStyle, Weight};
use crate::icons::Icon;
use crate::gfx::Canvas;
use crate::island::{shoulder_for, MAX_SHOULDER};
use crate::pages::{self, PageKind};
use crate::services::rusty_dock::Panel;
use crate::state::{AppState, Did, HudKind, Mode, PeekKind};
use crate::ui::{wid, Hit, Input, PillStyle, Ui};
use crate::{activities, clock, winfmt};
use super::crowd::{Crowd, CELL, EDGE, FACE_DX, MORE_W};
use notchi_core::geom::{palette, Color, Point, Rect};
use notchi_core::agent::Who;
use notchi_core::hover::HoverEvent;
use notchi_core::settings::MascotLook;
use notchi_core::i18n::{self, Lang};
use notchi_core::microphone::{self, Dot};
use notchi_core::mascot::{rest_wait, Mascot, Pose, Wear, BREATH_FPS, SLEEP_AFTER_S};
use notchi_core::settings::{MascotKind, MascotTint};
use notchi_core::stopclock::{earliest, Choice, Seen};
use notchi_core::visit::{Moment, Visit, Visits, SIP_FPS, STAY_FPS};
use notchi_core::work_line::{Want, LINE_H, LINE_W};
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
    /// Wohin der Zeiger vom Gesicht aus liegt, von -1 bis 1 (`pointer_look`
    /// der Vorlage).
    fn pointer_look(&self) -> (f32, f32) {
        self.pointer_now.map_or((0.0, 0.0), |p| {
            (((p.x - self.surface_w / 2.0) / 160.0).clamp(-1.0, 1.0), ((p.y - 15.0) / 120.0).clamp(-1.0, 1.0))
        })
    }

    /// Ein Bild: Zeit und Ruhezeit kommen von der Oberfläche.
    pub fn frame(&mut self, now: f64, wall: f64, idle_s: f64) -> Frame {
        clock::set(now, wall);
        self.idle_s = idle_s;
        self.st.now = now;
        self.st.wall = clock::wall();
        self.st.local = clock::local_now();
        if self.shelf_on_screen() {
            self.late_download = None;
        }

        let (signals, events, ended) = {
            let mut inbox = self.inbox.lock().unwrap_or_else(PoisonError::into_inner);
            (std::mem::take(&mut inbox.signals), std::mem::take(&mut inbox.events), std::mem::take(&mut inbox.ended))
        };
        for (s, from) in &signals {
            self.on_agent(s, from);
        }
        for pid in ended {
            self.program_ended(pid);
        }
        self.sweep(now);
        for e in events {
            self.on_app_event(e);
        }
        self.tick(now);
        let dipping = self.step_dip();

        // Geometrie
        let target = self.target_geom();
        let change = self.transition.change(&self.mode(), &self.st.settings.pages, now, self.island.content_alpha());
        if target != self.island.target() {
            if self.expanded && target.h < self.island.target().h {
                self.shrank_at = clock::mono();
            }
            // Wächst eine Form unter den ruhenden Zeiger, ist das kein Eintritt.
            self.still_at = self.pointer_seen;
        }
        if change.is_some() || target != self.island.target() {
            self.island.set_target(target, now, change.as_ref().is_some_and(|c| c.fade_in));
        }
        if let Some(alpha) = change.and_then(|c| c.resume) {
            self.island.resume_content(alpha);
        }
        let dt = (now - self.last_step).clamp(0.0, 0.05) as f32;
        self.island.step(if dt == 0.0 { 1.0 / 60.0 } else { dt }, now);
        self.last_step = now;

        let again = self.follow_frame();
        let mut asked = Asked { anim: again || dipping || !self.island.settled(), ..Asked::default() };
        let mut frame = Frame::default();
        let mode = self.mode();
        let closed = matches!(mode, Mode::Rest | Mode::Closed);

        // Eine Form vom oberen Rand: zugeklappt, offen und dazwischen.
        self.canvas[0].clear();
        self.hits.clear();
        let skin = self.skin();
        self.canvas[0].look = Some(skin.look);
        self.canvas[0].accent = skin.accent;
        frame.glass = skin.glass;
        frame.light = u32::from(skin.look.light);
        frame.away = u32::from(self.aside.away());
        frame.aside_watch = u32::from(self.aside.watching());
        let g = self.island.current();
        let t = self.island.target();
        let (surface_w, surface_h) = if closed && self.island.settled() {
            // Nicht breiter als nötig: daneben liegt die Menüleiste.
            (g.w + 2.0 * shoulder_for(g.r), g.h)
        } else {
            (g.w.max(t.w) * 1.06 + 2.0 * MAX_SHOULDER, g.h.max(t.h) * 1.08 + 2.0)
        };
        self.surface_w = surface_w;
        // Wie in der Vorlage nur, solange eine Figur zu Besuch ist, und nur in
        // den Bildern, die es ohnehin gibt.
        // Wie in der Vorlage: die Figur folgt dem, was in der Luft ist.
        if self.st.carry {
            self.st.mascot_look = self.pointer_look();
        } else if self.st.visits.showing().is_some() {
            self.st.visits.look = self.pointer_look();
        }
        frame.w = surface_w;
        frame.h = surface_h;
        let body = Rect::new((surface_w - g.w) / 2.0, 0.0, g.w, g.h);
        frame.body_w = g.w;
        frame.body_h = g.h;
        (frame.radius, frame.shoulder, frame.shoulder_h) = shape_of(g.w, g.h, g.r);
        // Der Inhalt liegt in seiner Zielgröße; die Form wächst darüber.
        let mut lay = Rect::new((surface_w - t.w) / 2.0, 0.0, t.w, t.h);
        // Beim Umzug geht der Inhalt ganz mit der Unterkante hinaus und herein.
        if self.follow.sliding && closed {
            let full = self.resting_geom();
            lay = Rect::new((surface_w - full.w) / 2.0, g.h - full.h, full.w, full.h);
        }
        let alpha = self.island.content_alpha();
        let compact = self.compact();
        // Noch nicht eingeschaltet und nichts da: die Seite erklärt sich.
        let offer_clips = mode == Mode::Open(PageKind::Clipboard)
            && self.st.demo.is_none()
            // Der Abschied der Tour steht unter der Seite, nicht darunter weg.
            && !self.st.ui.tour.coaching()
            && !self.clip_on
            && self.st.clips.items.is_empty()
            // Fotos vom Ausschnitt kommen auch ohne Mitlesen: das Angebot
            // bleibt, die Bilder sind einen Klick weiter.
            && (!self.st.ui.clipboard.images || self.st.clips.images.is_empty());
        let mut enable = false;
        self.seat_sync();
        let figures = self.figures();
        let crowd = std::mem::take(&mut self.crowd);
        self.check_terminal();
        let header = self.terminal_header();
        let agents_page = header.is_none() && self.st.demo.is_none() && mode == Mode::Open(PageKind::Agents);
        let cards = if agents_page { self.cards() } else { Vec::new() };
        let detail = self.seats.detail.filter(|id| cards.iter().any(|c| c.session == *id));
        let mut detail_of = detail.and_then(|s| cards.iter().find(|c| c.session == s)).and_then(|c| {
            let who = self.seats.of(c.session)?.who;
            let name = self.session_name(c.session, who);
            self.seats.open_detail(c.session, c.look.clone(), name, &self.st.usage)
        });
        if !agents_page {
            self.seats.detail = None;
        }
        let mut page_no = self.seats.page;
        let (mut picked, mut back) = (None, false);
        let (mut go, mut workers) = (None, Vec::new());
        // Für den Kontext der Sitzungen, solange die Karten zu sehen sind.
        let ask = (!cards.is_empty() && detail.is_none() || header.is_some()) && self.seats.asked.is_none_or(|t| clock::mono() - t >= 3.0);
        if ask {
            self.seats.asked = Some(clock::mono());
            self.st.cmd(Command::WantUsage);
        }
        let cutout = self.cutout;
        // Versteckt und zur Ruhe gekommen: nichts zu zeichnen, keine Bilder.
        let gone = mode == Mode::Closed && self.st.settings.hidden() && self.island.settled();
        let hidden = self.aside.away() || gone;
        // Zur Ruhe gekommen und zugeklappt: der Equalizer bewegt sich ohne uns.
        let layer = self.eq_layer && closed && !hidden && self.island.settled() && alpha >= 0.999
            && self.st.media.as_ref().is_some_and(|m| m.is_playing());
        let (mut eq, mut others_live) = (None, false);
        let mut header_click = None;
        let sliding = self.transition.moving(now);
        asked.anim |= sliding;
        let transition = std::mem::take(&mut self.transition);
        let mut shown = None;
        let width = t.w;
        let mut swaps = if mode == Mode::Peek(PeekKind::Snip) { self.snip_labels() } else { Vec::new() };
        swaps.extend(self.tour_words());
        swaps.extend(super::wording::swaps());
        // Die Windows-Taste der Vorlage ist auf dem Mac ⌘.
        self.canvas[0].command_key = self.st.ui.tour.asked() == Some(notchi_core::tour::Task::Snap);
        let coach_h = self.coach_h(&mode);
        if header.is_some() {
            let room = super::terminal::room(lay, cutout.1);
            let grown = super::terminal::room(body, cutout.1);
            frame.term = 1;
            (frame.term_x, frame.term_y) = (grown.x, grown.y);
            (frame.term_w, frame.term_h) = (grown.w.max(0.0).min(room.w), grown.h.max(0.0).min(room.h));
            (frame.term_full_w, frame.term_full_h) = (room.w, room.h);
        }
        self.draw_surface(now, &mut asked, |ui, st| {
            ui.c.swaps.clone_from(&swaps);
            if body.h >= 0.5 {
                island_shape(ui, body, g.r);
            }
            ui.c.clip(body);
            if !hidden {
                transition.draw_outgoing(ui.c, g.w, surface_w, now);
            }
            let before = ui.c.set_alpha_mul(alpha);
            let mark = ui.c.cmds.len();
            // Ab hier die Kopfzeile; `None`: es gibt keine für sich.
            let mut header_at = None;
            if hidden {
            } else if closed && cutout.0 > 0.0 {
                others_live = draw_wings(ui, st, &crowd, lay, &mode, cutout.0, &figures, &mut workers);
            } else if closed {
                draw_closed(ui, st, &crowd, lay, &mode, compact, &figures, &mut workers);
            } else if offer_clips {
                // Ohne Bilder gibt es auch den Reiter nicht mehr.
                st.ui.clipboard.images = false;
                let (on, pictures) = draw_clip_offer(ui, lay, !st.clips.images.is_empty());
                enable = on;
                st.ui.clipboard.images |= pictures;
                header_at = Some(ui.c.cmds.len());
                pages::header::draw(ui, st, lay, false);
            } else {
                let body = Rect::new(lay.x, lay.y + cutout.1, lay.w, lay.h - cutout.1 - coach_h);
                if let Some(h) = &header {
                    ui.request_live_fps(1.0);
                    header_click = super::terminal::draw_header(ui, st, body, h);
                } else if let Some(d) = detail_of.as_mut() {
                    // Eine Sitzung: die Einzelansicht der Vorlage mit ihren Werten.
                    super::seats::with_session(st, d, |st| { header_at = draw_mode(ui, st, &mode, body) });
                    let at = Rect::new(body.x + 16.0, body.y + 7.0, 24.0, 22.0);
                    back = ui.pill(wid("mac.seats_all"), at, "‹", None, PillStyle::Neutral).clicked;
                } else if !cards.is_empty() {
                    ui.request_live_fps(1.0);
                    let area = Rect::new(body.x + 34.0, body.y + 34.0, body.w - 68.0, 84.0);
                    (picked, go) = super::seats::draw_cards(ui, area, &cards, &mut page_no);
                    header_at = Some(ui.c.cmds.len());
                    pages::header::draw(ui, st, body, false);
                    date_opens_calendar(ui, st, body);
                } else {
                    header_at = draw_mode(ui, st, &mode, body);
                }
                if coach_h > 0.0 {
                    let strip = Rect::new(body.x, body.bottom(), body.w, coach_h);
                    crate::pages::coach::tell(st, now);
                    crate::pages::stage::draw(ui, st, body, true);
                    crate::pages::coach::draw(ui, st, strip);
                }
                // Neben der echten Notch liegt der Punkt im Flügel: dort
                // macht ein zweiter Klick unter dem HUD den ersten rückgängig.
                if cutout.0 > 0.0 && matches!(mode, Mode::Hud(HudKind::Did(Did::Mic(_)))) && st.closed_mic_dot().is_some() {
                    let right = Rect::new(lay.center().x + cutout.0 / 2.0, lay.y, mac::WING, CLOSED_H.max(cutout.1));
                    if ui.button(activities::mic_id(), wing_mic_zone(right)).clicked {
                        st.cmd(Command::PressMic);
                    }
                }
            }
            if !hidden {
                let picture = ui.c.take_picture(mark);
                let header_at = header_at.map_or(picture.len(), |at| at - mark);
                if layer {
                    eq = lift_equalizer(&mut ui.c.cmds, mark);
                }
                if !transition.draw_slide(ui.c, &mode, (mark, mark + header_at), lay.w, surface_w, now) {
                    Transition::settle(ui.c, mark, alpha, surface_w);
                }
                shown = Some(Shown { mode: mode.clone(), picture, header_at, width, surface_w });
            }
            ui.c.reset_alpha(before);
            ui.c.unclip();
        });
        if let Some((x, y)) = eq {
            (frame.eq, frame.eq_x, frame.eq_y) = (1, x, y);
            // Wollte nur er neue Bilder, braucht es keine.
            if !others_live {
                asked.live = None;
            }
        }
        self.input.end_frame();
        self.transition = transition;
        match shown {
            Some(s) => self.transition.keep(s),
            None => self.transition.reset(),
        }
        if let Some(d) = detail_of {
            self.seats.close_detail(d);
        }
        self.crowd = crowd;
        self.seats.page = page_no;
        // Die Figur, die allein arbeitet, gehört zur vorangehenden Sitzung.
        let alone = self.leading.filter(|_| self.crowd_alone());
        self.workers = workers
            .into_iter()
            .filter_map(|(x, half, s): (f32, f32, Option<u64>)| Some((x, half, s.or(alone)?)))
            .collect();
        if let Some(s) = go {
            self.go_to_session(s);
        }
        if let Some(s) = picked {
            if !self.open_terminal(s) {
                self.seats.detail = Some(s);
            }
        }
        if let Some(click) = header_click {
            self.on_header(click);
        }
        if back {
            self.seats.detail = None;
        }
        if enable {
            self.request(serde_json::json!({ "do": "clip_on" }));
        }
        let had = !self.st.cmds.is_empty();
        self.run_commands();
        asked.anim |= had;
        asked.anim |= self.look_at_tour() || self.tour_photo_moving();
        self.let_go(now);

        match asked.focus {
            Some(on) => self.text_focus = on,
            // Ein Feld, das nicht mehr gezeichnet wird, verliert die Tastatur.
            // Die Suche der Zwischenablage hat die Tasten, ohne ein Feld zu zeichnen.
            None if self.text_focus
                && !(mode == Mode::Open(PageKind::Clipboard) && self.input.focused == Some(pages::clipboard::keys()))
                && !self.hits.iter().any(|h| Some(h.id) == self.input.focused) => {
                self.text_focus = false;
                self.input.focused = None;
                self.input.edit = None;
            }
            None => {}
        }

        frame.fps = if self.fullscreen {
            0.0
        } else if asked.anim {
            60.0
        } else {
            asked.live.unwrap_or(0.0) as f32
        };
        frame.next_wake = self.next_wake(now, wall);
        frame.resting = u32::from(self.st.mascot.is_some());
        frame.open = u32::from(self.expanded);
        frame.dim = u32::from(self.tour_dims());
        frame.open_settings = std::mem::take(&mut self.open_settings);
        frame.rev = self.rev.get();
        // Die Tastatur nur, solange ein Feld angeklickt ist.
        frame.wants_keys = u32::from(self.expanded && self.text_focus);
        frame
    }

    /// Alles, was mit der Zeit geschieht.
    fn tick(&mut self, now: f64) {
        self.drop_snip_copy(false);
        match self.hover.tick(now) {
            Some(HoverEvent::Open) => {
                if !self.expanded && self.peek.is_none() {
                    // Nur, wenn er noch auf der zugeklappten Form liegt.
                    let there = self.surface_w <= 0.0 || self.pointer_at.is_none_or(|p| self.in_shape(p, self.target_geom()));
                    if there {
                        self.come_back();
                    } else {
                        self.hovering = false;
                        self.hover.force_close();
                    }
                }
            }
            // Mit der Tastatur im Terminal bleibt sie offen, ohne nachzusehen.
            Some(HoverEvent::Close) if self.terminal_focused() => self.hover.open_now(),
            // Es geschieht am Ende der Aufnahme, siehe unten. Bis dahin ist sie
            // offen, und so zählt auch das nächste Verlassen.
            Some(HoverEvent::Close) if self.snip_delays_close() => self.hover.open_now(),
            Some(HoverEvent::Close) if self.tour_keeps_open() => self.hover.open_now(),
            Some(HoverEvent::Close) if self.expanded => {
                if self.free_to_collapse() {
                    self.slip_off();
                } else {
                    // Kein neues Warten: es liefe endlos ab. Erst wenn der
                    // Haltegrund wegfällt, zählt das Verlassen (`let_go`).
                    self.hover.open_now();
                    self.close_held = true;
                }
            }
            _ => {}
        }
        if self.auto_close_at.is_some_and(|t| now >= t) {
            self.auto_close_at = None;
            if !self.hovering && self.free_to_collapse() {
                match self.held_by_snip() {
                    true => self.auto_close_at = self.snip_until,
                    false => self.collapse(),
                }
            }
        }
        // Die Aufnahme ist vorbei: was wegen ihr offen blieb, geht den
        // gewohnten Weg.
        // Gilt der Zeiger noch als darauf, holt `pointer_check` sein Verlassen nach.
        if self.snip_until.is_some_and(|t| now >= t) && !self.hovering && !self.snip_delays_close() {
            self.hover.open_now();
            self.hover.pointer_outside(now);
        }
        // Zur Seite gewichen sieht man die Meldung nicht: sie wartet.
        if self.peek.is_some() && !self.aside.away() && now >= self.peek_until {
            // Die Antwort auf eine Aufgabe geht auch unter dem ruhenden Zeiger.
            if self.hovering && !matches!(self.peek, Some(PeekKind::TaskTold { .. })) {
                self.peek_held = true;
                self.peek_until = now + PEEK_LEAVE_S;
            } else {
                self.end_peek();
            }
        }
        self.alarm_after_reminder();
        if self.hud.is_some() && now >= self.hud_until {
            self.hud = None;
            self.show_next_alert();
            self.waiting_visit();
            self.play_along();
        }
        if self.recheck_at.is_some_and(|t| now >= t) {
            self.refresh_shelf();
            self.recheck_at = super::next_recheck(now - self.drag_out_at).map(|s| now + s);
        }
        if self.devices_recheck.is_some_and(|t| now >= t) {
            self.devices_recheck = None;
            if self.st.settings.devices.enabled {
                self.request(serde_json::json!({ "do": "devices" }));
            }
        }
        if self.net.due().is_some_and(|t| now >= t) {
            let news = self.net.tick(now);
            self.net_news(news);
        }
        self.arm_visit();
        self.end_figure_wait();
        if self.st.agents.next_change(now).is_none() {
            // Ein verlorener oder beendeter Helfer verschwindet hier.
            if !self.crowd.is_empty() || self.st.visits.showing().is_some_and(|v| v.stays()) {
                self.play_along();
            }
        } else {
            self.play_along();
        }
        self.end_song_hold(now);
        let rang = self.timer_tick();
        self.pomodoro_tick(rang);
        self.check_minute();
        self.offer_tour();
        self.refresh_upcoming();
        self.check_updates(now);
        self.look_at_downloads(now);
        self.rest(now);
    }

    /// Wann wieder nachsehen.
    fn next_wake(&self, now: f64, wall: f64) -> f64 {
        let mut wakes: Vec<f64> = Vec::new();
        wakes.extend(self.hover.next_deadline());
        wakes.extend(self.peek.as_ref().map(|_| self.peek_until));
        wakes.extend(self.hud.as_ref().map(|_| self.hud_until));
        wakes.extend(self.auto_close_at);
        wakes.extend(self.snip_until.map(|t| if t > now { t } else { now + super::SNIP_S }));
        wakes.extend(self.net.due());
        wakes.extend(self.st.ui.tour.due());
        wakes.extend(self.tour.snip_until);
        wakes.extend(self.devices_recheck);
        wakes.extend(self.recheck_at);
        wakes.push(self.st.closed_play_until);
        wakes.extend(self.downloads.as_ref().and_then(|w| w.next_look()));
        wakes.extend(self.st.agents.next_change(now));
        wakes.extend(self.crowd.next_change());
        wakes.extend(self.st.visits.showing().filter(|v| !v.stays()).map(|v| v.until()));
        wakes.extend(self.update_wakes());
        wakes.extend(self.appointment_wake(now, wall));
        let (seen, wall_now) = (self.clocks_seen(), clock::wall());
        let focus_seen = seen == Seen::Page && self.st.clocks.chosen == Choice::Focus;
        let phase = self.st.pomodoro.next_wake(wall_now, focus_seen);
        wakes.extend(earliest(phase, self.st.clocks.next_wake(wall_now, seen)).map(|w| now + w.max(0.02)));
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

    /// Ein Akkusymbol mit 72 % auf schwarzem Grund. Fläche 2.
    pub fn preview_battery(&mut self, style: notchi_core::settings::BatteryStyle) {
        let power = crate::state::PowerState { has_battery: true, percent: Some(72), ..Default::default() };
        let mut canvas = std::mem::take(&mut self.canvas[1]);
        canvas.clear();
        let (mut input, mut hits) = (Input::default(), Vec::new());
        let mut ui = Ui::new(&mut canvas, &mut input, &mut hits, 0.0);
        ui.c.fill_rrect(Rect::new(0.0, 0.0, 56.0, 30.0), 8.0, palette::ISLAND);
        crate::battery::draw(&mut ui, &power, style.drawn(None), Point::new(28.0, 15.0));
        self.canvas[1] = canvas;
    }

    /// Eine Figur für sich (Einstellungen und Bilder): 0 in Ruhe, 1
    /// arbeitend, 2 schlafend; `t` Sekunden in der Szene. Fläche 2.
    pub fn preview(&mut self, kind: MascotKind, tint: MascotTint, state: u32, t: f64) {
        // 3: froh mit Partyhut, der Kopf von „Was ist neu“.
        if state == 3 {
            let pose = Pose { wear: Some((Wear::PartyHat, 1.0)), ..Pose::happy() };
            let face = Rect::new(0.0, 0.0, 84.0, 52.0);
            return self.preview_in(kind, tint, t, None, face.offset(0.0, 6.0), pose);
        }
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
        let body = Rect::new(10.0, 0.0, CLOSED_W, CLOSED_H);
        self.preview_in(kind, tint, t, Some(body), body, pose);
    }

    /// Die Figur in `body` auf Fläche 2, mit `island` davor die Form der Notch.
    fn preview_in(&mut self, kind: MascotKind, tint: MascotTint, t: f64, island: Option<Rect>, body: Rect, pose: Pose) {
        let mut canvas = std::mem::take(&mut self.canvas[1]);
        canvas.clear();
        let (mut input, mut hits) = (Input::default(), Vec::new());
        let mut ui = Ui::new(&mut canvas, &mut input, &mut hits, t);
        if let Some(island) = island {
            island_shape(&mut ui, island, 14.0);
        }
        crate::mascot::draw_look(&mut ui, body, pose, kind, tint);
        self.canvas[1] = canvas;
    }
}

/// Spanisch, Niederländisch, Französisch und Chinesisch zu den eigenen Texten des Macs,
/// nach dem englischen Text.
pub(super) const OWN: &[(&str, [&str; 4])] = &[
    ("Brimsy keeps what you copy.", ["Brimsy recuerda lo que usted copia.", "Brimsy onthoudt wat je kopieert.", "Brimsy retient vos copies.", "Brimsy 会保存你复制的内容。"]),
    ("macOS may ask you to allow it.", ["macOS quizá pida permiso.", "macOS vraagt dan misschien toestemming.", "macOS demandera peut-être l’accord.", "macOS 可能会请你允许。"]),
    ("Turn on", ["Activar", "Inschakelen", "Activer", "开启"]),
    ("Images", ["Imágenes", "Afbeeldingen", "Images", "图片"]),
    ("Scaled down", ["Reducida", "Verkleind", "Réduite", "已缩小"]),
    ("The file is gone", ["El archivo ya no está", "Het bestand is weg", "Le fichier a disparu", "文件已不存在"]),
    ("another player", ["otro reproductor", "een andere speler", "un autre lecteur", "其他播放器"]),
    ("Open in Rex", ["Abrir en Rex", "Openen in Rex", "Ouvrir dans Rex", "在 Rex 中打开"]),
    ("Session ended", ["Sesión terminada", "Sessie beëindigd", "Session terminée", "会话已结束"]),
    ("Start at login?", ["¿Abrir al entrar?", "Openen bij inloggen?", "Ouvrir à la connexion\u{a0}?", "登录时启动？"]),
    ("Change it in Settings", ["Se cambia en Ajustes", "Te wijzigen in Instellingen", "Modifiable dans Réglages", "可在设置中更改"]),
    ("No", ["No", "Nee", "Non", "否"]),
    ("Yes", ["Sí", "Ja", "Oui", "是"]),
    ("Done", ["Hecho", "Gereed", "Terminé", "完成"]),
    ("Taking a snip", ["Cómo se recorta", "Zo knip je", "Faire une capture", "如何截图"]),
    ("Watch me do it.", ["Mire cómo.", "Kijk maar.", "Regardez.", "看我操作。"]),
    ("Hold ⌘ and click another.", ["Mantenga ⌘ y pulse otro.", "Houd ⌘ ingedrukt en klik nog een aan.", "Maintenez ⌘ et cliquez-en un autre.", "按住 ⌘ 再点击一个。"]),
];

/// Eigene Texte des Macs: die Tabellen der Vorlage kennen sie nicht.
pub(super) fn own(de: &'static str, en: &'static str) -> &'static str {
    let column = match i18n::lang() {
        Lang::De => return de,
        Lang::En => return en,
        Lang::Es => 0,
        Lang::Nl => 1,
        Lang::Fr => 2,
        Lang::Zh => 3,
    };
    OWN.iter().find(|(key, _)| *key == en).map_or(en, |(_, row)| row[column])
}

/// Neben einer echten Notch: links die Figur oder die Uhr, rechts Akku oder
/// Equalizer; hinter der Aussparung steht nichts.
/// Gibt an, ob schon vor dem Equalizer jemand neue Bilder wollte.
#[allow(clippy::too_many_arguments)]
fn draw_wings(ui: &mut Ui, st: &mut AppState, crowd: &Crowd, body: Rect, mode: &Mode, cutout: f32, figures: &[(Who, MascotLook)], workers: &mut Workers) -> bool {
    // Eine Figur zu Besuch kommt auch dann heraus (`Mode::Rest`).
    if st.settings.minimal && *mode == Mode::Closed {
        return false;
    }
    let left = Rect::new(body.x, body.y, (body.w - cutout) / 2.0, body.h);
    let right = Rect::new(body.right() - left.w, body.y, left.w, body.h);
    let shown = st.visits.showing().is_some() || !crowd.is_empty() || (matches!(mode, Mode::Rest) && st.mascot.is_some());
    if shown {
        let from = workers.len();
        draw_closed(ui, st, crowd, left, mode, true, figures, workers);
        // Von der Mitte des Flügels auf die der Notch.
        workers[from..].iter_mut().for_each(|w| w.0 += left.center().x - body.center().x);
    } else {
        // Läuft Timer oder Stoppuhr, steht ihr Stand statt der Uhrzeit da.
        match st.closed_count() {
            Some((what, count)) => {
                let style = activities::closed_style().color(crate::pages::stopclock::accent(what));
                ui.c.text(&count, left, &style);
            }
            None => ui.c.text(&winfmt::time_short(&st.local, st.settings.time_format), left, &activities::closed_style()),
        }
    }
    let live = ui.live_requested();
    // Minimal: nur die Figur zu Besuch, wie die Vorlage nichts daneben.
    if st.settings.minimal {
        return live;
    }
    let dot = st.closed_mic_dot();
    let playing = st.media.as_ref().filter(|_| st.settings.equalizer).map(|m| m.is_playing());
    let low = crate::battery::is_low(&st.power);
    let battery = st.power.has_battery && st.power.percent.is_some() && st.settings.closed_battery.shows(low);
    // Wie in der Vorlage: der Punkt geht darunter, was dort steht, rückt hoch.
    let up = if dot.is_some() && (playing.is_some() || battery) { 3.0 } else { 0.0 };
    let at = Point::new(right.center().x, right.center().y - up);
    match playing {
        Some(playing) => activities::draw_equalizer(ui, at, playing, st.now),
        None if battery => crate::battery::draw(ui, &st.power, st.battery_style(), at),
        None => {}
    }
    if let Some(dot) = dot {
        draw_wing_mic(ui, st, right, dot, up > 0.0);
    }
    live
}

/// Wo im rechten Flügel der Punkt des Mikrofons gedrückt wird.
pub(super) fn wing_mic_zone(right: Rect) -> Rect {
    Rect::new(right.center().x - 14.0, right.y + 2.0, 28.0, right.h - 4.0)
}

/// Der Punkt des Mikrofons neben einer echten Notch: die der Vorlage zeichnet
/// ihn nur in ihre eigene zugeklappte Leiste (`in_use_dots`).
fn draw_wing_mic(ui: &mut Ui, st: &mut AppState, right: Rect, dot: Dot, low: bool) {
    let c = Point::new(right.center().x, right.center().y + if low { 8.7 } else { 0.0 });
    let zone = wing_mic_zone(right);
    let over = ui.hovered(zone);
    let secs = if ui.input.calm { 0.0 } else { 0.12 };
    let hot = ui.ease(wid("closed.mic.hot"), 0.0, if over { 1.0 } else { 0.0 }, secs);
    match dot {
        Dot::Live => ui.c.fill_circle(c, microphone::DOT_R + hot, palette::ORANGE),
        Dot::Muted => {
            let side = if low { 11.0 } else { 13.0 } + hot;
            ui.c.icon(Icon::MicOff, Rect::from_center(c, side, side), palette::RED);
        }
    }
    if ui.button(activities::mic_id(), zone).clicked {
        st.cmd(Command::PressMic);
    }
}

/// Nimmt die Balken des Equalizers (runde, schmale, weiße) seit `from` aus der
/// Liste; gibt linke Kante und Mitte.
fn lift_equalizer(cmds: &mut Vec<DrawCmd>, from: usize) -> Option<(f32, f32)> {
    let bar = |c: &DrawCmd| c.op == op::FILL_RRECT && c.a[2] < 4.0 && c.a[4] == c.a[2] / 2.0 && c.color == [1.0, 1.0, 1.0, 0.95];
    let mut found = None;
    let mut i = from;
    while i < cmds.len() {
        if bar(&cmds[i]) {
            let c = cmds.remove(i);
            found.get_or_insert((c.a[0], c.a[1] + c.a[3] / 2.0));
        } else {
            i += 1;
        }
    }
    found
}

/// Die Höhen des laufenden Equalizers über eine ganze Schleife, von der Datei
/// der Vorlage gezeichnet: Bilder je Sekunde, Balkenbreite, Abstand von Balken
/// zu Balken, Zahl der Balken, dann je Bild die Höhen.
pub fn equalizer_loop() -> Vec<f32> {
    use notchi_core::equalizer::{FPS, PERIOD_S};
    // Die drei Wellen haben die Perioden 1, 10/19 und 10/7: nach 10 gleich.
    let frames = (10.0 * PERIOD_S * FPS).round() as usize;
    let mut out = vec![FPS as f32, 0.0, 0.0, 0.0];
    let mut canvas = crate::gfx::Canvas::default();
    let (mut input, mut hits) = (Input::default(), Vec::new());
    for i in 0..frames {
        canvas.clear();
        let mut ui = Ui::new(&mut canvas, &mut input, &mut hits, 0.0);
        activities::draw_equalizer(&mut ui, Point::new(0.0, 0.0), true, i as f64 / FPS);
        let bars = &canvas.cmds;
        if i == 0 && bars.len() > 1 {
            out[1..4].copy_from_slice(&[bars[0].a[2], bars[1].a[0] - bars[0].a[0], bars.len() as f32]);
        }
        out.extend(bars.iter().map(|c| c.a[3]));
    }
    out
}

/// Die Zwischenablage ist ab Werk aus: kurz sagen, was sie tut, und ein Knopf.
fn draw_clip_offer(ui: &mut Ui, body: Rect, pictures: bool) -> (bool, bool) {
    let text = TextStyle::new(12.0).color(palette::TEXT_DIM).center();
    let line = |dy: f32| Rect::new(body.x + 20.0, body.y + dy, body.w - 40.0, 18.0);
    ui.c.text(own("Brimsy merkt sich, was Sie kopieren.", "Brimsy keeps what you copy."), line(48.0), &text);
    ui.c.text(own("macOS fragt dabei womöglich nach.", "macOS may ask you to allow it."), line(66.0), &text);
    let button = |dx: f32| Rect::from_center(Point::new(body.center().x + dx, body.y + 105.0), 100.0, 24.0);
    let dx = if pictures { 54.0 } else { 0.0 };
    let on = ui.pill(wid("mac.clip_on"), button(-dx), own("Einschalten", "Turn on"), None, PillStyle::Primary(palette::BLUE)).clicked;
    let show = pictures && ui.pill(wid("mac.clip_pictures"), button(dx), own("Bilder", "Images"), None, PillStyle::Neutral).clicked;
    (on, show)
}

/// Die Figur, die als `who` auftritt.
fn figure(st: &AppState, figures: &[(Who, MascotLook)], who: Option<Who>) -> MascotLook {
    let own = figures.iter().find(|(w, _)| Some(*w) == who);
    own.map_or_else(|| st.settings.mascot_look(who), |(_, look)| look.clone())
}

/// Die Leiste zugeklappt: Figuren, sonst Uhr, Akku und Equalizer.
/// Die gezeichneten arbeitenden Figuren: Mitte (von der der Fläche aus), halbe
/// Breite und Sitzung; `None`: die eine, die allein arbeitet.
pub(super) type Workers = Vec<(f32, f32, Option<u64>)>;

/// So weit reicht eine Figur allein zu jeder Seite.
pub(super) const FIGURE_HALF: f32 = 30.0;

#[allow(clippy::too_many_arguments)]
fn draw_closed(ui: &mut Ui, st: &mut AppState, crowd: &Crowd, body: Rect, mode: &Mode, compact: bool, figures: &[(Who, MascotLook)], workers: &mut Workers) {
    let now = clock::mono();
    let who = st.visits.showing().and_then(|v| v.who).map(|g| g.who);
    crate::mascot::choose(&figure(st, figures, who));
    let calm_pose = |mut p: Pose| {
        if compact {
            p.extra = None;
        }
        p
    };
    ui.c.clip(body);
    if *mode == Mode::Closed && !compact && crate::activities::closed_song_area(st) {
        super::beside::draw_song(ui, st, crowd, body, figures, workers);
        ui.c.unclip();
        return;
    }
    // Die Striche unter den Figuren eigener Werkzeuge, und wie klein die sind.
    let (mut lines, mut scale) = (Vec::new(), 1.0);
    if let Some(v) = st.visits.showing() {
        // Verfolgt sie schon ein anderer, ist die sichtbare nicht seine.
        let leading = st.agents.leading(now, st.followed_first());
        let own = leading.filter(|(session, who, _)| st.guise(*session, Who::of(who)) == v.who);
        lines.extend(own.and_then(|(session, ..)| line_under(st, session, 0.0, &v)));
        let pose = calm_pose(v.pose(now, st.visits.look));
        // Zur Seite, wenn sie etwas mitbringt: die Tasse, oder das Licht, zu
        // dem sie sieht. Ohne Platz für mehr als die Figur bleibt beides weg.
        let aside = match v.moment {
            Moment::Break | Moment::OnCamera | Moment::OnMic if !compact => -8.0,
            _ => 0.0,
        };
        crate::mascot::draw_mascot(ui, body.offset(aside, 0.0), pose);
        if matches!(v.moment, Moment::Work(_)) {
            workers.push((0.0, FIGURE_HALF, None));
        }
        if !compact {
            crate::acting::draw_visit_prop(ui, st, body, &v, &pose);
        }
        if v.stays() && !v.changing(now) && pose.hidden == 0.0 {
            ui.request_live_fps(STAY_FPS);
        } else if v.moment == Moment::Sip {
            ui.request_live_fps(SIP_FPS);
        } else {
            ui.request_live();
        }
    } else if !crowd.is_empty() && !compact {
        (lines, scale) = draw_crowd(ui, st, crowd, body, figures, workers);
    } else if let Some((_, who, v, session)) = crowd.seats(now).next() {
        // Neben einer echten Notch nur Platz für eine, daneben die Zahl.
        let look = figure(st, figures, who);
        let pose = calm_pose(v.map_or_else(resting_pose, |v| v.pose(now, (0.0, 0.0))));
        let others = crowd.seats(now).count() - 1 + crowd.more();
        let face = if others > 0 { body.offset(-MORE_W / 2.0, 0.0) } else { body };
        lines.extend(v.and_then(|v| line_under(st, session, face.center().x - body.center().x, &v)));
        crate::mascot::draw_look(ui, face, pose, look.kind, look.tint);
        if v.is_some_and(|v| matches!(v.moment, Moment::Work(_))) {
            workers.push((face.center().x - body.center().x, FIGURE_HALF, Some(session)));
        }
        draw_more(ui, body, others);
        if v.is_some() {
            ui.request_live_fps(STAY_FPS);
        }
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
        let w = activities::closed_text_w(ui, st);
        if (w - st.closed_text_w).abs() > 0.5 {
            st.closed_text_w = w;
            ui.request_repaint();
        }
        activities::draw_closed(ui, st, body);
    }
    draw_lines(ui, st, body, &lines, scale);
    ui.c.unclip();
}


/// Kleiner werden Figuren und Abstände nicht; darunter sind es weniger.
const CROWD_MIN: f32 = 0.6;

/// Wie viele von `n` Figuren in `w` passen und wie klein sie dafür werden.
/// `rest` sind die, die schon nicht mehr in der Reihe stehen.
pub(super) fn fit(w: f32, n: usize, rest: usize) -> (usize, f32) {
    let scale = |k: usize| {
        let more = if n - k + rest > 0 { MORE_W } else { 0.0 };
        ((w - 2.0 * EDGE - more) / (k as f32 * CELL)).min(1.0)
    };
    let k = (2..=n).rev().find(|k| scale(*k) >= CROWD_MIN).unwrap_or(1);
    (k, scale(k).max(CROWD_MIN))
}

fn draw_more(ui: &mut Ui, body: Rect, more: usize) {
    if more == 0 {
        return;
    }
    let at = Rect::new(body.right() - MORE_W - 6.0, body.y, MORE_W, body.h);
    let style = TextStyle::new(12.0).weight(Weight::Semibold).color(Color::white(0.6)).center();
    ui.c.text(&format!("+{more}"), at, &style);
}

/// Wie `crowd::draw` des Originals; reicht der Platz nicht, rücken Figuren und
/// Abstände gleichmäßig zusammen, erst dann werden es weniger.
pub(super) fn draw_crowd(ui: &mut Ui, st: &AppState, crowd: &Crowd, body: Rect, figures: &[(Who, MascotLook)], workers: &mut Workers) -> (Vec<Want>, f32) {
    let now = clock::mono();
    let seats: Vec<_> = crowd.seats(now).collect();
    let (shown, q) = fit(body.w, seats.len(), crowd.more());
    let others = seats.len() - shown + crowd.more();
    let mut calm = !crowd.sliding(now);
    let mut moving = false;
    let mut lines = Vec::new();
    for (i, (x, who, visit, session)) in seats.iter().take(shown).enumerate() {
        let pose = visit.map_or_else(resting_pose, |v| v.pose(now, (0.0, 0.0)));
        if let Some(v) = visit {
            moving = true;
            calm &= v.stays() && !v.changing(now) && pose.hidden == 0.0;
        }
        let look = figure(st, figures, *who);
        // Alle da: ihre Plätze (auch unterwegs); sonst die ersten, neu gereiht.
        let x = if shown == seats.len() {
            *x
        } else {
            (i as f32 - (shown as f32 - 1.0) / 2.0) * CELL + FACE_DX - MORE_W / 2.0
        };
        let at = body.offset(x * q, 0.0);
        let outer = ui.c.save_transform();
        ui.c.scale_about(at.center(), q);
        crate::mascot::draw_look(ui, at, pose, look.kind, look.tint);
        ui.c.restore_transform(outer);
        lines.extend(visit.and_then(|v| line_under(st, *session, x * q, &v)));
        if visit.is_some_and(|v| matches!(v.moment, Moment::Work(_))) {
            workers.push((x * q, super::crowd::CELL / 2.0 * q, Some(*session)));
        }
    }
    draw_more(ui, body, others);
    // Ruhende allein bewegen sich nicht: dann keine neuen Bilder.
    if !calm {
        ui.request_live();
    } else if moving {
        ui.request_live_fps(STAY_FPS);
    }
    (lines, q)
}

/// Wie weit die Sitzung ist, solange ihre Figur daran arbeitet (`wanted` in
/// `work_line.rs` der Vorlage).
fn line_under(st: &AppState, session: u64, x: f32, v: &Visit) -> Option<Want> {
    let now = clock::mono();
    let works = matches!(v.moment, Moment::Work(_));
    let percent = st.agents.progress(session, now).0.filter(|_| works)?;
    Some(Want { session, x, seen: 1.0 - v.pose(now, (0.0, 0.0)).hidden, percent })
}

/// Die dünne Linie unter der Figur, mit Maßen und Farben der Vorlage.
pub(super) fn draw_lines(ui: &mut Ui, st: &mut AppState, body: Rect, want: &[Want], scale: f32) {
    let (lines, moving) = st.work_lines.step(want, ui.now, ui.input.calm);
    for l in lines {
        let w = LINE_W * scale;
        let r = Rect::new(body.center().x + l.x - w / 2.0, body.bottom() - LINE_UNDER - LINE_H, w, LINE_H);
        ui.c.fill_rrect(r, LINE_H / 2.0, palette::TRACK.mul_alpha(l.alpha));
        if l.share > 0.0 {
            let done = Rect::new(r.x, r.y, (r.w * l.share).max(r.h), r.h);
            ui.c.fill_rrect(done, LINE_H / 2.0, Color::white(0.85 * l.alpha));
        }
    }
    if moving {
        ui.request_anim();
    }
}

/// Zwischen der Linie und dem unteren Rand der Notch.
const LINE_UNDER: f32 = 0.8;

fn resting_pose() -> Pose {
    Pose { asleep: 1.0, ..Pose::awake() }
}

/// Zeichnet `m`; bei einer Seite steht in der Antwort, ab welchem Befehl ihre
/// Kopfzeile folgt.
fn draw_mode(ui: &mut Ui, st: &mut AppState, m: &Mode, body: Rect) -> Option<usize> {
    crate::mascot::choose(&st.settings.mascot_look(None));
    let mut header_at = None;
    match m {
        Mode::Open(page) => {
            // `pages::draw_open` der Vorlage, mit der Marke dazwischen.
            pages::draw(*page, ui, st, body);
            header_at = Some(ui.c.cmds.len());
            pages::header::draw(ui, st, body, false);
            date_opens_calendar(ui, st, body);
        }
        Mode::Lyrics => pages::draw_lyrics_mode(ui, st, body),
        Mode::Carry => pages::shelf::draw_carry(ui, st, body),
        Mode::Tour(step) => crate::pages::tour::draw_open(ui, st, body, *step),
        Mode::Peek(PeekKind::Tour) => crate::pages::tour::draw_hello(ui, st, body),
        Mode::Peek(PeekKind::Water) => activities::draw_water_peek(ui, st, body),
        Mode::Peek(PeekKind::Task(id)) => activities::draw_task_peek(ui, st, body, *id),
        Mode::Peek(k @ PeekKind::TaskTold { .. }) => activities::draw_task_told(ui, st, body, k),
        Mode::Peek(k @ (PeekKind::PhaseOver | PeekKind::TimerOver)) => crate::clock_peek::draw(ui, st, body, k),
        Mode::Peek(PeekKind::Move) => crate::move_peek::draw(ui, st, body),
        Mode::Peek(PeekKind::Snip) => crate::snip_peek::draw(ui, st, body),
        Mode::Peek(PeekKind::AskAutostart) => super::mac::draw_login_question(ui, st, body),
        Mode::Peek(k @ (PeekKind::Appointment(_) | PeekKind::Updated | PeekKind::Update(_))) => activities::draw_click_peek(ui, st, body, k),
        Mode::Peek(k) => {
            activities::measure_told(ui, st, k);
            // Mit mehreren Sitzungen der Name der ihren statt des Ordners.
            let named = match k {
                PeekKind::Agent(n) => {
                    let names = st.settings.agent_sessions.names;
                    let name = st.seats.name(n.session, n.from, &n.who, names, crate::clock::mono());
                    name.map(|folder| PeekKind::Agent(notchi_core::agent::Notice { folder, ..n.clone() }))
                }
                _ => None,
            };
            let k = named.as_ref().unwrap_or(k);
            let told = matches!(k, PeekKind::Agent(n) if crate::agent_peek::draw(ui, st, body, n));
            // Mit Figur, wo sie mitspielt (`acting`), sonst die schlichte.
            if !told && !crate::acting::draw_peek(ui, st, body, k) {
                activities::draw_system_peek(ui, st, body, k);
            }
        }
        Mode::Hud(k) => {
            // Ein langer Text macht das HUD breiter; das nächste Bild folgt.
            let w = crate::acting::keys_width(ui, st, k);
            if (w - st.hud_text_w).abs() > 0.5 {
                st.hud_text_w = w;
                ui.request_repaint();
            }
            activities::draw_hud(ui, st, body, k)
        }
        Mode::Planner => pages::planner::draw(ui, st, body),
        Mode::Panel(k) => {
            pages::panels::draw(ui, st, body, *k);
            panel_top(ui, st, body);
        }
        Mode::Rest | Mode::Closed => {}
    }
    // Der Tipp ist in jedem Stil dunkel: seine Schrift darf nicht die Tinte
    // des hellen Stils nehmen, sonst ist er schwarz und leer.
    let look = ui.c.swap_look(notchi_core::look::CLASSIC);
    crate::tips::draw(ui, body);
    ui.c.swap_look(look);
    header_at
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

/// Wie weit die Randlinie an den Schultern eingeblendet ist, als Teil ihrer
/// Höhe (`SHOULDER_FADE` des Originals).
const SHOULDER_FADE: f32 = 0.4;

/// Maße der Form für einen Körper der Höhe `h` und Breite `w`: unterer Radius,
/// Breite und Höhe der Schultern, begrenzt wie im Original (`notch_segments`).
pub(crate) fn shape_of(w: f32, h: f32, radius: f32) -> (f32, f32, f32) {
    let s = shoulder_for(radius);
    (radius.min(h).min(w / 2.0).max(0.0), s, s.min(h))
}

/// Die Form wie `notch_segments` des Originals: oben bündig, Schultern als
/// Bögen, unten rund. Die einzige Quelle für Zeichnung und Glas.
pub(crate) fn outline(b: Rect, radius: f32) -> Vec<notchi_core::svgpath::Seg> {
    use notchi_core::svgpath::Seg;
    let (r, s, sh) = shape_of(b.w, b.h, radius);
    let (x0, x1, y1) = (b.x, b.right(), b.bottom());
    let side = (y1 - r).max(b.y);
    vec![
        Seg::MoveTo(x0 - s, b.y),
        Seg::ArcTo(s, s, 0.0, false, true, x0, b.y + sh),
        Seg::LineTo(x0, side),
        Seg::ArcTo(r, r, 0.0, false, false, x0 + r, y1),
        Seg::LineTo(x1 - r, y1),
        Seg::ArcTo(r, r, 0.0, false, false, x1, side),
        Seg::LineTo(x1, b.y + sh),
        Seg::ArcTo(s, s, 0.0, false, true, x1 + s, b.y),
        Seg::Close,
    ]
}

/// Die Form eines Körpers `w`×`h` in fertigen Pfadstücken (linke Schulter bei
/// x = 0), für das Glas der Oberfläche.
pub(crate) fn outline_segs(w: f32, h: f32, radius: f32) -> Vec<crate::gfx::PathSeg> {
    let mut canvas = Canvas::default();
    canvas.path(&outline(Rect::new(shoulder_for(radius), 0.0, w, h), radius), None, None);
    canvas.segs
}

/// Die schwarze Form: oben bündig, mit hohlen Schultern, unten rund.
fn island_shape(ui: &mut Ui, b: Rect, radius: f32) {
    if b.h < 0.5 {
        return;
    }
    let mut segs = outline(b, radius);
    ui.c.path(&segs, Some(palette::ISLAND), None);
    // Jeder Look malt Schwarz als seinen Grund; die feine Linie am Rand kommt
    // wie in der Vorlage immer aus seinen Werten ("Ohne Rand": unsichtbar).
    // Die obere Kante ist der Bildschirmrand und bleibt ohne Linie, an den
    // Schultern blendet sie von oben her ein.
    segs.pop();
    let fade = shape_of(b.w, b.h, radius).2 * SHOULDER_FADE;
    let border = ui.c.look().border;
    ui.c.path_fading(&segs, border, 1.0, b.y, b.y + fade);
}
