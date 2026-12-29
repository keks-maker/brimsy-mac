//! Der Wechsel des Inhalts, wie im Original (`app.rs`): von Seite zu Seite
//! gleiten beide, sonst blendet der alte Inhalt aus, während der neue erscheint.
//! Der alte ist die Befehlsliste des letzten Bildes; so bleibt auch, was nur
//! der Mac zeigt (Sitzungskarten, Flügel), beim Gehen sichtbar.

use crate::gfx::{scale_about, Canvas, Picture};
use crate::pages::{self, PageKind};
use crate::state::Mode;
use notchi_core::geom::Point;
use notchi_core::pageslide::{is_forward, PageSlide};
use notchi_core::settings::PageToggles;
use windows::Foundation::Numerics::Matrix3x2;

const OUTGOING_FADE: f64 = 0.14;
const CONTENT_SCALE_FROM: f32 = 0.94;
const CONTENT_DROP: f32 = 6.0;
const GHOST_MIN_SCALE: f32 = 0.6;

/// Deckkraft des gehenden Inhalts `age` Sekunden nach dem Wechsel.
fn outgoing_left(age: f64) -> f32 {
    let t = ((age / OUTGOING_FADE) as f32).clamp(0.0, 1.0);
    1.0 - t * t * (3.0 - 2.0 * t)
}

/// Die Seite, von der aus das Rad die Seite wechselt.
fn wheel_page(m: &Mode) -> Option<PageKind> {
    match m {
        Mode::Open(p) => Some(*p),
        Mode::Lyrics => Some(PageKind::Music),
        _ => None,
    }
}

/// Ob es von `from` nach `to` von Seite zu Seite geht, und ob vorwärts
/// (`slide_forward` der Vorlage; von den Panels hat der Mac nur den Kalender).
fn slide_forward(from: &Mode, to: &Mode, toggles: &PageToggles) -> Option<bool> {
    let (a, b) = (wheel_page(from)?, wheel_page(to)?);
    if a == b {
        return None;
    }
    let pages = pages::enabled_pages(toggles);
    let at = |p: PageKind| pages.iter().position(|k| *k == p);
    Some(at(a).zip(at(b)).is_none_or(|(a, b)| is_forward(a, b, pages.len())))
}

/// Was ein Bild als Inhalt zeigte.
pub(super) struct Shown {
    pub mode: Mode,
    pub picture: Picture,
    /// Ab hier folgt die Kopfzeile.
    pub header_at: usize,
    pub width: f32,
    pub surface_w: f32,
}

struct Outgoing {
    shown: Shown,
    t0: f64,
    /// Wie deckend er beim Wechsel war; so ist er auch aufgenommen.
    from: f32,
}

#[derive(Default)]
pub(super) struct Transition {
    shown: Option<Shown>,
    outgoing: Option<Outgoing>,
    slide: Option<(Shown, PageSlide)>,
}

/// Was der Wechsel für die Form heißt.
#[derive(Default)]
pub(super) struct Change {
    /// Der neue Inhalt blendet ein.
    pub fade_in: bool,
    /// Derselbe Inhalt kehrt mitten im Ausblenden zurück: ab dieser Deckkraft.
    pub resume: Option<f32>,
}

impl Transition {
    /// Vor dem Bild: der Modus ist jetzt `to`. `None`: er ist derselbe.
    pub fn change(&mut self, to: &Mode, toggles: &PageToggles, now: f64, content_alpha: f32) -> Option<Change> {
        if self.shown.as_ref().is_none_or(|s| s.mode == *to) {
            return None;
        }
        let shown = self.shown.take()?;
        let key = crate::activities::content_key(to);
        let new_content = key != crate::activities::content_key(&shown.mode);
        let resume = self
            .outgoing
            .as_ref()
            .filter(|o| new_content && crate::activities::content_key(&o.shown.mode) == key)
            .map(|o| o.from * outgoing_left(now - o.t0));
        // Nur, wenn die alte schon ganz zu sehen war; halb offen wird geblendet.
        let forward = slide_forward(&shown.mode, to, toggles).filter(|_| content_alpha > 0.99);
        if let Some(forward) = forward {
            let slide = PageSlide::start(forward, now, self.slide.as_ref().map(|(_, s)| s));
            self.slide = Some((shown, slide));
        } else if new_content {
            self.slide = None;
            self.outgoing = Some(Outgoing { shown, t0: now, from: content_alpha });
        }
        Some(Change { fade_in: new_content && forward.is_none(), resume })
    }

    /// Versteckt: nichts geht und nichts kommt.
    pub fn reset(&mut self) {
        *self = Self::default();
    }

    /// Beendet, was fertig ist; ob noch Bilder nötig sind.
    pub fn moving(&mut self, now: f64) -> bool {
        if self.outgoing.as_ref().is_some_and(|o| now - o.t0 >= OUTGOING_FADE) {
            self.outgoing = None;
        }
        if self.slide.as_ref().is_some_and(|(_, s)| s.done(now)) {
            self.slide = None;
        }
        self.outgoing.is_some() || self.slide.is_some()
    }

    /// Der ausblendende Inhalt: schrumpft mit der Form, unter dem neuen.
    pub fn draw_outgoing(&self, c: &mut Canvas, width: f32, surface_w: f32, now: f64) {
        let Some(o) = &self.outgoing else { return };
        let shrink = (width / o.shown.width.max(1.0)).clamp(GHOST_MIN_SCALE, 1.0);
        let from = c.append(&o.shown.picture, o.shown.picture.len());
        let centre = shift((surface_w - o.shown.surface_w) / 2.0, 0.0);
        let at = centre * scale_about(Point::new(surface_w / 2.0, 0.0), shrink);
        c.place(from, at, outgoing_left(now - o.t0));
    }

    /// Die gehende Seite neben der neuen, die ab `page` in der Liste steht.
    /// Zwischen zwei Seiten bleibt die Kopfzeile stehen, sonst geht sie mit.
    /// Die Klickflächen liegen wie im Original schon am Ziel.
    pub fn draw_slide(&self, c: &mut Canvas, mode: &Mode, page: (usize, usize), lay_w: f32, surface_w: f32, now: f64) -> bool {
        let Some((old, s)) = &self.slide else { return false };
        let page_w = lay_w.max(old.width);
        let still_header = matches!((&old.mode, mode), (Mode::Open(_), Mode::Open(_)));
        let (start, header_at) = page;
        let end = if still_header { header_at } else { c.cmds.len() };
        c.place_range(start..end, shift(s.incoming(now) * page_w, 0.0), 1.0);
        let len = if still_header { old.header_at } else { old.picture.len() };
        let from = c.append(&old.picture, len);
        c.place(from, shift((surface_w - old.surface_w) / 2.0 + s.outgoing(now) * page_w, 0.0), 1.0);
        true
    }

    /// Der neue Inhalt ab `from` setzt sich beim Erscheinen vom Rand her.
    pub fn settle(c: &mut Canvas, from: usize, alpha: f32, surface_w: f32) {
        if alpha >= 1.0 {
            return;
        }
        let grow = scale_about(Point::new(surface_w / 2.0, 0.0), CONTENT_SCALE_FROM + (1.0 - CONTENT_SCALE_FROM) * alpha);
        c.place(from, grow * shift(0.0, -CONTENT_DROP * (1.0 - alpha)), 1.0);
    }

    pub fn keep(&mut self, shown: Shown) {
        self.shown = Some(shown);
    }
}

fn shift(x: f32, y: f32) -> Matrix3x2 {
    Matrix3x2 { M31: x, M32: y, ..Matrix3x2::IDENTITY }
}
