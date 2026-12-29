//! Der Stand für das Einstellungsfenster.

use super::Engine;
use notchi_core::agent_hooks::Helper;
use notchi_core::i18n;
use serde_json::{json, Value};

impl Engine {
    /// Alles, was die Einstellungen zeigen.
    pub fn state_json(&self) -> String {
        let s = &self.st.settings;
        let helpers: Vec<Value> = Helper::ALL
            .into_iter()
            .map(|h| {
                let mascot = serde_json::to_value(&s.agent_mascots).unwrap_or_default()[h.id()].clone();
                let mut found = self.found;
                let mut linked = s.agent_links;
                json!({ "id": h.id(), "name": h.name(), "found": *found.at(h), "linked": *linked.at(h), "mascot": mascot })
            })
            .collect();
        let custom: Vec<Value> = s
            .custom_helpers
            .iter()
            .map(|c| {
                let command = format!("'{}' --helper {} --event done", self.exe.replace('\'', "'\\''"), c.id);
                json!({ "id": c.id, "name": c.shown_name(), "on": c.on, "command": command })
            })
            .collect();
        let lang = i18n::lang();
        json!({
            "settings": s,
            "antics": s.antics(),
            "antics_count": s.antics().count(),
            "antics_own": s.mascot_own.is_some(),
            "helpers": helpers,
            "custom": custom,
            "problem": self.problem,
            "lang": lang,
            "rex": self.rex,
            "update": self.update_json(),
            "keep_done": self.keep_done,
            "looks": self.looks_json(),
            "defaults": super::mac::mac_defaults(),
            "clips_dir": crate::paths::clip_images_dir(),
        })
        .to_string()
    }
}
