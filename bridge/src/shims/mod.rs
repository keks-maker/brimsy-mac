//! Die Teile von `upstream/app`, an denen die eingebundenen Dateien hängen.

mod copied;
pub use copied::{pc, shell};

pub mod clock;
pub mod winfmt;
pub mod services;
pub mod paths;

pub mod events {
    use notchi_core::agent_hooks::Helper;
    use notchi_core::lrc::Lyrics;
    use notchi_core::usage::Usage;

    #[derive(Debug)]
    pub enum AppEvent {
        AgentUsage(Vec<(Helper, Usage)>),
        SessionContext(Vec<(u64, notchi_core::usage::Context)>),
        /// Titel von Sitzungen; nur im Speicher.
        SessionNames(Vec<(notchi_core::agent::Who, u64, String)>),
        /// Sitzung, heute, in fünf Stunden.
        SessionTokens(u64, u64, u64),
        Lyrics { track_key: String, result: LyricsResult },
        /// Das Zip der Ablage ist fertig; ohne Pfad ist es misslungen.
        Zip { name: String, path: Option<std::path::PathBuf> },
        /// Nur für die Prüfungen der eingebundenen Dateien.
        #[cfg(test)]
        Media(Option<crate::state::MediaSession>),
    }

    /// Lo que el servicio de letras encontró.
    #[derive(Clone, Debug)]
    pub enum LyricsResult {
        Found { lyrics: Lyrics, source: String },
        Instrumental,
        NotFound,
        Error(String),
    }

    /// Wohin Hintergrund-Threads ihre Ergebnisse legen.
    #[derive(Clone)]
    pub struct EventSink(pub std::sync::Arc<dyn Fn(AppEvent) + Send + Sync>);

    impl EventSink {
        pub fn send(&self, e: AppEvent) {
            (self.0)(e)
        }
    }
}

/// Zum Fenster einer Sitzung führt auf dem Mac noch nichts (Etappe 3): die
/// Seite zeigt den Knopf dann nicht.
pub mod agent_doors {
    #[derive(Debug, Default)]
    pub struct Doors;

    impl Doors {
        pub fn lead_from(&self, _who: notchi_core::agent::Who, _seat: Option<u64>) -> bool {
            false
        }
    }
}

/// Aus `app.rs`.
pub mod app {
    /// Crecimiento del notch cerrado (ancho, alto, radio) con el puntero encima.
    pub const HOVER_LIFT: (f32, f32, f32) = (12.0, 4.0, 2.0);
}

/// Nur der Name einer Figur, für die Seite der Tour.
pub mod settings_window {
    use notchi_core::settings::MascotKind;

    pub fn kind_name(kind: MascotKind) -> &'static str {
        match kind {
            MascotKind::Bolitas => "Bolitas",
            MascotKind::Michi => "Michi",
            MascotKind::Pixel => "Pixel",
            MascotKind::Buh => "Boo",
            MascotKind::Kero => "Kero",
            MascotKind::Ollie => "Ollie",
            MascotKind::Nimbi => "Nimbi",
            MascotKind::Puas => "Spike",
            MascotKind::Pinza => "Pinchy",
            MascotKind::Bibi => "Bibi",
        }
    }
}

pub mod agent_link {
    pub use crate::link::folder;
}

#[cfg(test)]
pub mod sim {
    /// Nur das Medien-Ereignis, das die Tests der Vorlage brauchen.
    pub fn parse(json: &str) -> Option<crate::events::AppEvent> {
        let v: serde_json::Value = serde_json::from_str(json).ok()?;
        let m = v.get("media")?;
        let title = m["title"].as_str()?.to_string();
        let art = match m["art"].as_str() {
            Some("wide") => Some(crate::gfx::ImageData::new(16, 9, vec![0; 16 * 9 * 4])),
            Some("square") => Some(crate::gfx::ImageData::new(4, 4, vec![0; 64])),
            _ => None,
        };
        Some(crate::events::AppEvent::Media(Some(crate::state::MediaSession {
            track_key: crate::state::MediaSession::make_track_key(&title, "", ""),
            app_id: "test".into(),
            app_name: "Test".into(),
            title,
            artist: String::new(),
            album: String::new(),
            art,
            art_color: None,
            timeline: notchi_core::timeline::Timeline {
                position_s: 0.0,
                duration_s: m["duration"].as_f64().unwrap_or(0.0),
                sampled_at: 0.0,
                playing: true,
                rate: 1.0,
            },
            can_prev: true,
            can_next: true,
            can_play_pause: true,
            can_seek: true,
            reported_video: m["video"].as_bool().unwrap_or(false),
            untitled: false,
            video_pending: false,
        })))
    }
}
