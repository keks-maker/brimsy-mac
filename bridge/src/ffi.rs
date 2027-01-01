//! Die C-ABI; die Köpfe dazu stehen in `include/brimsy.h`.

use crate::engine::{Engine, Frame};
use crate::gfx::{DrawCmd, Measure, PathSeg};
use notchi_core::geom::Point;
use notchi_core::settings::{MascotKind, MascotTint};
use std::ffi::{c_char, c_void, CStr, CString};

type WakeFn = extern "C" fn(*mut c_void);

#[repr(C)]
pub struct DrawList {
    pub cmds: *const DrawCmd,
    pub n_cmds: usize,
    pub segs: *const PathSeg,
    pub n_segs: usize,
    pub text: *const u8,
    pub n_text: usize,
}

/// # Safety
/// `s` ist null oder ein gültiger C-String.
unsafe fn str_of<'a>(s: *const c_char) -> &'a str {
    if s.is_null() {
        return "";
    }
    // SAFETY: laut Vertrag ein C-String.
    unsafe { CStr::from_ptr(s) }.to_str().unwrap_or("")
}

/// `Brimsy --helper …`. Gibt den Exitcode zurück, oder -1: die App starten.
///
/// # Safety
/// `argv` hat `argc` gültige C-Strings.
#[no_mangle]
pub unsafe extern "C" fn brimsy_helper(argc: i32, argv: *const *const c_char) -> i32 {
    let args: Vec<String> = (1..argc.max(0) as usize)
        // SAFETY: laut Vertrag `argc` Einträge.
        .map(|i| unsafe { str_of(*argv.add(i)) }.to_string())
        .collect();
    crate::helper::run(&args).unwrap_or(-1)
}

struct Waker(WakeFn, usize);

/// # Safety
/// Die Zeiger gelten, `wake` und `measure` dürfen mit `ctx` gerufen werden
/// (`wake` von jedem Thread).
#[no_mangle]
pub unsafe extern "C" fn brimsy_new(
    exe: *const c_char,
    lang: *const c_char,
    twelve_hours: bool,
    now: f64,
    wake: WakeFn,
    measure: Measure,
    ctx: *mut c_void,
) -> *mut Engine {
    crate::clock::set(now, 0.0);
    crate::winfmt::set_twelve_hours(twelve_hours);
    let waker = Waker(wake, ctx as usize);
    let wake: crate::engine::Wake = std::sync::Arc::new(move || {
        let w = &waker;
        (w.0)(w.1 as *mut c_void);
    });
    // SAFETY: laut Vertrag C-Strings.
    let mut engine = Engine::new(unsafe { str_of(exe) }.to_string(), unsafe { str_of(lang) }, wake);
    for c in &mut engine.canvas {
        c.measure_fn = Some((measure, ctx as usize));
    }
    Box::into_raw(Box::new(engine))
}

/// # Safety
/// `e` kommt aus `brimsy_new`; `snipping` darf auf dessen Thread gerufen werden.
#[no_mangle]
pub unsafe extern "C" fn brimsy_set_snip(e: *mut Engine, snipping: extern "C" fn() -> bool) {
    // SAFETY: laut Vertrag ein gültiger, nur hier benutzter Zeiger.
    if let Some(e) = unsafe { e.as_mut() } {
        e.snipping = Some(Box::new(move || snipping()));
    }
}

macro_rules! engine {
    ($e:ident) => {
        // SAFETY: `e` kommt aus `brimsy_new` und wird nur von einem Thread
        // benutzt.
        unsafe { &mut *$e }
    };
}

/// Wie die Kalender abgerufen und verschlüsselt werden (`services/hooks.rs`);
/// beide werden auf einem eigenen Thread gerufen.
#[no_mangle]
pub extern "C" fn brimsy_set_calendar_hooks(fetch: crate::services::hooks::FetchFn, crypt: crate::services::hooks::CryptFn) {
    crate::services::hooks::set(fetch, crypt);
}

/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_calendars_start(e: *mut Engine) {
    engine!(e).start_calendars();
}

/// 0 eingetragen, 1 keine Adresse, 2 nicht https, 3 schon da, 4 voll, 5 ohne
/// Schlüssel aus dem Schlüsselbund.
///
/// # Safety
/// `e` kommt aus `brimsy_new`, `address` zeigt auf `len` Byte.
#[no_mangle]
pub unsafe extern "C" fn brimsy_calendar_add(e: *mut Engine, address: *const u8, len: usize) -> i32 {
    let bytes = if address.is_null() { &[][..] } else { unsafe { std::slice::from_raw_parts(address, len) } };
    engine!(e).add_calendar(&String::from_utf8_lossy(bytes))
}

/// Ab jetzt auf die Helfer hören; `false`: es läuft schon ein Brimsy.
///
/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_listen(e: *mut Engine) -> bool {
    engine!(e).listen().is_ok()
}

