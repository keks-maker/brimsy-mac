//! Die Notch, die auf den Bildschirm des Benutzers nachkommt. Wann das fällig
//! ist, entscheidet `notchi_core::follow`; wo der Benutzer ist, weiß nur Swift.
//! Hier: ob sie jetzt fort darf, und der Wechsel selbst (`app/follow.rs` der
//! Vorlage): sie geht oben ganz hinaus und kommt auf dem anderen herein.

use super::Engine;
use crate::clock;
use crate::island::Geom;
use notchi_core::follow::{Follow, Free, Screen, Step, DWELL_S};
use serde_json::{json, Value};

/// Was von der Form noch bleibt, wenn sie als fort gilt.
const GONE: f32 = 1.5;

#[derive(Default)]
pub(super) struct Following {
    wish: Follow,
    /// Sie geht gerade hinaus, zu diesem Bildschirm.
    leaving: Option<Screen>,
    /// Das letzte Bild zeigte nichts mehr: das Fenster darf umziehen.
    blank: bool,
    /// Der Umzug ist verlangt.
    asked: bool,
    /// Der Inhalt geht mit der Unterkante, bis alles ruht.
    pub sliding: bool,
    /// Die Meldung, dass es jetzt ginge, ist unterwegs.
    called: bool,
}

fn screen_of(v: &Value) -> Option<Screen> {
    let n = |i: usize| v[i].as_i64().map(|n| n as i32);
    Some((n(0)?, n(1)?, n(2)?, n(3)?))
}

/// Auf welchem der angeschlossenen Bildschirme sie beim Start oder nach
/// einer Änderung bleibt (`follow::stay`); -1 ohne Bildschirm. `v`:
/// `{"here": Kennung, "wanted": Lage, "screens": [{"id", "rect", "main"}]}`.
pub(crate) fn stay_at(v: &Value) -> i32 {
    let connected: Vec<(String, Screen, bool)> = v["screens"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|s| Some((s["id"].as_str()?.to_string(), screen_of(&s["rect"])?, s["main"].as_bool()?)))
        .collect();
    let here = v["here"].as_str().unwrap_or_default();
    notchi_core::follow::stay(here, screen_of(&v["wanted"]), &connected).map_or(-1, |i| i as i32)
}

impl Engine {
    /// Was an der Notch geschieht oder was sie zeigt: dann bleibt sie.
    fn notch_taken(&self) -> bool {
        self.expanded
            || self.planner_open
            || self.text_focus
            || self.hovering
            || self.input.down
            || self.peek.is_some()
            || self.hud.is_some()
            || self.st.drop_zone.is_some()
            || self.terminal.is_some()
            || self.aside.away()
            || self.locked
    }

    pub(super) fn gliding(&self) -> bool {
        self.follow.leaving.is_some()
    }

    /// `follow_see`: der Benutzer ist auf `on`, die Notch auf `here`.
    pub(super) fn follow_see(&mut self, v: &Value) {
        let (Some(on), Some(here)) = (screen_of(&v["on"]), screen_of(&v["here"])) else { return };
        if self.follow.wish.see(on, here, clock::mono()) {
            self.request(json!({ "do": "follow_wait", "s": DWELL_S }));
        }
    }

    /// `follow_step`: ob es jetzt Zeit ist. `held`: etwas, das sich nicht
    /// meldet, wenn es endet (Maustaste, Menü); `covered`: das Ziel zeigt
    /// etwas im Vollbild.
    pub(super) fn follow_step(&mut self, v: &Value) {
        self.follow.called = false;
        if self.gliding() {
            return;
        }
        let held = v["held"].as_bool().unwrap_or(false);
        let mut wish = std::mem::take(&mut self.follow.wish);
        let step = wish.step(clock::mono(), || {
            if self.notch_taken() || !self.island.settled() {
                Free::Busy
            } else if held {
                Free::NotYet
            } else {
                Free::Yes
            }
        });
        self.follow.wish = wish;
        match step {
            Step::Stay => {}
            Step::Wait(s) => self.request(json!({ "do": "follow_wait", "s": s })),
            // Unter einem Spiel oder Video wäre sie nicht zu sehen.
            Step::Go(_) if v["covered"].as_bool().unwrap_or(false) => {}
            // Im Vollbild ausgeblendet gibt es nichts hinauszuschieben.
            Step::Go(to) if self.fullscreen => self.ask_move(to),
            Step::Go(to) => {
                self.follow.leaving = Some(to);
                self.follow.sliding = true;
                self.follow.blank = false;
                self.follow.asked = false;
            }
        }
    }

    fn ask_move(&mut self, (l, t, r, b): Screen) {
        self.request(json!({ "do": "follow_move", "screen": [l, t, r, b] }));
    }

    /// `follow_moved`: das Fenster ist drüben (oder der Bildschirm fort). Die
    /// Form steht dort noch oben draußen und kommt herunter.
    pub(super) fn follow_moved(&mut self) {
        if self.follow.leaving.take().is_some() {
            self.snap_away();
        }
        // Angekommen: vielleicht ist der Benutzer schon wieder zurück.
        self.request(json!({ "do": "follow_look" }));
    }

    /// `follow_forget`: andere Bildschirme oder eine andere Wahl.
    pub(super) fn follow_forget(&mut self) {
        self.follow.wish.forget();
        self.follow.leaving = None;
    }

    fn snap_away(&mut self) {
        let g = self.target_geom();
        self.island.snap(Geom::new(g.w, 0.0, 0.0));
    }

    /// Nach jedem Schritt der Form. `true`: es braucht noch ein Bild.
    pub(super) fn follow_frame(&mut self) -> bool {
        if let Some(to) = self.follow.leaving {
            if self.notch_taken() {
                // Geöffnet oder eine Meldung: sie bleibt, wo sie ist.
                self.follow.leaving = None;
                self.request(json!({ "do": "follow_look" }));
            } else if self.follow.blank {
                if !self.follow.asked {
                    self.follow.asked = true;
                    self.ask_move(to);
                }
            } else if self.island.current().h < GONE {
                self.snap_away();
                self.follow.blank = true;
                return true;
            }
            return false;
        }
        self.follow.sliding &= !self.island.settled();
        // Fällig war sie schon und wartete, bis die Notch frei ist.
        if self.follow.wish.parked() && !self.follow.called && !self.notch_taken() && self.island.settled() {
            self.follow.called = true;
            self.request(json!({ "do": "follow_step" }));
        }
        false
    }
}
