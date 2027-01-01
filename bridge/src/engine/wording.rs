//! Deutsch, das der Mac anders sagt als die Vorlage: dort ist die Notch
//! männlich. `upstream/` bleibt unberührt; ersetzt wird beim Zeichnen.

use notchi_core::i18n::{self, Lang, Text};

/// Spanisch und Englisch wie in der Vorlage, dazu der deutsche Wortlaut hier.
const GERMAN: [(&str, &str, &str); 4] = [
    (
        "Encienda los que quiera: el notch le avisa cuando acaban o le necesitan.",
        "Switch on the ones you want: the notch tells you when they are done or need you.",
        "Schalten Sie ein, wen Sie möchten: Die Notch meldet, wenn sie fertig sind oder Sie brauchen.",
    ),
    (
        "Así el notch ya está ahí al iniciar sesión. Se cambia en Configuración.",
        "Then the notch is there as soon as you sign in. You can change it in Settings.",
        "Dann ist die Notch gleich nach der Anmeldung da. Ändern können Sie es in den Einstellungen.",
    ),
    ("Puede abrir el Inicio del notch.", "It can open Start in the notch.", "Sie kann Start in der Notch öffnen."),
    (
        "Cuánto tapa el notch lo que tiene detrás.",
        "How much the notch covers what is behind it.",
        "Wie stark die Notch verdeckt, was dahinter liegt.",
    ),
];

/// Für die Zeichenfläche: Wortlaut der Vorlage und was stattdessen dasteht.
pub(super) fn swaps() -> Vec<(&'static str, String)> {
    if i18n::lang() != Lang::De {
        return Vec::new();
    }
    GERMAN.iter().map(|&(es, en, de)| (i18n::tr(es, en), de.to_string())).collect()
}

/// Für Texte, die als Daten an die App gehen (Regler).
pub(super) fn said(text: Text) -> &'static str {
    let ours = GERMAN.iter().find(|row| row.1 == text.en);
    match ours {
        Some(row) if i18n::lang() == Lang::De => row.2,
        _ => text.get(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Ändert die Vorlage einen dieser Sätze, griffe der Ersatz ins Leere.
    #[test]
    fn every_replaced_sentence_still_exists_upstream() {
        for (es, en, de) in GERMAN {
            let found = i18n::table(Lang::De).iter().any(|row| row.0 == es && row.1 == en && row.2 != de);
            assert!(found, "nicht mehr in der Vorlage: {en}");
        }
    }
}