/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_frame(e: *mut Engine, now: f64, wall: f64, idle: f64) -> Frame {
    engine!(e).frame(now, wall, idle)
}

/// Die Befehle der Fläche `i` (0 Leiste, 1 Aufklappteil, 2 Vorschau), gültig
/// bis zum nächsten Aufruf.
///
/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_draw_list(e: *mut Engine, i: u32) -> DrawList {
    let c = &engine!(e).canvas[(i as usize).min(1)];
    DrawList {
        cmds: c.cmds.as_ptr(),
        n_cmds: c.cmds.len(),
        segs: c.segs.as_ptr(),
        n_segs: c.segs.len(),
        text: c.text.as_ptr(),
        n_text: c.text.len(),
    }
}

/// Der nächste Wert eines Zählers, wie im Original (1, 5, 10 statt 1, 6, 11).
#[no_mangle]
pub extern "C" fn brimsy_step_value(value: u32, up: bool, min: u32, max: u32, step: u32) -> u32 {
    notchi_core::settings_layout::step_value(value, up, (min, max, step))
}

/// Breite der hohlen Schultern zu diesem unteren Radius.
#[no_mangle]
pub extern "C" fn brimsy_shoulder(radius: f32) -> f32 {
    crate::island::shoulder_for(radius)
}

/// Die Form eines Körpers `w`×`h` als Pfad (Ursprung oben links, die linke
/// Schulter beginnt bei x = 0) nach `out`; liefert die Zahl der Stücke.
///
/// # Safety
/// `out` hat Platz für `cap` Stücke.
#[no_mangle]
pub unsafe extern "C" fn brimsy_outline(w: f32, h: f32, radius: f32, out: *mut PathSeg, cap: usize) -> usize {
    let segs = crate::engine::outline_segs(w, h, radius);
    let n = segs.len().min(cap);
    std::ptr::copy_nonoverlapping(segs.as_ptr(), out, n);
    n
}

/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_set_max_width(e: *mut Engine, w: f32) {
    engine!(e).set_max_width(w);
}

/// Zeiger: 0 bewegt, 1 weg, 2 gedrückt, 3 losgelassen, 4 gedrückt als
/// zweiter Klick eines Doppelklicks, 6 Rechtsklick, 7
/// Zusatztasten (x Umschalt, y Befehl) für den nächsten Klick. Bei 6 `false`,
/// wenn dort kein Knopf ist.
///
/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_pointer(e: *mut Engine, event: u32, x: f32, y: f32) -> bool {
    let e = engine!(e);
    let p = Point::new(x, y);
    match event {
        0 => e.pointer_move(Some(p)),
        1 => e.pointer_move(None),
        2 => e.pointer_down(p),
        3 => e.pointer_up(p),
        4 => e.double_down(p),
        6 => return e.right_click(p),
        7 => e.modifiers(x != 0.0, y != 0.0),
        8 => return e.pointer_check(p),
        9 => e.screen_pointer(p),
        _ => {}
    }
    true
}

/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_swipe(e: *mut Engine, forward: bool) {
    engine!(e).swipe(forward);
}

/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_input_activity(e: *mut Engine) {
    engine!(e).input_activity();
}

/// # Safety
/// `e` kommt aus `brimsy_new`, `json` ist ein C-String.
#[no_mangle]
pub unsafe extern "C" fn brimsy_command(e: *mut Engine, json: *const c_char) {
    // SAFETY: laut Vertrag.
    if let Ok(v) = serde_json::from_str(unsafe { str_of(json) }) {
        engine!(e).command(&v);
    }
}

/// Zustand für die Einstellungen; mit `brimsy_string_free` freigeben.
///
/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_state(e: *mut Engine) -> *mut c_char {
    CString::new(engine!(e).state_json()).unwrap_or_default().into_raw()
}

/// Was gerade zu sehen ist, für den Selbsttest; freigeben wie `brimsy_state`.
///
/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_probe(e: *mut Engine) -> *mut c_char {
    CString::new(engine!(e).probe_json()).unwrap_or_default().into_raw()
}

/// # Safety
/// `s` kommt aus `brimsy_state`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_string_free(s: *mut c_char) {
    if !s.is_null() {
        // SAFETY: laut Vertrag aus `into_raw`.
        drop(unsafe { CString::from_raw(s) });
    }
}

/// Ein Bild der Befehlsliste `i`: BGRA, vormultipliziert; gültig bis zum
/// nächsten Aufruf.
///
/// # Safety
/// `e` kommt aus `brimsy_new`; die Zeiger für die Ausgaben sind gültig.
#[no_mangle]
pub unsafe extern "C" fn brimsy_image(e: *mut Engine, i: u32, n: u32, id: *mut u64, w: *mut u32, h: *mut u32) -> *const u8 {
    let c = &engine!(e).canvas[(i as usize).min(1)];
    let Some(img) = c.images.get(n as usize) else { return std::ptr::null() };
    // SAFETY: laut Vertrag.
    unsafe {
        *id = img.id;
        *w = img.width;
        *h = img.height;
    }
    img.pixels.as_ptr()
}

