//! Wie `upstream/app/src/services/seal.rs`, aber statt DPAPI mit einem
//! Schlüssel aus dem Schlüsselbund (Swift, `CalendarSeal`).

#[cfg(not(test))]
pub fn seal(plain: &[u8]) -> Option<Vec<u8>> {
    super::hooks::crypt(plain, true)
}

#[cfg(not(test))]
pub fn unseal(shut: &[u8]) -> Option<Vec<u8>> {
    super::hooks::crypt(shut, false)
}

/// Die Prüfungen rühren keinen Schlüsselbund an; der Klartext ist nur
/// unkenntlich.
#[cfg(test)]
pub fn seal(plain: &[u8]) -> Option<Vec<u8>> {
    Some(b"test".iter().copied().chain(plain.iter().map(|b| b ^ 0x5a)).collect())
}

#[cfg(test)]
pub fn unseal(shut: &[u8]) -> Option<Vec<u8>> {
    shut.strip_prefix(b"test").map(|rest| rest.iter().map(|b| b ^ 0x5a).collect())
}
