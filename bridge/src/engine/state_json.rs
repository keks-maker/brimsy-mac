//! Der Stand für das Einstellungsfenster.

use super::Engine;
use notchi_core::agent::Who;
use notchi_core::agent_hooks::Helper;
use notchi_core::i18n;
use notchi_core::settings::Several;
use super::events::ANTIC_GROUPS;
use notchi_core::antics::{Antics, Bit};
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
        // Die Auswahl wie `agents_at_once` der Vorlage.
        let first = |h: &Helper| s.agent_links.get(*h) || s.agents.several == Several::First(*h);
        let firsts = Helper::ALL.into_iter().filter(first).map(|h| (Several::First(h), Some(h.name().to_string())));
        let own = s.custom_helpers.iter().filter_map(|c| {
            let Who::Own(key) = c.who() else { return None };
            let one = Several::FirstOwn(key);
            (c.on || s.agents.several == one).then(|| (one, Some(c.shown_name().to_string())))
        });
        let choices: Vec<_> = [(Several::Together, None), (Several::Latest, None)]
            .into_iter()
            .chain(firsts)
            .chain(own)
            .collect();
        // Ein gelöschtes Werkzeug steht nicht mehr zur Wahl: dann der erste Eintrag.
        let at = choices.iter().position(|(value, _)| *value == s.agents.several).unwrap_or(0);
        let several: Vec<Value> = choices
            .into_iter()
            .enumerate()
            .map(|(i, (value, name))| json!({ "value": value, "name": name, "chosen": i == at }))
            .collect();
        let lang = i18n::lang();
        json!({
            "settings": s,
            "antics": s.antics(),
            "antics_count": antic_count(&s.antics()),
            "antics_own": s.mascot_own.is_some(),
            "antic_bits": antic_bits(&s.antics()),
            "helpers": helpers,
            "custom": custom,
            "several": several,
            "problem": self.problem,
            "lang": lang,
            "pomodoro_presets": notchi_core::pomodoro::Preset::ALL.map(|p| p.label()),
            "pomodoro_preset": notchi_core::pomodoro::Preset::of(&s.pomodoro)
                .and_then(|p| notchi_core::pomodoro::Preset::ALL.iter().position(|x| *x == p)),
            "data_dir": self.data_dir,
            "shelf_max": notchi_core::shelf::MAX_ITEMS,
            "rex": self.rex,
            "update": self.update_json(),
            "keep_done": self.keep_done,
            "calendars": self.calendars_json(),
            "calendars_locked": self.calendars_locked(),
            "looks": self.looks_json(),
            "defaults": super::mac::mac_defaults(),
            "clips_dir": crate::paths::clip_images_dir(),
        })
        .to_string()
    }
}

/// Num Lock und Flugmodus gibt es auf dem Mac nicht.
const NOT_ON_MAC: [Bit; 2] = [Bit::NumLock, Bit::Airplane];

/// Wie `Antics::count`, ohne die Animationen, die nie kommen können.
fn antic_count(antics: &Antics) -> (usize, usize) {
    let (on, all) = antics.count();
    (on - NOT_ON_MAC.iter().filter(|b| antics.does(**b)).count(), all - NOT_ON_MAC.len())
}

/// Jede einzelne Animation in der Reihenfolge von `core`, mit ihrer Gruppe.
fn antic_bits(antics: &Antics) -> Vec<Value> {
    Bit::ALL
        .into_iter()
        .filter(|b| !NOT_ON_MAC.contains(b))
        .map(|b| {
            let group = ANTIC_GROUPS.iter().find(|(_, g)| *g == b.group()).map(|(name, _)| *name);
            json!({ "key": b, "group": group, "on": antics.does(b) })
        })
        .collect()
}
