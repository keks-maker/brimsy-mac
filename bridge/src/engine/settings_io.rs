//! Die Einstellungsdatei: was darin steht und was angenommen wird, entscheidet
//! `notchi_core::settings_file`; Dialog und Datei gehören Swift.

use super::Engine;
use notchi_core::settings_file::{self, Refusal};
use notchi_core::store;
use serde_json::Value;

/// Was es nur auf dem Mac gibt und mitreist. Ein Brimsy für Windows liest
/// über den Schlüssel hinweg. Rex, die Schriftgröße im Rex-Terminal und alles
/// aus `mac.json` gehören zu diesem Mac und seinen Freigaben.
const OWN: &str = "mac";

impl Engine {
    /// Der Inhalt der Datei.
    pub fn settings_export(&self) -> String {
        let file = settings_file::write(&self.st.settings);
        let Ok(mut file) = serde_json::from_slice::<Value>(&file) else { return String::new() };
        file[OWN] = self.own_fields();
        serde_json::to_string_pretty(&file).unwrap_or_default()
    }

    fn own_fields(&self) -> Value {
        serde_json::json!({ "keep_done": self.keep_done })
    }

    /// Lädt eine Datei, die der User gewählt hat. Zurück: was daraus wurde.
    pub fn settings_import(&mut self, bytes: &[u8]) -> &'static str {
        let incoming = match settings_file::read(bytes) {
            Ok(incoming) => incoming,
            Err(Refusal::TooLarge) => return "too_large",
            Err(Refusal::NotOurs) => return "not_ours",
            Err(Refusal::Broken) => return "broken",
            Err(Refusal::Newer) => return "newer",
        };
        // Was diese Sitzung nicht schreibt, wäre beim Beenden wieder weg.
        if self.keep_settings {
            crate::pwarn!("settings file: this session does not write settings.json, so nothing is loaded");
            return "no_copy";
        }
        // Erst eine Kopie der jetzigen: ohne sie ändert sich nichts.
        let path = self.data_dir.join("settings.json");
        let copy = serde_json::to_value(&self.st.settings)
            .and_then(|mut now| {
                now[OWN] = self.own_fields();
                serde_json::to_vec_pretty(&now)
            })
            .map_err(std::io::Error::other)
            .and_then(|now| store::keep_copy(&path, &now));
        if let Err(e) = copy {
            crate::pwarn!("settings file: no copy of the present ones ({:?})", e.kind());
            return "no_copy";
        }
        let mut next = incoming.onto(&self.st.settings);
        // Der Ordner Downloads braucht eine Freigabe von macOS: nach ihr wird
        // nur beim Einschalten von Hand gefragt.
        next.shelf_downloads &= self.st.settings.shelf_downloads;
        let own = store::parse_json::<Value>(std::str::from_utf8(bytes).unwrap_or_default()).unwrap_or_default();
        self.apply_settings(next);
        if let Some(on) = own[OWN]["keep_done"].as_bool() {
            self.set_keep_done(on);
        }
        "loaded"
    }
}

#[cfg(test)]
mod tests {
    use super::super::tests::Sandbox;
    use serde_json::{json, Value};

    fn copies(sb: &Sandbox) -> usize {
        let names = std::fs::read_dir(&sb.dir).unwrap().flatten().map(|f| f.file_name().to_string_lossy().into_owned());
        names.filter(|n| n.starts_with("settings.before-")).count()
    }

