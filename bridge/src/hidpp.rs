//! HID++ über Bluetooth LE (Logitech): dieselben Berichte wie in
//! `core::devices::hidpp`, nur ohne Report-ID und Geräteindex (18 Byte).
//! Anfragen baut und Antworten liest `core`; hier wird nur gekürzt oder
//! `11 FF` vorangestellt. Nur lesende Abfragen: Root getFeature und Status.

use notchi_core::devices::hidpp::{self, Reply};

/// Die Länge eines Berichts auf dem Bluetooth-Merkmal.
pub const BLE_LEN: usize = 18;
/// Der Geräteindex, den die Funkstrecke weglässt.
const DEV: u8 = 0xFF;

#[repr(C)]
#[derive(Debug, PartialEq)]
pub struct HidppReport {
    /// 0 fremd, 1 Antwort auf die offene Anfrage, 2 Meldung, 3 Fehler darauf.
    pub kind: u8,
    pub index: u8,
    pub params: [u8; 3],
}

/// `sw` (1 bis 15) ersetzt die Software-ID von `core`: so erkennt man, zu
/// welcher Runde eine Antwort gehört.
fn ble(r: [u8; 7], sw: u8) -> [u8; BLE_LEN] {
    let mut out = [0; BLE_LEN];
    out[..5].copy_from_slice(&r[2..]);
    out[1] = (out[1] & 0xF0) | (sw & 0x0F);
    out
}

/// "Unter welchem Index liegt `feature`?"
pub fn find(feature: u16, sw: u8) -> [u8; BLE_LEN] {
    ble(hidpp::get_feature(DEV, feature), sw)
}

/// Die Frage nach dem Stand, für 0x1004 oder 0x1000.
pub fn status(feature: u16, index: u8, sw: u8) -> [u8; BLE_LEN] {
    let func = if feature == hidpp::F_UNIFIED { hidpp::FN_UNIFIED_STATUS } else { hidpp::FN_STATUS };
    ble(hidpp::request(DEV, index, func, &[]), sw)
}

pub fn read(data: &[u8], asked: Option<&[u8]>) -> HidppReport {
    let mut full = vec![hidpp::LONG, DEV];
    full.extend_from_slice(data);
    let ours = asked.is_some_and(|a| a.len() >= 2 && hidpp::is_reply_to(&[hidpp::SHORT, DEV, a[0], a[1], 0, 0, 0], &full));
    // `core` kennt als Antwort nur seine eigene Software-ID.
    if ours && full.len() > 3 {
        full[3] = (full[3] & 0xF0) | hidpp::SW_ID;
    }
    let (kind, index, params) = match hidpp::parse(&full) {
        Reply::Answer { feat_index, params, .. } if ours => (1, feat_index, params),
        Reply::Event { feat_index, params, .. } => (2, feat_index, params),
        Reply::Error { .. } if ours => (3, 0, &[][..]),
        _ => (0, 0, &[][..]),
    };
    let mut out = HidppReport { kind, index, params: [0; 3] };
    for (slot, p) in out.params.iter_mut().zip(params) {
        *slot = *p;
    }
    out
}

/// Nur der Ladezustand: 1 lädt, 0 nicht (auch voll), -1 unbekannt. Der
/// Prozentwert bleibt weg: beim Laden und bei "voll" meldet das Gerät 0.
pub fn charging(feature: u16, params: &[u8]) -> i32 {
    let battery = match feature {
        hidpp::F_UNIFIED => hidpp::unified(params),
        hidpp::F_BATTERY_STATUS => hidpp::status(params),
        _ => None,
    };
    battery.and_then(|b| b.charging).map_or(-1, i32::from)
}

/// # Safety
/// `out` hat Platz für 18 Byte.
#[no_mangle]
pub unsafe extern "C" fn brimsy_hidpp_find(feature: u16, sw: u8, out: *mut u8) {
    // SAFETY: laut Vertrag 18 Plätze.
    unsafe { std::ptr::copy_nonoverlapping(find(feature, sw).as_ptr(), out, BLE_LEN) };
}

/// # Safety
/// `out` hat Platz für 18 Byte.
#[no_mangle]
pub unsafe extern "C" fn brimsy_hidpp_status(feature: u16, index: u8, sw: u8, out: *mut u8) {
    // SAFETY: laut Vertrag 18 Plätze.
    unsafe { std::ptr::copy_nonoverlapping(status(feature, index, sw).as_ptr(), out, BLE_LEN) };
}

