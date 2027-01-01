//! Neue Versionen: wann gesucht wird, was davon in der Notch erscheint und was
//! zwischen Starts gemerkt wird. Die Regeln kommen aus `core::update`, der
//! Ablauf wie in `app.rs` des Originals; suchen, laden und ersetzen macht
//! Sparkle in der App (Aufträge `update_check` und `update_install`).

use super::Engine;
use crate::clock;
use crate::services::updater;
use crate::state::PeekKind;
use notchi_core::hush::Caller;
use notchi_core::update::{self, State, Version};
use serde_json::{json, Value};

/// Ni nada más arrancar, ni con el notch ocupado.
const FIRST_S: f64 = 30.0;
const BUSY_S: f64 = 600.0;
/// Ein wenig nach dem Start, damit man es sieht.
const UPDATED_AFTER_S: f64 = 4.0;

#[derive(Clone, Copy, Default, PartialEq, Debug)]
pub(super) enum Status {
    #[default]
    Unknown,
    Checking,
    Newest,
    Newer(Version),
    Failed,
}

#[derive(Default)]
pub(super) struct Updates {
    /// Die Version der App ("0.2.0"); leer, solange die App nichts gesagt hat.
    version: String,
    /// Diese Kopie kann sich selbst ersetzen.
    possible: bool,
    status: Status,
    state: State,
    /// Nächste Suche (Zeit wie `frame`).
    due: Option<f64>,
    /// Wann der Partyhut fällig ist.
    updated_at: Option<f64>,
    /// Das Aktualisieren kam aus der Notch: ein Fehler wird dort gesagt.
    from_notch: bool,
}

impl Engine {
    fn update_path(&self) -> std::path::PathBuf {
        self.data_dir.join("update.json")
    }

    fn remember_updates(&self) {
        if let Err(e) = notchi_core::store::write_json_atomic(&self.update_path(), &self.updates.state) {
            crate::pwarn!("update: cannot remember the last check: {e}");
        }
    }

    fn update_wanted(&self) -> bool {
        self.updates.possible && self.st.settings.update_check
    }

    /// Höchstens ein Zeitpunkt für die nächste Suche, oder keiner.
    pub(super) fn plan_updates(&mut self) {
        self.updates.due = self.update_wanted().then(|| {
            let last = self.updates.state.checked_at;
            clock::mono() + (update::next_check_s(clock::wall() as i64, last) as f64).max(FIRST_S)
        });
    }

    /// Die App ist da: ihre Version, und ob sie sich ersetzen kann.
    pub(super) fn update_setup(&mut self, v: &Value) {
        self.updates.version = v["version"].as_str().unwrap_or("").to_string();
        self.updates.possible = v["possible"].as_bool().unwrap_or(false);
        updater::set_possible(self.updates.possible);
        self.updates.state = notchi_core::store::load_json::<State>(&self.update_path()).0;
        if self.updates.state.ran != self.updates.version {
            // Wer gerade erst installiert hat, für den ist nichts neu.
            if self.fresh {
                self.updates.state.ran = self.updates.version.clone();
                self.remember_updates();
            } else {
                self.updates.updated_at = Some(clock::mono() + UPDATED_AFTER_S);
            }
        }
        self.plan_updates();
    }

    /// Was die Suche ergab ("checking", "newest", "newer", "failed").
    pub(super) fn update_status(&mut self, v: &Value) {
        let found = v["version"].as_str().and_then(Version::parse);
        self.updates.status = match (v["status"].as_str(), found) {
            (Some("checking"), _) => {
                self.updates.status = Status::Checking;
                return;
            }
            (Some("newest"), _) => Status::Newest,
            (Some("newer"), Some(found)) => Status::Newer(found),
            _ => Status::Failed,
        };
        // Auch ein Fehler zählt: ohne Netz wird nicht gedrängt.
        self.updates.state.checked_at = clock::wall() as i64;
        self.remember_updates();
        if !self.update_wanted() {
            return;
        }
        self.updates.due = Some(clock::mono() + update::EVERY_S as f64);
        let manual = v["manual"].as_bool().unwrap_or(false);
        let Status::Newer(found) = self.updates.status else { return };
        if manual || !update::should_tell(found, &self.updates.version, &self.updates.state.told) {
            return;
        }
        self.offer_system(PeekKind::Update(found));
        // Ließ sie sich nicht zeigen, beim nächsten Mal wieder.
        if self.peek == Some(PeekKind::Update(found)) {
            self.updates.state.told = found.to_string();
            self.remember_updates();
        }
    }

    pub(super) fn update_step(&mut self, v: &Value) {
        use updater::Step;
        let percent = v["percent"].as_u64().unwrap_or(0).min(100) as u8;
        updater::set_step(match v["step"].as_str() {
            Some("getting") => Step::Getting(percent),
            Some("installing") => Step::Installing,
            Some("failed") => Step::Failed,
            _ => Step::Idle,
        });
        // Aus der Notch verlangt, sagt auch die Notch, dass es misslang.
        if updater::step() == Step::Failed && std::mem::take(&mut self.updates.from_notch) {
            if let Status::Newer(found) = self.updates.status {
                self.offer_system(PeekKind::Update(found));
            }
        }
    }

    /// "Aktualisieren" in den Einstellungen oder ein Klick auf die Meldung.
    pub(super) fn update_install(&mut self, from_notch: bool) {
        self.updates.from_notch = from_notch;
        self.request(json!({ "do": "update_install" }));
    }

