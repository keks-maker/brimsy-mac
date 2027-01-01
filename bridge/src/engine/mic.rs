//! Das Mikrofon stummschalten. Was ein Druck tut, was die Notch zeigt und wo
//! man drückt, entscheidet `notchi_core::microphone`; mit CoreAudio spricht
//! Swift (`Microphone.swift`) und meldet je Gerät, ob es stumm ist.

use super::Engine;
use crate::state::{Did, HudKind};
use notchi_core::geom::Point;
use notchi_core::microphone::State;
use serde_json::{json, Value};

fn state_of(v: &Value) -> State {
    let muted: Vec<bool> = v["muted"].as_array().into_iter().flatten().filter_map(Value::as_bool).collect();
    State::of(&muted)
}

impl Engine {
    /// Kürzel oder Punkt: Swift liest erst, wie das Gerät steht, und fragt
    /// dann mit `mic_press`, was zu tun ist.
    pub(super) fn press_mic(&mut self) {
        self.request(json!({ "do": "mic_press" }));
    }

    pub(super) fn on_mic_press(&mut self, v: &Value) {
        match state_of(v).pressed() {
            Some(muted) => self.request(json!({ "do": "mic_set", "muted": muted })),
            None => {
                self.st.mic = State::Missing;
                self.offer_hud(HudKind::Did(Did::Mic(State::Missing)));
            }
        }
    }

    /// Wie das Mikrofon steht. `cause`: "asked" nach einem Druck, "change",
    /// wenn jemand es umgeschaltet hat, sonst bloß gelesen (anderes Gerät,
    /// Beginn des Zuhörens), was keine Nachricht ist.
    pub(super) fn on_mic(&mut self, v: &Value) {
        let state = state_of(v);
        let cause = v["cause"].as_str().unwrap_or("");
        let news = cause == "change" && state != self.st.mic;
        self.st.mic = state;
        if cause == "asked" || news && self.st.settings.huds.microphone && state.muted().is_some() {
            self.offer_hud(HudKind::Did(Did::Mic(state)));
        }
    }

    /// Ob `p` auf dem Punkt der zugeklappten Notch liegt: dort klappt sie
    /// nicht auf, sonst deckte sie zu, was man drücken will.
    pub(super) fn over_mic(&self, p: Point) -> bool {
        !self.expanded
            && self.peek.is_none()
            && self.hits.iter().rev().find(|h| h.rect.contains(p)).is_some_and(|h| h.id == crate::activities::mic_id())
    }
}

#[cfg(test)]
mod tests {
    use super::super::tests::{run, Sandbox};
    use super::super::Engine;
    use super::*;
    use notchi_core::microphone::Dot;

    fn hud(e: &Engine) -> Option<State> {
        match e.hud {
            Some(HudKind::Did(Did::Mic(s))) => Some(s),
            _ => None,
        }
    }

    fn told(e: &mut Engine) -> Vec<Value> {
        serde_json::from_str::<Vec<Value>>(&e.take_requests()).unwrap()
    }

    /// Nachgestellt, wie Swift antwortet: was gesetzt werden soll, gilt für alle.
    fn press(e: &mut Engine, devices: &mut [bool]) {
        e.command(&json!({ "cmd": "action", "name": "mic" }));
        assert!(told(e).iter().any(|r| r["do"] == "mic_press"));
        e.command(&json!({ "cmd": "mic_press", "muted": devices }));
        if let Some(set) = told(e).iter().find(|r| r["do"] == "mic_set") {
            devices.iter_mut().for_each(|m| *m = set["muted"] == true);
            e.command(&json!({ "cmd": "mic", "cause": "asked", "muted": devices }));
        }
    }

    fn report(e: &mut Engine, cause: &str, muted: &[bool]) {
        e.hud = None;
        e.command(&json!({ "cmd": "mic", "cause": cause, "muted": muted }));
    }

    #[test]
    fn a_press_does_the_opposite_and_says_what_came_of_it() {
        let sb = Sandbox::new("mic-press");
        let mut e = sb.engine();
        let mut devices = [false];
        press(&mut e, &mut devices);
        assert_eq!((devices, hud(&e)), ([true], Some(State::Muted)));
        press(&mut e, &mut devices);
        assert_eq!((devices, hud(&e)), ([false], Some(State::Live)));
        press(&mut e, &mut []);
        assert_eq!(hud(&e), Some(State::Missing), "ohne Gerät");
    }

