//! Zum Fenster einer Sitzung (`go_to_session` der Vorlage). Welche App und
//! welches Fenster, findet Swift (`AgentWindow.swift`); hier steht, was es
//! dafür braucht. Gefragt wird nur, wenn sich daran etwas ändert, und wenn die
//! Agenten-Seite ihre Zahlen holt.

use super::Engine;
use notchi_core::agent::{talk_link, Who};
use notchi_core::agent_hooks::Helper;
use serde_json::{json, Value};

use super::seats::Seat;

/// Die App, in der ein Gespräch von Codex aufgehen darf: ein Terminal nennt
/// dieselbe Kennung, dort geht es zum Fenster (`talk_of` der Vorlage).
const CODEX_APP: &str = "com.openai.codex";

/// Woran die App eine Sitzung findet.
fn way(seat: &Seat) -> Value {
    let pane = seat.pane.as_ref().map(|p| json!({ "block": p.block, "server": p.server }));
    let link = talk_link(seat.who, &seat.talk);
    let only = (link.is_some() && seat.who == Who::Built(Helper::Codex)).then_some(CODEX_APP);
    json!({ "session": seat.session.to_string(), "chain": seat.chain, "rex": pane, "link": link, "link_app": only })
}

fn leads_somewhere(seat: &Seat) -> bool {
    !seat.chain.is_empty() || seat.pane.is_some() || talk_link(seat.who, &seat.talk).is_some()
}

impl Engine {
    /// `again`: auch wenn sich nichts geändert hat (eine App kann zu sein).
    pub(super) fn look_at_doors(&mut self, again: bool) {
        let live = || self.seats.live().filter(|x| leads_somewhere(x));
        let now = Value::Array(live().map(way).collect());
        // Die Kette beginnt mit der Shell, die den Hook startet, und ist bei
        // jedem Schritt eine andere: verglichen wird ohne sie, mit dem Programm.
        let said = live()
            .map(|x| {
                let mut one = way(x);
                one["chain"] = json!((x.proc, x.proc.is_none().then_some(&x.chain)));
                one.to_string()
            })
            .collect::<String>();
        if said == self.doors_asked && !again {
            return;
        }
        let nothing = now.as_array().is_some_and(Vec::is_empty);
        self.doors_asked = said;
        if nothing {
            self.st.doors.sessions.clear();
        } else {
            self.request(json!({ "do": "agent_doors", "sessions": now }));
        }
    }

    /// Die Antwort: von diesen Sitzungen aus gibt es ein Ziel.
    pub(super) fn set_doors(&mut self, sessions: &Value) {
        let found = sessions.as_array().map(Vec::as_slice).unwrap_or_default();
        self.st.doors.sessions = found
            .iter()
            .filter_map(|v| v.as_str()?.parse().ok())
            .filter_map(|s| Some((self.seats.of(s)?.who, s)))
            .collect();
    }

    /// Der Auftrag, das Fenster der Sitzung zu holen. `fallback`: findet sich
    /// keines, geht die Agenten-Seite auf.
    pub(super) fn ask_window(&mut self, session: u64, folder: &str, fallback: bool) -> bool {
        let Some(seat) = self.seats.of(session).filter(|s| leads_somewhere(s)) else { return false };
        let mut request = way(seat);
        request["do"] = "agent_window".into();
        request["folder"] = folder.into();
        request["fallback"] = fallback.into();
        self.request(request);
        true
    }

    /// Knopf oder Figur: zum Fenster der Sitzung, und die Notch schließt.
    pub(super) fn go_to_session(&mut self, session: u64) {
        let Some(folder) = self.seats.of(session).map(|s| s.folder.clone()) else { return };
        if !self.ask_window(session, &folder, false) {
            return self.look_at_doors(true);
        }
        self.collapse();
        // Der liegen gebliebene Zeiger öffnet sie nicht wieder.
        self.hover.force_close();
        self.release_pointer();
    }

    /// Klick auf die Figur: wie auf ihre Meldung, also mit Rex-Terminals in
    /// der Notch ihr Terminal, sonst ihr Fenster.
    pub(super) fn go_to_worker(&mut self, session: u64) {
        if self.rex && self.seats.pane_of(session).is_some() {
            return self.open_from_notice(session);
        }
        self.go_to_session(session);
    }

    /// Ob gerade genau die vorangehende Sitzung als eine Figur arbeitet.
    pub(super) fn crowd_alone(&self) -> bool {
        let Some(v) = self.st.visits.showing() else { return false };
        let Some(seat) = self.leading.and_then(|s| self.seats.of(s)) else { return false };
        // Ein eigenes Werkzeug kennt nur seine Meldung beim Namen.
        let name = self.seats.name_of(seat.who).unwrap_or_default();
        v.who.map(|g| g.who) == self.figure_who(seat.session, name)
    }

    /// Ob es von dieser Sitzung aus ein Ziel gibt.
    pub(super) fn has_door(&self, session: u64) -> bool {
        self.seats.of(session).is_some_and(|s| self.st.doors.lead_from(s.who, Some(session)))
    }
}