    /// Fällige Suche und fälliger Partyhut; jedes Bild, ohne eigenen Zeitgeber.
    pub(super) fn check_updates(&mut self, now: f64) {
        if self.updates.due.is_some_and(|t| t <= now) {
            if !self.update_wanted() {
                self.updates.due = None;
            } else if self.held(Caller::Pc) || self.peek.is_some() || self.hud.is_some() {
                self.updates.due = Some(now + BUSY_S);
            } else {
                // Das Ergebnis stellt die Zeit neu.
                self.updates.due = Some(now + update::EVERY_S as f64);
                self.request(json!({ "do": "update_check" }));
            }
        }
        if self.updates.updated_at.is_some_and(|t| t <= now) {
            self.updates.updated_at = None;
            self.offer_system(PeekKind::Updated);
            // Mit belegter Notch beim nächsten Start.
            if self.peek == Some(PeekKind::Updated) {
                self.updates.state.ran = self.updates.version.clone();
                self.remember_updates();
            }
        }
    }

    pub(super) fn update_wakes(&self) -> impl Iterator<Item = f64> {
        self.updates.due.into_iter().chain(self.updates.updated_at)
    }

    pub(super) fn update_json(&self) -> Value {
        let (status, version) = match self.updates.status {
            Status::Unknown => ("unknown", None),
            Status::Checking => ("checking", None),
            Status::Newest => ("newest", None),
            Status::Newer(v) => ("newer", Some(v.to_string())),
            Status::Failed => ("failed", None),
        };
        let (step, percent) = match updater::step() {
            updater::Step::Idle => ("idle", 0),
            updater::Step::Getting(p) => ("getting", p),
            updater::Step::Installing => ("installing", 0),
            updater::Step::Failed => ("failed", 0),
        };
        json!({ "possible": self.updates.possible, "status": status, "version": version, "step": step, "percent": percent })
    }
}

#[cfg(test)]
mod tests {
    use super::super::tests::{requests, run, texts, Sandbox};
    use serde_json::json;

    fn setup(e: &mut super::Engine) {
        e.command(&json!({ "cmd": "update_setup", "version": "0.2.0", "possible": true }));
    }

    fn checks(e: &mut super::Engine) -> usize {
        requests(e).iter().filter(|r| r["do"] == "update_check").count()
    }

    #[test]
    fn it_looks_thirty_seconds_after_the_start_and_not_twice_in_a_row() {
        let sb = Sandbox::new("up-first");
        let mut e = sb.engine();
        setup(&mut e);
        run(&mut e, 101.0, 20.0);
        assert_eq!(checks(&mut e), 0);
        run(&mut e, 121.0, 15.0);
        assert_eq!(checks(&mut e), 1);
        run(&mut e, 136.0, 60.0);
        assert_eq!(checks(&mut e), 0);
    }

    #[test]
    fn switched_off_it_never_asks() {
        let sb = Sandbox::new("up-off");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "set", "settings": { "update_check": false } }));
        setup(&mut e);
        run(&mut e, 101.0, 100.0);
        e.command(&json!({ "cmd": "resumed" }));
        run(&mut e, 201.0, 100.0);
        assert_eq!(checks(&mut e), 0);
    }

    #[test]
    fn a_new_version_is_told_once_and_a_click_installs_it() {
        let sb = Sandbox::new("up-new");
        let mut e = sb.engine();
        setup(&mut e);
        run(&mut e, 101.0, 2.0);
        e.command(&json!({ "cmd": "update_status", "status": "newer", "version": "0.2.1" }));
        assert!(matches!(e.peek, Some(crate::state::PeekKind::Update(_))));
        run(&mut e, 103.0, 1.0);
        assert!(texts(&e).contains("0.2.1"), "{}", texts(&e));
        e.command(&json!({ "cmd": "dismiss" }));
        e.command(&json!({ "cmd": "update_status", "status": "newer", "version": "0.2.1" }));
        assert!(e.peek.is_none(), "schon gesagt");
        assert_eq!(e.update_json()["status"], "newer");
        e.update_install(true);
        assert!(requests(&mut e).iter().any(|r| r["do"] == "update_install"));
        e.command(&json!({ "cmd": "update_step", "step": "failed" }));
        assert!(matches!(e.peek, Some(crate::state::PeekKind::Update(_))), "der Fehler in der Notch");
    }

    #[test]
    fn a_manual_search_and_an_older_version_stay_quiet() {
        let sb = Sandbox::new("up-quiet");
        let mut e = sb.engine();
        setup(&mut e);
        run(&mut e, 101.0, 2.0);
        e.command(&json!({ "cmd": "update_status", "status": "newer", "version": "0.3.0", "manual": true }));
        e.command(&json!({ "cmd": "update_status", "status": "newer", "version": "0.1.0" }));
        e.command(&json!({ "cmd": "update_status", "status": "failed" }));
        assert!(e.peek.is_none());
    }

    #[test]
    fn the_party_hat_comes_once_after_an_update() {
        let sb = Sandbox::new("up-party");
        let mut e = sb.engine();
        setup(&mut e);
        run(&mut e, 101.0, 6.0);
        assert!(matches!(e.peek, Some(crate::state::PeekKind::Updated)));
        assert!(texts(&e).contains(env!("CARGO_PKG_VERSION")), "{}", texts(&e));
        drop(e);
        let mut again = sb.engine();
        setup(&mut again);
        run(&mut again, 101.0, 6.0);
        assert!(again.peek.is_none());
    }

    #[test]
    fn the_app_version_is_the_one_the_texts_say() {
        let project = include_str!("../../../app/project.yml");
        let wanted = format!("MARKETING_VERSION: \"{}\"", env!("CARGO_PKG_VERSION"));
        assert!(project.contains(&wanted), "{wanted}");
    }
}
