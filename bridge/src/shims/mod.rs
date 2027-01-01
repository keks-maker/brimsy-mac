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
        /// Wie voll eine Sitzung nach ihrer Antwort ist.
        AgentTurn(Helper, Usage),
        SessionContext(Vec<(u64, notchi_core::usage::Context)>),
        /// Titel von Sitzungen; nur im Speicher.
        SessionNames(Vec<(notchi_core::agent::Who, u64, String)>),
        /// Sitzung, heute, in fünf Stunden.
        SessionTokens(u64, u64, u64),
        Lyrics { track_key: String, result: LyricsResult },
        /// Die eingetragenen Kalender haben sich geändert, oder wie es ihnen geht.
        Calendars,
        /// Die Termine der nächsten zwei Tage.
        Upcoming(Vec<notchi_core::appointments::Upcoming>),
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

    /// Nur für die Prüfungen der eingebundenen Dienste, die eine Senke mit
    /// Fensterkennung bauen.
    #[cfg(test)]
    pub struct SendHwnd;

    #[cfg(test)]
    impl SendHwnd {
        pub fn new(_window: windows::Win32::Foundation::HWND) -> Self {
            Self
        }
    }

    #[cfg(test)]
    impl EventSink {
        pub fn new(to: std::sync::mpsc::Sender<AppEvent>, _window: SendHwnd) -> Self {
            let to = std::sync::Mutex::new(to);
            Self(std::sync::Arc::new(move |e| {
                let _ = to.lock().map(|to| to.send(e));
            }))
        }
    }

    impl EventSink {
        pub fn send(&self, e: AppEvent) {
            (self.0)(e)
        }
    }
}

/// Von welchen Sitzungen aus es ein Ziel gibt. Ob, entscheidet die App
/// (`AgentWindow.swift`). Anders als in `upstream/app/src/agent_doors.rs` genügt
/// eine offene App des Helfers nicht: der Knopf führt nur zur eigenen Sitzung.
pub mod agent_doors {
    use notchi_core::agent::Who;

    #[derive(Debug, Default)]
    pub struct Doors {
        pub sessions: Vec<(Who, u64)>,
    }

    impl Doors {
        pub fn lead_from(&self, who: Who, seat: Option<u64>) -> bool {
            seat.is_some_and(|s| self.sessions.contains(&(who, s)))
        }
    }
}

/// Aus `addon.rs`: den Kalender-Ordner von Rusty Files gibt es auf dem Mac nicht.
pub mod addon {
    pub fn calendar_dir() -> Option<std::path::PathBuf> {
        None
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
        let artist = m["artist"].as_str().unwrap_or_default().to_string();
        Some(crate::events::AppEvent::Media(Some(crate::state::MediaSession {
            track_key: crate::state::MediaSession::make_track_key(&title, &artist, ""),
            app_id: "test".into(),
            app_name: "Test".into(),
            title,
            artist,
            album: String::new(),
            art,
            art_color: None,
            timeline: notchi_core::timeline::Timeline {
                position_s: 0.0,
                duration_s: m["duration"].as_f64().unwrap_or(0.0),
                sampled_at: 0.0,
                playing: m["playing"].as_bool().unwrap_or(false),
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
