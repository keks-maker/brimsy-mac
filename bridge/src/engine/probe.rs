//! Was die Form gerade tut, für den Selbsttest (`Brimsy --selftest`): nur
//! lesen, der Betrieb fragt nie danach.

use super::Engine;
use serde_json::json;

impl Engine {
    pub fn probe_json(&self) -> String {
        let named = |v: Option<String>| v.unwrap_or_default();
        json!({
            // Gesetzt wird eine Szene auch für eine Figur, die dazu nicht kommt.
            "scene": named(self.st.scene.filter(|s| s.0.comes(&self.st.settings)).map(|s| format!("{:?}", s.0))),
            "scene_at": self.st.scene.map_or(0.0, |s| s.1),
            "visit": named(self.st.visits.showing().map(|v| format!("{:?}", v.moment))),
            "peek": named(self.peek.as_ref().map(|k| format!("{k:?}"))),
            "hud": named(self.hud.as_ref().map(|k| format!("{k:?}"))),
            "expanded": self.expanded,
            "panel": named(self.st.panel.map(|k| format!("{k:?}"))),
            "page": format!("{:?}", self.st.page),
            "tour": named(self.st.ui.tour.step().map(|s| format!("{s:?}"))),
            "tour_dim": self.tour_dims(),
            "track": self.st.media.as_ref().map(|m| m.title.clone()).unwrap_or_default(),
            "players": self.st.players.names.len(),
            "helper_x": self.workers.first().map_or(0.0, |w| w.0),
            "dnd": self.st.settings.dnd,
            "shelf": self.st.store.shelf.items.len(),
            "drop_zone": self.st.drop_zone.is_some(),
            "gulp": self.st.gulp_at.is_some(),
        })
        .to_string()
    }
}

#[test]
fn the_probe_names_what_is_shown_and_a_sleep_can_be_aged() {
    let sb = super::tests::Sandbox::new("probe");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "mascot": true } }));
    e.command(&json!({ "cmd": "mood", "mood": "Playful" }));
    super::tests::run(&mut e, 100.0, 5.0);
    e.command(&json!({ "cmd": "volume", "level": 0.5 }));
    e.command(&json!({ "cmd": "volume", "level": 0.97 }));
    let seen: serde_json::Value = serde_json::from_str(&e.probe_json()).unwrap();
    assert_eq!(seen["scene"], "Blast");
    assert!(seen["hud"].as_str().unwrap().starts_with("Volume"));
    e.command(&json!({ "cmd": "sleep", "ago": 3600.0 }));
    assert!(super::events::real_time() - e.slept_at.unwrap() >= 3600.0);
}