    #[test]
    fn a_saved_file_brings_it_back_after_a_copy() {
        let sb = Sandbox::new("settings-file");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "set", "settings": { "scale": 1.25, "mascot_name": "SECRET", "back_arrow": false } }));
        e.command(&json!({ "cmd": "keep_done", "on": false }));
        let file = e.settings_export();
        assert!(!file.contains("SECRET"));
        assert!(!file.contains("\"rex") && !file.contains("monitor") && !file.contains("agent_links"));
        e.command(&json!({ "cmd": "set", "settings": { "scale": 1.0 } }));
        e.command(&json!({ "cmd": "keep_done", "on": true }));
        assert_eq!(e.settings_import(file.as_bytes()), "loaded");
        assert_eq!((e.st.settings.scale, e.st.settings.mascot_name.as_str()), (1.25, "SECRET"));
        assert!(!e.keep_done);
        assert_eq!(copies(&sb), 1);
        let kept = std::fs::read_dir(&sb.dir).unwrap().flatten()
            .find(|f| f.file_name().to_string_lossy().starts_with("settings.before-")).unwrap();
        let kept: Value = serde_json::from_slice(&std::fs::read(kept.path()).unwrap()).unwrap();
        assert_eq!(kept["scale"], 1.0, "die von vorher");
    }

    #[test]
    fn a_file_of_windows_neither_asks_for_anything_nor_loses_its_fields() {
        let sb = Sandbox::new("settings-windows");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "set", "settings": { "shelf_downloads": false } }));
        let file = json!({ "brimsy_settings": 6, "settings": {
            "shelf_downloads": true, "taskbar_search": "Icon", "one_click_connect": true, "unknown_to_all": 1,
            "agent_links": { "claude": true }, "autostart": true, "claude_limits": true, "keep_clipboard": true } });
        e.take_requests();
        assert_eq!(e.settings_import(file.to_string().as_bytes()), "loaded");
        let s = &e.st.settings;
        assert!(!s.shelf_downloads && !s.agent_links.get(notchi_core::agent_hooks::Helper::Claude) && !s.claude_limits && !s.keep_clipboard);
        assert!(!e.take_requests().contains("login"));
        assert!(!sb.dir.join("claude/settings.json").exists(), "keine Hooks");
        let again: Value = serde_json::from_str(&e.settings_export()).unwrap();
        assert_eq!(again["settings"]["one_click_connect"], true);
        // Wer ihn schon beobachtet, tut das weiter.
        e.command(&json!({ "cmd": "set", "settings": { "shelf_downloads": true } }));
        assert_eq!(e.settings_import(file.to_string().as_bytes()), "loaded");
        assert!(e.st.settings.shelf_downloads);
    }

    #[test]
    fn a_file_that_is_no_good_changes_nothing() {
        let sb = Sandbox::new("settings-refused");
        let mut e = sb.engine();
        let before = e.st.settings.clone();
        for (bytes, why) in [
            (b"hello".to_vec(), "not_ours"),
            (br#"{"brimsy_settings":6,"settings":{"sca"#.to_vec(), "broken"),
            (br#"{"brimsy_settings":99,"settings":{"scale":1}}"#.to_vec(), "newer"),
            (vec![b' '; notchi_core::settings_file::MAX_BYTES + 1], "too_large"),
        ] {
            assert_eq!(e.settings_import(&bytes), why);
        }
        assert_eq!((e.st.settings.clone(), copies(&sb)), (before, 0));
    }

    #[test]
    fn a_session_that_does_not_write_settings_loads_nothing() {
        use std::os::unix::fs::PermissionsExt;
        let sb = Sandbox::new("settings-read-only");
        let path = sb.dir.join("settings.json");
        std::fs::write(&path, "{}").unwrap();
        let lock = |mode| std::fs::set_permissions(&path, std::fs::Permissions::from_mode(mode)).unwrap();
        lock(0o000);
        let mut e = sb.engine();
        let file = json!({ "brimsy_settings": 6, "settings": { "scale": 1.5 } }).to_string();
        let outcome = e.settings_import(file.as_bytes());
        lock(0o600);
        assert_eq!((outcome, e.st.settings.scale, copies(&sb)), ("no_copy", 1.0, 0));
    }

    #[test]
    fn a_file_of_a_newer_version_is_never_written_over() {
        let sb = Sandbox::new("settings-newer");
        let path = sb.dir.join("settings.json");
        let newer = r#"{"settings_version":99,"scale":1.25,"from_the_future":true}"#;
        std::fs::write(&path, newer).unwrap();
        let mut e = sb.engine();
        assert_eq!(e.st.settings.scale, 1.25, "gelesen wird sie");
        e.command(&json!({ "cmd": "set", "settings": { "scale": 1.0 } }));
        assert_eq!(e.st.settings.scale, 1.0, "Brimsy läuft trotzdem");
        let file = json!({ "brimsy_settings": 6, "settings": { "scale": 1.5 } }).to_string();
        assert_eq!(e.settings_import(file.as_bytes()), "no_copy");
        assert_eq!(std::fs::read_to_string(&path).unwrap(), newer);
    }

    #[test]
    fn the_copy_brings_back_what_only_the_mac_has() {
        let sb = Sandbox::new("settings-copy-mac");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "keep_done", "on": false }));
        let file = json!({ "brimsy_settings": 6, "settings": { "scale": 1.5 }, "mac": { "keep_done": true } });
        assert_eq!(e.settings_import(file.to_string().as_bytes()), "loaded");
        assert!(e.keep_done);
        let kept = std::fs::read_dir(&sb.dir).unwrap().flatten()
            .find(|f| f.file_name().to_string_lossy().starts_with("settings.before-")).unwrap();
        let kept = std::fs::read(kept.path()).unwrap();
        assert_eq!(e.settings_import(&kept), "loaded");
        assert_eq!((e.st.settings.scale, e.keep_done), (1.0, false));
    }

    #[test]
    fn without_a_copy_nothing_is_loaded() {
        use std::os::unix::fs::PermissionsExt;
        let sb = Sandbox::new("settings-no-copy");
        let mut e = sb.engine();
        let file = json!({ "brimsy_settings": 6, "settings": { "scale": 1.5 } }).to_string();
        let lock = |mode| std::fs::set_permissions(&sb.dir, std::fs::Permissions::from_mode(mode)).unwrap();
        lock(0o500);
        let outcome = e.settings_import(file.as_bytes());
        lock(0o700);
        assert_eq!((outcome, e.st.settings.scale), ("no_copy", 1.0));
    }
}