    #[test]
    fn only_someone_switching_it_is_news() {
        let sb = Sandbox::new("mic-news");
        let mut e = sb.engine();
        report(&mut e, "read", &[false]);
        assert_eq!(hud(&e), None);
        report(&mut e, "change", &[true]);
        assert_eq!(hud(&e), Some(State::Muted), "die Taste oder ein anderes Programm");
        report(&mut e, "change", &[true]);
        assert_eq!(hud(&e), None, "das Echo des eigenen Schaltens");
        report(&mut e, "device", &[false]);
        assert_eq!((hud(&e), e.st.mic), (None, State::Live), "ein anderes Gerät");
        report(&mut e, "change", &[]);
        assert_eq!(hud(&e), None);
        e.command(&json!({ "cmd": "set", "settings": { "huds": { "microphone": false } } }));
        report(&mut e, "change", &[true]);
        assert_eq!(hud(&e), None, "die Anzeige ist aus");
    }

    #[test]
    fn the_dot_follows_use_and_mute() {
        let sb = Sandbox::new("mic-dot");
        let mut e = sb.engine();
        let used = |e: &mut Engine, on: bool| e.command(&json!({ "cmd": "in_use", "camera": false, "mic": on, "first": true }));
        report(&mut e, "read", &[true]);
        assert_eq!(e.st.closed_mic_dot(), None, "niemand hört zu");
        used(&mut e, true);
        assert_eq!(e.st.closed_mic_dot(), Some(Dot::Muted), "stumm schon beim Start");
        assert!(!e.can_rest(), "kein Nickerchen darüber");
        report(&mut e, "change", &[false]);
        assert_eq!(e.st.closed_mic_dot(), Some(Dot::Live));
        e.command(&json!({ "cmd": "set", "settings": { "in_use_dot": false } }));
        assert_eq!(e.st.closed_mic_dot(), None);
        e.command(&json!({ "cmd": "set", "settings": { "in_use_dot": true } }));
        used(&mut e, false);
        assert_eq!(e.st.closed_mic_dot(), None);
    }

    fn click_on_the_dot(name: &str, cutout: f32) {
        let sb = Sandbox::new(name);
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "cutout", "w": cutout, "h": if cutout > 0.0 { 32 } else { 0 } }));
        e.set_screen(1512.0, 900.0, 2.0);
        e.set_max_width(400.0);
        e.command(&json!({ "cmd": "in_use", "camera": false, "mic": true, "first": true }));
        report(&mut e, "read", &[false]);
        run(&mut e, 100.0, 1.0);
        let at = e.hits.iter().rev().find(|h| h.id == crate::activities::mic_id()).expect("der Punkt").rect.center();
        e.pointer_move(Some(at));
        run(&mut e, 101.0, 2.0);
        assert!(!e.expanded, "auf dem Punkt klappt nichts auf");
        e.take_requests();
        e.pointer_down(at);
        run(&mut e, 103.0, 0.1);
        e.pointer_up(at);
        run(&mut e, 103.1, 0.1);
        assert!(told(&mut e).iter().any(|r| r["do"] == "mic_press"));
        assert!(!e.expanded);
        // Unter dem HUD macht derselbe Punkt auf dem Bildschirm es rückgängig;
        // die Fläche wächst dabei zu beiden Seiten.
        let was = e.surface_w;
        report(&mut e, "asked", &[true]);
        run(&mut e, 103.3, 0.5);
        let at = Point::new(at.x + (e.surface_w - was) / 2.0, at.y);
        e.pointer_down(at);
        run(&mut e, 103.9, 0.1);
        e.pointer_up(at);
        run(&mut e, 104.0, 0.1);
        assert!(told(&mut e).iter().any(|r| r["do"] == "mic_press"), "unter dem HUD");
    }

    #[test]
    fn the_dot_is_clicked_without_opening_the_notch() {
        click_on_the_dot("mic-click", 0.0);
    }

    #[test]
    fn so_is_the_one_beside_a_real_notch() {
        click_on_the_dot("mic-click-wing", 200.0);
    }
}
