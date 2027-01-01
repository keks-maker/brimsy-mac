//! Mehrere Player zugleich: welchen die Musikseite zeigt. Wann die Wahl des
//! Nutzers gilt, entscheidet `notchi_core::players`, wie in
//! `upstream/app/src/services/media.rs`; die Player meldet hier die Mac-App.

use super::*;
use crate::state::MediaSession;
use notchi_core::players::{Choice, Player, Players};

/// Ein Player, wie die Mac-App ihn zuletzt gemeldet hat.
struct Tracked {
    /// Wie die Sitzung des Originals: wächst mit jeder neuen.
    sid: u64,
    pid: i64,
    session: MediaSession,
}

#[derive(Default)]
pub(super) struct PlayerList {
    list: Vec<Tracked>,
    choice: Choice,
    /// Der gezeigte.
    chosen: Option<u64>,
    last_sid: u64,
    /// Der Prozess, den macOS als laufenden führt.
    elected: i64,
    /// Wessen Cover für welches Lied zuletzt verlangt wurde.
    art: Option<(i64, String)>,
}

impl PlayerList {
    /// Der Prozess, dem Befehle gelten; `None` ohne Wahlmöglichkeit.
    pub(super) fn target(&self) -> Option<i64> {
        if self.list.len() < 2 {
            return None;
        }
        self.list.iter().find(|t| Some(t.sid) == self.chosen).map(|t| t.pid)
    }

    fn players(&self) -> Vec<Player> {
        let one = |t: &Tracked| Player {
            id: t.sid,
            app: t.session.app_id.clone(),
            playing: t.session.is_playing(),
            alive: true,
        };
        self.list.iter().map(one).collect()
    }

    /// Wer gezeigt wird: der Gewählte, sonst der zuletzt gestartete, sonst wie
    /// `pick_session` des Originals.
    fn decide(&mut self, now: f64) -> Option<u64> {
        let players = self.players();
        let held = self.choice.hold(&players, now);
        let current = self.list.iter().find(|t| t.pid == self.elected).map(|t| t.sid);
        let previous = self.chosen.filter(|c| players.iter().any(|p| p.id == *c));
        self.chosen = held.or_else(|| self.choice.latest(&players)).or_else(|| pick(current, previous, &players));
        self.chosen
    }
}

/// `pick_session` aus `upstream/app/src/services/media.rs` (dort nicht
/// öffentlich): der des Systems, wenn nicht ein anderer spielt und er nicht.
fn pick(current: Option<u64>, previous: Option<u64>, players: &[Player]) -> Option<u64> {
    let playing = |id: &u64| players.iter().any(|p| p.id == *id && p.playing);
    current
        .filter(playing)
        .or_else(|| previous.filter(playing))
        .or_else(|| players.iter().find(|p| p.playing).map(|p| p.id))
        .or(current)
        .or(previous)
        .or_else(|| players.first().map(|p| p.id))
}

/// Der Name eines Players für den Tipp.
fn named(s: &MediaSession) -> String {
    let name = s.app_name.trim();
    if name.is_empty() || name == s.app_id {
        super::draw::own("anderem Player", "another player").to_string()
    } else {
        name.to_string()
    }
}

impl Engine {
    /// `{"cmd":"players","elected":pid,"players":[{"pid","new_art","session"}]}`.
    pub(super) fn on_players(&mut self, v: &Value) {
        let mut list = Vec::new();
        let mut new_art = Vec::new();
        for p in v["players"].as_array().into_iter().flatten() {
            let Some(pid) = p["pid"].as_i64() else { continue };
            let sid = match self.players.list.iter().find(|t| t.pid == pid) {
                Some(t) => t.sid,
                None => {
                    self.players.last_sid += 1;
                    self.players.last_sid
                }
            };
            if p["new_art"].as_bool().unwrap_or(false) {
                new_art.push(pid);
            }
            list.push(Tracked { sid, pid, session: super::events::parse_media(&p["session"]) });
        }
        list.sort_by_key(|t| t.sid);
        self.players.list = list;
        self.players.elected = v["elected"].as_i64().unwrap_or(0);
        self.show_player(&new_art);
    }

    /// Ohne Namen (Hilfsprozess ohne App) stünde sonst nichts oder eine
    /// Kennung im Tipp; der Ersatz folgt der Sprache.
    fn player_names(&self) -> Vec<String> {
        self.players.list.iter().map(|t| named(&t.session)).collect()
    }

    /// Nach einem Sprachwechsel.
    pub(super) fn rename_players(&mut self) {
        if !self.st.players.names.is_empty() {
            self.st.players.names = self.player_names();
        }
    }

    /// Der Klick auf das Symbol: ab jetzt der nächste.
    pub(super) fn next_player(&mut self) {
        let players = self.players.players();
        self.players.choice.next(self.players.chosen, &players);
        self.show_player(&[]);
    }

    fn show_player(&mut self, new_art: &[i64]) {
        let chosen = self.players.decide(clock::mono());
        // Mit nur einem zeigt die Mac-App, was das System meldet, wie bisher.
        if self.players.list.len() < 2 {
            self.st.players = Players::default();
            self.players.art = None;
            return;
        }
        let shown = self.players.list.iter().position(|t| Some(t.sid) == chosen).unwrap_or(0);
        let apps: Vec<String> = self.players.list.iter().map(|t| t.session.app_id.clone()).collect();
        self.st.players = Players { names: self.player_names(), apps, shown };
        let Some(t) = self.players.list.get(shown) else { return };
        let (pid, session) = (t.pid, t.session.clone());
        let art = (pid, session.track_key.clone());
        self.apply_session(Some(session));
        if new_art.contains(&pid) || self.players.art.as_ref() != Some(&art) {
            self.players.art = Some(art);
            self.request(json!({ "do": "media_art", "pid": pid }));
        }
    }
}
