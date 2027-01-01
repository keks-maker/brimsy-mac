//! Die KI-Helfer neben dem Song in der zugeklappten Notch (`closed_agents_w`,
//! `closed_helper_x` und `holds` der Vorlage). Eine Figur allein zeichnet die
//! Vorlage selbst; unsere Reihe mit vier Plätzen kennt sie nicht, dafür bekommt
//! sie die Notch ohne den Platz der Reihe.

use super::crowd::Crowd;
use super::draw::{draw_crowd, draw_lines, FIGURE_HALF, Workers};
use super::Engine;
use crate::activities;
use crate::gfx::op;
use crate::state::AppState;
use crate::ui::Ui;
use notchi_core::geom::{Point, Rect};
use notchi_core::settings::MascotLook;
use notchi_core::visit::Moment;
use notchi_core::agent::Who;

/// Der Platz einer Figur allein in der Reihe, und was links von ihr frei bleibt
/// (`CLOSED_ONE_HELPER_W`, `CLOSED_CROWD_GAP` der Vorlage).
const ONE_W: f32 = 100.0;
const GAP: f32 = 10.0;
/// Davor beginnt nichts als Titel und Uhrzeit (`CLOSED_SIDE` der Vorlage).
const TEXT_FROM: f32 = activities::CLOSED_SIDE - 1.0;

/// So viel bleibt links für Cover oder Akku, wenn es eng ist.
const COVER_W: f32 = 34.0;

/// So breit ist die eigene Reihe neben dem Song; 0: keine.
fn row_w(crowd: &Crowd) -> f32 {
    if crowd.is_empty() {
        0.0
    } else if crowd.alone() {
        ONE_W
    } else {
        crowd.width()
    }
}

impl Engine {
    /// Was die Helfer rechts neben dem Song brauchen; 0: kein Song, keine
    /// Helfer, oder kein Platz dafür (neben einer echten Notch stehen sie im
    /// Flügel). Mit der eigenen Figur daheim hat sie die Notch für sich.
    pub(super) fn beside_w(&self) -> f32 {
        if self.cutout.0 > 0.0 || self.compact() || self.st.mascot.is_some() || !activities::closed_song_area(&self.st) {
            return 0.0;
        }
        match row_w(&self.crowd) {
            row if row > 0.0 => row + GAP,
            _ => activities::closed_agents_w(&self.st),
        }
    }

    /// Ob `p` zugeklappt auf den Helfern neben dem Song liegt: dort klappt die
    /// Notch nicht auf, sonst deckte sie zu, was man drücken will.
    pub(super) fn on_beside(&self, p: Point) -> bool {
        let w = self.beside_w();
        if w == 0.0 || self.expanded || self.peek.is_some() || self.hud.is_some() || self.away() {
            return false;
        }
        let g = self.island.current();
        let right = (self.surface_w + g.w) / 2.0;
        let w = w.min((g.w - COVER_W).max(0.0));
        p.y < g.h && p.x >= right - w && p.x <= right
    }

    /// Ob ein Klick bei `p` streicheln darf: neben einem Song nur bei den
    /// Helfern, sonst öffnet er die Notch.
    pub(super) fn in_pet_zone(&self, p: Point) -> bool {
        self.beside_w() == 0.0 || self.on_beside(p)
    }

    /// `x` von der Mitte der Fläche aus, gemessen von der Mitte der Reihe, und
    /// ihre Breite; ohne Song die ganze Notch.
    pub(super) fn in_row(&self, x: f32) -> (f32, f32) {
        match self.beside_w() {
            w if w > 0.0 => {
                let w = w.min((self.closed_w() - COVER_W).max(GAP));
                (x - (self.closed_w() - w) / 2.0, w - GAP)
            }
            _ => (x, self.closed_w()),
        }
    }
}

/// Die zugeklappte Leiste mit Song: Cover, Titel und Equalizer der Vorlage,
/// rechts daneben die Helfer.
pub(super) fn draw_song(ui: &mut Ui, st: &mut AppState, crowd: &Crowd, body: Rect, figures: &[(Who, MascotLook)], workers: &mut Workers) {
    // Ein langer Text (Datum) macht die Leiste breiter.
    let text_w = activities::closed_text_w(ui, st);
    if (text_w - st.closed_text_w).abs() > 0.5 {
        st.closed_text_w = text_w;
        ui.request_repaint();
    }
    let row = row_w(crowd);
    if row == 0.0 {
        let works = st.visits.showing().is_some_and(|v| matches!(v.moment, Moment::Work(_)));
        let w = activities::closed_agents_w(st);
        activities::draw_closed(ui, st, body);
        if works && w > 0.0 {
            workers.push(((body.w - w) / 2.0, FIGURE_HALF, None));
        }
        return;
    }
    // Wo der Platz nicht reicht, rückt die Reihe neben dem Cover zusammen.
    let row = row.min((body.w - GAP - COVER_W).max(0.0));
    // Neben der Reihe weicht der Titel, wie in der Vorlage.
    let left = Rect::new(body.x, body.y, (body.w - row - GAP).max(0.0), body.h);
    let mark = ui.c.cmds.len();
    activities::draw_closed(ui, st, left);
    let mut i = mark;
    while i < ui.c.cmds.len() {
        if ui.c.cmds[i].op == op::TEXT && ui.c.cmds[i].a[0] >= body.x + TEXT_FROM {
            ui.c.cmds.remove(i);
        } else {
            i += 1;
        }
    }
    let slot = Rect::new(body.right() - GAP / 2.0 - row, body.y, row, body.h);
    let from = workers.len();
    let (mut lines, scale) = draw_crowd(ui, st, crowd, slot, figures, workers);
    let shift = slot.center().x - body.center().x;
    lines.iter_mut().for_each(|l| l.x += shift);
    workers[from..].iter_mut().for_each(|w| w.0 += shift);
    draw_lines(ui, st, body, &lines, scale);
}