/// # Safety
/// `data` hat `len` Byte; `asked` ist null oder eine Anfrage mit 18 Byte.
#[no_mangle]
pub unsafe extern "C" fn brimsy_hidpp_read(data: *const u8, len: usize, asked: *const u8) -> HidppReport {
    // SAFETY: laut Vertrag.
    let data = if data.is_null() { &[][..] } else { unsafe { std::slice::from_raw_parts(data, len) } };
    // SAFETY: laut Vertrag.
    let asked = (!asked.is_null()).then(|| unsafe { std::slice::from_raw_parts(asked, BLE_LEN) });
    read(data, asked)
}

/// # Safety
/// `params` hat drei Byte.
#[no_mangle]
pub unsafe extern "C" fn brimsy_hidpp_charging(feature: u16, params: *const u8) -> i32 {
    // SAFETY: laut Vertrag drei Byte.
    charging(feature, unsafe { std::slice::from_raw_parts(params, 3) })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(head: &[u8]) -> Vec<u8> {
        let mut v = head.to_vec();
        v.resize(BLE_LEN, 0);
        v
    }

    #[test]
    fn requests_as_measured() {
        assert_eq!(find(0x1004, 0x0A).to_vec(), bytes(&[0x00, 0x0A, 0x10, 0x04]));
        assert_eq!(find(0x1000, 0x0A).to_vec(), bytes(&[0x00, 0x0A, 0x10, 0x00]));
        assert_eq!(status(0x1000, 7, 0x0A).to_vec(), bytes(&[0x07, 0x0A]));
        assert_eq!(status(0x1004, 6, 0x0A).to_vec(), bytes(&[0x06, 0x1A]));
    }

    #[test]
    fn measured_answers_and_events() {
        let asked = find(0x1000, 0x0A);
        let r = read(&bytes(&[0x00, 0x0A, 0x07, 0x00, 0x01]), Some(&asked));
        assert_eq!((r.kind, r.params[0]), (1, 7));
        let asked = status(0x1000, 7, 0x0A);
        let full = read(&bytes(&[0x07, 0x0A, 0x00, 0x00, 0x03]), Some(&asked));
        assert_eq!((full.kind, full.index, charging(0x1000, &full.params)), (1, 7, 0));
        let plugged = read(&bytes(&[0x07, 0x00, 0x00, 0x00, 0x01]), None);
        assert_eq!((plugged.kind, plugged.index, charging(0x1000, &plugged.params)), (2, 7, 1));
        let pulled = read(&bytes(&[0x07, 0x00, 0x64, 0x32, 0x00]), None);
        assert_eq!(charging(0x1000, &pulled.params), 0);
    }

    #[test]
    fn only_the_answer_of_this_round_counts() {
        let asked = find(0x1000, 0x0B);
        assert_eq!(asked[1], 0x0B);
        assert_eq!(read(&bytes(&[0x00, 0x0A, 0x07]), Some(&asked)).kind, 0);
        let r = read(&bytes(&[0x00, 0x0B, 0x07]), Some(&asked));
        assert_eq!((r.kind, r.params[0]), (1, 7));
        assert_eq!(read(&bytes(&[0xFF, 0x00, 0x0B, 0x02]), Some(&asked)).kind, 3);
    }

    #[test]
    fn errors_and_foreign_reports() {
        let asked = find(0x1004, 0x0A);
        assert_eq!(read(&bytes(&[0xFF, 0x00, 0x0A, 0x02]), Some(&asked)).kind, 3);
        // Antwort an ein anderes Programm, Fehler zu dessen Frage, zu kurz.
        assert_eq!(read(&bytes(&[0x00, 0x03, 0x07]), Some(&asked)).kind, 0);
        assert_eq!(read(&bytes(&[0xFF, 0x09, 0x23, 0x02]), Some(&asked)).kind, 0);
        assert_eq!(read(&[0x07], Some(&asked)).kind, 0);
        assert_eq!(read(&bytes(&[0x00, 0x0A, 0x07]), None).kind, 0);
        // Fremde Meldungen kommen als Meldung mit ihrem Index, der nie passt.
        assert_eq!(read(&bytes(&[0x0F, 0x00, 0, 0, 0, 0, 0, 4]), None).index, 15);
        assert_eq!(charging(0x1000, &[0, 0, 9]), -1);
        assert_eq!(charging(0x2222, &[0, 0, 1]), -1);
    }
}
