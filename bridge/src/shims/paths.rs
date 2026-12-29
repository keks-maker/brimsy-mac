//! Die Ordner, wie `upstream/app/src/paths.rs`, unter `BRIMSY_HOME`.

use std::path::PathBuf;

pub fn data_dir() -> PathBuf {
    crate::link::data_dir()
}

pub fn lyrics_cache_dir() -> PathBuf {
    data_dir().join("lyrics")
}

/// Kopierte Bilder liegen im Cache, nicht bei den Daten (mit `BRIMSY_HOME`
/// darunter, damit Prüfungen nichts Echtes anfassen).
pub fn clip_images_dir() -> PathBuf {
    // In Prüfungen ändern parallele Tests `BRIMSY_HOME`: je Test gilt der
    // Ordner vom ersten Fragen.
    #[cfg(test)]
    {
        thread_local!(static FIRST: std::cell::OnceCell<PathBuf> = const { std::cell::OnceCell::new() });
        FIRST.with(|first| first.get_or_init(clips_now).clone())
    }
    #[cfg(not(test))]
    clips_now()
}

fn clips_now() -> PathBuf {
    match std::env::var_os("BRIMSY_HOME").filter(|v| !v.is_empty()) {
        Some(home) => PathBuf::from(home).join("cache/clips"),
        None => PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join("Library/Caches/Brimsy/clips"),
    }
}