#[cfg(test)]
mod tests {
    use super::super::jump::open_doors;
    use super::super::tests::{always, requests, run, Sandbox};
    use super::super::Engine;
    use crate::state::Mode;
    use notchi_core::geom::Point;
    use serde_json::json;

    /// Die Schrift, die wirklich gezeichnet wird.
    fn shown(e: &Engine) -> String {
        let c = &e.canvas[0];
        let cmds = c.cmds.iter().filter(|x| x.op == crate::gfx::op::TEXT);
        cmds.map(|x| String::from_utf8_lossy(&c.text[x.off as usize..(x.off + x.len) as usize]).into_owned()).collect()
    }

    fn song(e: &mut Engine) {
        e.command(&json!({ "cmd": "media", "session": {
            "app_id": "a", "app_name": "A", "title": "Canción", "artist": "Artista",
            "duration": 200.0, "position": 10.0, "playing": true } }));
    }

    fn works(e: &mut Engine, session: &str) {
        let json = format!(r#"{{"session_id":"{session}","cwd":"/w/{session}","hook_event_name":"PreToolUse","tool_name":"Edit"}}"#);
        let chain = json!([{ "pid": 4711, "start": 5 }, { "pid": 4712, "start": 6 }]);
        e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "chain": chain }));
    }

    /// Mitte der Figur `i` und eine Stelle auf dem Cover.
    fn spots(e: &Engine, i: usize) -> (Point, Point) {
        let w = e.island.current().w;
        (Point::new(e.surface_w / 2.0 + e.workers[i].0, 14.0), Point::new((e.surface_w - w) / 2.0 + 20.0, 14.0))
    }

    #[test]
    fn a_helper_beside_the_song_is_clicked_without_the_notch_opening() {
        let sb = Sandbox::new("beside-one");
        let mut e = always(&sb);
        song(&mut e);
        run(&mut e, 100.0, 1.0);
        let alone = e.island.current().w;
        works(&mut e, "a");
        run(&mut e, 101.0, 3.0);
        assert!(e.mode() == Mode::Closed, "der Song bleibt");
        assert!(e.island.current().w > alone + 50.0, "{} {alone}", e.island.current().w);
        assert_eq!(e.workers.len(), 1);
        open_doors(&mut e);
        let (helper, cover) = spots(&e, 0);
        assert!(helper.x > e.surface_w / 2.0);
        e.pointer_move(Some(helper));
        assert_eq!(run(&mut e, 104.0, 2.0).open, 0, "bleibt zu");
        e.pointer_down(helper);
        e.pointer_up(helper);
        assert!(requests(&mut e).iter().any(|r| r["do"] == "agent_window"));
        assert_eq!(run(&mut e, 106.0, 0.5).open, 0);
        // Vom Helfer auf das Cover: wie immer.
        e.pointer_move(Some(cover));
        assert_eq!(run(&mut e, 106.5, 1.5).open, 1);
    }

    #[test]
    fn two_helpers_stand_beside_the_song_and_its_title_makes_room() {
        let sb = Sandbox::new("beside-two");
        let mut e = always(&sb);
        e.set_max_width(900.0);
        song(&mut e);
        works(&mut e, "a");
        works(&mut e, "b");
        run(&mut e, 100.0, 3.0);
        assert!(e.mode() == Mode::Closed);
        assert_eq!(e.workers.len(), 2, "{:?} {} {:?}", e.workers, e.island.current().w, e.crowd);
        assert!(e.workers.iter().all(|w| w.0 > 0.0), "{:?}", e.workers);
        assert!(!shown(&e).contains("Canción") && !shown(&e).contains("Artista"), "{}", shown(&e));
        let (helper, _) = spots(&e, 1);
        e.pointer_move(Some(helper));
        assert_eq!(run(&mut e, 103.0, 2.0).open, 0);
        // Eng: die Reihe rückt zusammen und bleibt rechts vom Cover.
        e.pointer_move(None);
        e.set_max_width(260.0);
        run(&mut e, 106.0, 2.0);
        let w = e.island.current().w;
        assert!(w <= 240.0 && e.workers.iter().all(|x| x.0 - x.1 >= 34.0 - w / 2.0 && x.0 + x.1 <= w / 2.0 + 1.0), "{w} {:?}", e.workers);
    }

    #[test]
    fn minimal_stays_minimal_and_without_a_song_the_helpers_take_the_notch() {
        let sb = Sandbox::new("beside-minimal");
        let mut e = always(&sb);
        works(&mut e, "a");
        run(&mut e, 100.0, 2.0);
        assert!(e.mode() == Mode::Rest && e.beside_w() == 0.0);
        e.command(&json!({ "cmd": "set", "settings": { "minimal": true } }));
        song(&mut e);
        run(&mut e, 102.0, 1.0);
        assert_eq!(e.beside_w(), 0.0);
    }
}