/// Ein Bild vom Mac (`art` oder `thumb`), BGRA, vormultipliziert.
///
/// # Safety
/// `e` kommt aus `brimsy_new`, die Namen sind C-Strings, `pixels` hat
/// `w * h * 4` Bytes.
#[no_mangle]
pub unsafe extern "C" fn brimsy_put_image(e: *mut Engine, kind: *const c_char, key: *const c_char, w: u32, h: u32, pixels: *const u8) {
    if pixels.is_null() || w == 0 || h == 0 || w > 4096 || h > 4096 {
        return;
    }
    // SAFETY: laut Vertrag.
    let (kind, key, data) =
        unsafe { (str_of(kind), str_of(key), std::slice::from_raw_parts(pixels, (w * h * 4) as usize).to_vec()) };
    engine!(e).put_image(kind, key, w, h, data);
}

/// Der Inhalt der Einstellungsdatei; mit `brimsy_string_free` freigeben.
///
/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_settings_export(e: *mut Engine) -> *mut c_char {
    CString::new(engine!(e).settings_export()).unwrap_or_default().into_raw()
}

/// Lädt eine gewählte Einstellungsdatei. Zurück: was daraus wurde ("loaded",
/// "not_ours", …); mit `brimsy_string_free` freigeben.
///
/// # Safety
/// `e` kommt aus `brimsy_new`, `bytes` hat `len` Bytes.
#[no_mangle]
pub unsafe extern "C" fn brimsy_settings_import(e: *mut Engine, bytes: *const u8, len: usize) -> *mut c_char {
    let data: &[u8] = if bytes.is_null() {
        &[]
    } else {
        // SAFETY: laut Vertrag.
        unsafe { std::slice::from_raw_parts(bytes, len) }
    };
    CString::new(engine!(e).settings_import(data)).unwrap_or_default().into_raw()
}

/// Die Aufträge an die Oberfläche (JSON-Liste); mit `brimsy_string_free`
/// freigeben.
///
/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_requests(e: *mut Engine) -> *mut c_char {
    CString::new(engine!(e).take_requests()).unwrap_or_default().into_raw()
}

/// # Safety
/// `e` kommt aus `brimsy_new`.
#[no_mangle]
pub unsafe extern "C" fn brimsy_set_screen(e: *mut Engine, w: f32, h: f32, scale: f32) {
    engine!(e).set_screen(w, h, scale);
}

/// Eine Figur auf Fläche 2.
///
/// # Safety
/// `e` kommt aus `brimsy_new`; die Namen sind C-Strings wie in den Einstellungen.
#[no_mangle]
pub unsafe extern "C" fn brimsy_preview(e: *mut Engine, kind: *const c_char, tint: *const c_char, state: u32, t: f64) {
    // SAFETY: laut Vertrag.
    let (kind, tint) = unsafe { (str_of(kind), str_of(tint)) };
    if let Some(style) = kind.strip_prefix("battery:") {
        let style = serde_json::from_value(style.into()).unwrap_or_default();
        return engine!(e).preview_battery(style);
    }
    if let Some(what) = kind.strip_prefix("look:") {
        return engine!(e).preview_look(what);
    }
    let kind: MascotKind = serde_json::from_value(kind.into()).unwrap_or_default();
    let tint: MascotTint = serde_json::from_value(tint.into()).unwrap_or_default();
    engine!(e).preview(kind, tint, state, t);
}

/// Die Schleife des Equalizers für die eigene Ebene (`equalizer_loop`): füllt
/// bis zu `cap` Werte und gibt ihre Zahl.
///
/// # Safety
/// `out` hat Platz für `cap` Werte.
#[no_mangle]
pub unsafe extern "C" fn brimsy_equalizer(out: *mut f32, cap: usize) -> usize {
    let all = crate::engine::equalizer_loop();
    if !out.is_null() {
        // SAFETY: laut Vertrag `cap` Plätze.
        unsafe { std::ptr::copy_nonoverlapping(all.as_ptr(), out, all.len().min(cap)) };
    }
    all.len()
}

/// Siehe `engine::follow::stay_at`.
///
/// # Safety
/// `json` ist eine nullterminierte Zeichenkette.
#[no_mangle]
pub unsafe extern "C" fn brimsy_follow_stay(json: *const c_char) -> i32 {
    serde_json::from_str(unsafe { str_of(json) }).map_or(-1, |v| crate::engine::follow::stay_at(&v))
}
