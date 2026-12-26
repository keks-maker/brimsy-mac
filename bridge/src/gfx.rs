//! Die Zeichenfläche: statt Direct2D entsteht eine Liste von Befehlen, die
//! Swift mit CoreGraphics ausführt. Schnittstelle wie `upstream/app/src/gfx.rs`.

use crate::icons::{parts, Icon, STROKE};
use notchi_core::geom::{Color, Point, Rect};
use notchi_core::look::{Look, CLASSIC};
use notchi_core::svgpath::{arc_to_cubics, parse, Seg};
use std::marker::PhantomData;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use windows::Foundation::Numerics::Matrix3x2;

pub mod op {
    pub const FILL_RRECT: u32 = 1;
    pub const STROKE_RRECT: u32 = 2;
    pub const FILL_CIRCLE: u32 = 3;
    pub const LINE: u32 = 4;
    pub const ARC: u32 = 5;
    pub const PATH: u32 = 6;
    pub const TEXT: u32 = 8;
    pub const CLIP: u32 = 9;
    pub const UNCLIP: u32 = 10;
    pub const TRANSFORM: u32 = 11;
    pub const IMAGE: u32 = 12;
}

pub const FILL: u32 = 1;
pub const STROKED: u32 = 2;

/// Decoded image: premultiplied BGRA, top-down rows, `width * 4` stride.
pub struct ImageData {
    pub id: u64,
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

impl std::fmt::Debug for ImageData {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "ImageData#{}({}x{})", self.id, self.width, self.height)
    }
}

pub type Image = Arc<ImageData>;

static NEXT_IMAGE_ID: AtomicU64 = AtomicU64::new(1);

impl ImageData {
    pub fn new(width: u32, height: u32, pixels: Vec<u8>) -> Image {
        debug_assert_eq!(pixels.len(), (width * height * 4) as usize);
        Arc::new(ImageData {
            id: NEXT_IMAGE_ID.fetch_add(1, Ordering::Relaxed),
            width,
            height,
            pixels,
        })
    }

    /// A saturated, reasonably bright colour from the image (for accents),
    /// falling back to the plain average for greyscale art.
    pub fn accent_color(&self) -> Color {
        let (mut best, mut best_score) = (None, 0.0f32);
        let (mut sr, mut sg, mut sb, mut n) = (0.0f32, 0.0f32, 0.0f32, 0.0f32);
        let px = (self.width * self.height) as usize;
        let step = (px / 2048).max(1);
        let mut i = 0;
        while i < px {
            let o = i * 4;
            let a = self.pixels[o + 3] as f32 / 255.0;
            if a > 0.5 {
                let b = self.pixels[o] as f32 / 255.0 / a;
                let g = self.pixels[o + 1] as f32 / 255.0 / a;
                let r = self.pixels[o + 2] as f32 / 255.0 / a;
                sr += r;
                sg += g;
                sb += b;
                n += 1.0;
                let max = r.max(g).max(b);
                let min = r.min(g).min(b);
                let sat = if max > 0.0 { (max - min) / max } else { 0.0 };
                // Prefer vivid AND bright pixels (the old score picked dark seas).
                let score = sat * max * max;
                if score > best_score {
                    best_score = score;
                    best = Some(Color::rgba(r.min(1.0), g.min(1.0), b.min(1.0), 1.0));
                }
            }
            i += step;
        }
        match best {
            Some(c) if best_score > 0.2 => c.for_island_accent(),
            _ if n > 0.0 => Color::rgba(sr / n, sg / n, sb / n, 1.0).for_island_accent(),
            _ => Color::hex(0x0A84FF),
        }
    }
}

/// The type scale. Use these instead of literal sizes; nothing below CAPTION.
pub mod ts {
    pub const CAPTION: f32 = 11.0;
    pub const FOOTNOTE: f32 = 12.0;
    pub const BODY: f32 = 13.0;
    pub const HEADLINE: f32 = 15.0;
    pub const VALUE: f32 = 18.0;
    pub const DISPLAY: f32 = 30.0;
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Weight {
    Regular,
    Medium,
    Semibold,
    Bold,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Align {
    Left,
    Center,
    Right,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TextStyle {
    pub size: f32,
    pub weight: Weight,
    pub color: Color,
    pub align: Align,
    pub tabular: bool,
    pub wrap: bool,
    /// Senkrecht mittig (Vorgabe) oder oben.
    pub vcenter: bool,
    /// Zeilenhöhe als Vielfaches der Größe (0: die der Schrift).
    pub line: f32,
}

#[allow(dead_code)]
impl TextStyle {
    pub fn new(size: f32) -> Self {
        Self { size, weight: Weight::Regular, color: notchi_core::geom::palette::TEXT, align: Align::Left, tabular: false, wrap: false, vcenter: true, line: 0.0 }
    }
    pub fn caption() -> Self {
        Self::new(ts::CAPTION)
    }
    pub fn footnote() -> Self {
        Self::new(ts::FOOTNOTE)
    }
    pub fn body() -> Self {
        Self::new(ts::BODY)
    }
    pub fn headline() -> Self {
        Self::new(ts::HEADLINE).weight(Weight::Semibold)
    }
    pub fn value() -> Self {
        Self::new(ts::VALUE).weight(Weight::Semibold)
    }
    pub fn display() -> Self {
        Self::new(ts::DISPLAY).weight(Weight::Semibold)
    }
    pub fn line_spacing(mut self, mult: f32) -> Self {
        self.line = mult;
        self
    }
    pub fn top(mut self) -> Self {
        self.vcenter = false;
        self
    }
    pub fn weight(mut self, w: Weight) -> Self {
        self.weight = w;
        self
    }
    pub fn color(mut self, c: Color) -> Self {
        self.color = c;
        self
    }
    pub fn center(mut self) -> Self {
        self.align = Align::Center;
        self
    }
    pub fn align(mut self, a: Align) -> Self {
        self.align = a;
        self
    }
    pub fn right(mut self) -> Self {
        self.align = Align::Right;
        self
    }
    pub fn tabular(mut self) -> Self {
        self.tabular = true;
        self
    }
    pub fn wrap(mut self) -> Self {
        self.wrap = true;
        self
    }
}

/// Ein Zeichenbefehl, so wie er über die C-ABI geht.
#[repr(C)]
#[derive(Clone, Copy, Default, Debug)]
pub struct DrawCmd {
    pub op: u32,
    pub flags: u32,
    pub a: [f32; 8],
    pub color: [f32; 4],
    pub color2: [f32; 4],
    pub off: u32,
    pub len: u32,
}

/// Ein Stück eines Pfads: 0 bewegen, 1 Linie, 2 quadratisch, 3 kubisch, 4 schließen.
#[repr(C)]
#[derive(Clone, Copy, Default, Debug)]
pub struct PathSeg {
    pub kind: u32,
    pub p: [f32; 6],
}

/// Misst Text: (Kontext, UTF-8, Länge, Größe, Gewicht, gleich breite Ziffern,
/// größte Breite, mehrzeilig, Breite, Höhe).
pub type Measure = extern "C" fn(*mut std::ffi::c_void, *const u8, usize, f32, u32, u32, f32, u32, *mut f32, *mut f32);

/// Der Lebenszeit-Parameter nur, weil die eingebundenen Dateien ihn nennen.
#[derive(Default)]
pub struct Canvas<'g> {
    _g: PhantomData<&'g ()>,
    pub images: Vec<Image>,
    /// Pixel je Punkt des Monitors.
    pub pixel_scale: f32,
    pub cmds: Vec<DrawCmd>,
    pub segs: Vec<PathSeg>,
    pub text: Vec<u8>,
    transform: Option<Matrix3x2>,
    alpha: Option<f32>,
    /// `None`: der klassische Look.
    pub look: Option<Look>,
    /// Der Akzent statt des Blaus.
    pub accent: Option<Color>,
    pub measure_fn: Option<(Measure, usize)>,
}

fn rgba(c: Color, alpha: f32) -> [f32; 4] {
    [c.r, c.g, c.b, c.a * alpha]
}

pub fn scale_about(p: Point, s: f32) -> Matrix3x2 {
    Matrix3x2 { M11: s, M12: 0.0, M21: 0.0, M22: s, M31: p.x * (1.0 - s), M32: p.y * (1.0 - s) }
}

impl<'g> Canvas<'g> {
    pub fn clear(&mut self) {
        self.cmds.clear();
        self.segs.clear();
        self.text.clear();
        self.images.clear();
        self.transform = None;
        self.alpha = None;
    }

    pub fn alpha(&self) -> f32 {
        self.alpha.unwrap_or(1.0)
    }

    fn push(&mut self, op: u32, a: &[f32], color: Color) -> &mut DrawCmd {
        let color = self.painted(color);
        let mut c = DrawCmd { op, color: rgba(color, self.alpha()), ..DrawCmd::default() };
        c.a[..a.len()].copy_from_slice(a);
        self.cmds.push(c);
        self.cmds.last_mut().expect("gerade angehängt")
    }

    pub fn fill_rrect(&mut self, r: Rect, radius: f32, c: Color) {
        self.push(op::FILL_RRECT, &[r.x, r.y, r.w, r.h, radius], c);
    }

    pub fn stroke_rrect(&mut self, r: Rect, radius: f32, c: Color, width: f32) {
        let r = r.inset(width / 2.0, width / 2.0);
        self.push(op::STROKE_RRECT, &[r.x, r.y, r.w, r.h, radius, width], c);
    }

    pub fn fill_circle(&mut self, p: Point, radius: f32, c: Color) {
        self.push(op::FILL_CIRCLE, &[p.x, p.y, radius], c);
    }

    pub fn scale(&self) -> f32 {
        if self.pixel_scale > 0.0 {
            self.pixel_scale
        } else {
            2.0
        }
    }

    pub fn look(&self) -> Look {
        self.look.unwrap_or(CLASSIC)
    }

    /// Wie `c` im Look und mit dem Akzent gemalt wird.
    pub fn painted(&self, c: Color) -> Color {
        self.accented(self.look().paint(c))
    }

    pub fn fill_rect(&mut self, r: Rect, c: Color) {
        self.fill_rrect(r, 0.0, c);
    }

    pub fn stroke_circle(&mut self, p: Point, radius: f32, c: Color, width: f32) {
        self.push(op::STROKE_RRECT, &[p.x - radius, p.y - radius, 2.0 * radius, 2.0 * radius, radius, width], c);
    }

    pub fn ring(&mut self, p: Point, radius: f32, width: f32, progress: f32, track: Color, fill: Color) {
        self.stroke_circle(p, radius, track, width);
        self.arc(p, radius, 0.0, progress, fill, width);
    }

    /// Ein Bild, das `r` füllt, mit runden Ecken.
    pub fn image(&mut self, img: &Image, r: Rect, radius: f32) {
        if img.width == 0 || img.height == 0 || r.w <= 0.0 || r.h <= 0.0 {
            return;
        }
        let at = self.images.len() as f32;
        self.images.push(img.clone());
        self.push(op::IMAGE, &[r.x, r.y, r.w, r.h, radius, at], Color::white(1.0));
    }

    pub fn set_text_snap(&mut self, _on: bool) -> bool {
        false
    }

    pub fn accented(&self, c: Color) -> Color {
        self.accent.map_or(c, |a| notchi_core::rusty_skin::with_accent(c, a))
    }

    /// Wo der Cursor in `s` stehen kann: je Zeichenfrenze das x.
    pub fn char_stops(&mut self, s: &str, st: &TextStyle) -> Vec<f32> {
        let mut st = *st;
        st.wrap = false;
        let mut out = vec![0.0f32];
        for (i, ch) in s.char_indices() {
            let w = self.measure(&s[..i + ch.len_utf8()], &st, 100_000.0).0;
            let prev = out[out.len() - 1];
            out.push(w.max(prev));
        }
        out
    }

    pub fn text_clusters(&mut self, s: &str, _st: &TextStyle) -> Vec<u16> {
        s.chars().map(|c| c.len_utf16() as u16).collect()
    }

    pub fn line(&mut self, a: Point, b: Point, c: Color, width: f32) {
        self.push(op::LINE, &[a.x, a.y, b.x, b.y, width], c);
    }

    /// Bogen im Uhrzeigersinn ab 12 Uhr, `start` und `sweep` in Umdrehungen.
    pub fn arc(&mut self, p: Point, radius: f32, start: f32, sweep: f32, c: Color, width: f32) {
        let sweep = sweep.clamp(0.0, 1.0);
        if sweep > 0.0005 {
            self.push(op::ARC, &[p.x, p.y, radius, start, sweep, width], c);
        }
    }

    pub fn path(&mut self, segs: &[Seg], fill: Option<Color>, stroke: Option<(Color, f32)>) {
        let off = self.segs.len() as u32;
        self.add_segs(segs, 1.0, 0.0, 0.0);
        let len = self.segs.len() as u32 - off;
        let alpha = self.alpha();
        let fill = fill.map(|f| self.painted(f));
        let stroke = stroke.map(|(c, w)| (self.painted(c), w));
        let mut cmd = DrawCmd { op: op::PATH, off, len, ..DrawCmd::default() };
        if let Some(f) = fill {
            cmd.flags |= FILL;
            cmd.color = rgba(f, alpha);
        }
        if let Some((c, w)) = stroke {
            cmd.flags |= STROKED;
            cmd.color2 = rgba(c, alpha);
            cmd.a[0] = w;
        }
        self.cmds.push(cmd);
    }

    fn add_segs(&mut self, segs: &[Seg], s: f32, ox: f32, oy: f32) {
        let x = |v: f32| ox + v * s;
        let y = |v: f32| oy + v * s;
        let mut last = (0.0, 0.0);
        let mut start = (0.0, 0.0);
        for seg in segs {
            let (kind, p): (u32, [f32; 6]) = match *seg {
                Seg::MoveTo(a, b) => {
                    last = (a, b);
                    start = last;
                    (0, [x(a), y(b), 0.0, 0.0, 0.0, 0.0])
                }
                Seg::LineTo(a, b) => {
                    last = (a, b);
                    (1, [x(a), y(b), 0.0, 0.0, 0.0, 0.0])
                }
                Seg::QuadTo(a, b, c, d) => {
                    last = (c, d);
                    (2, [x(a), y(b), x(c), y(d), 0.0, 0.0])
                }
                Seg::CubicTo(a, b, c, d, e, f) => {
                    last = (e, f);
                    (3, [x(a), y(b), x(c), y(d), x(e), y(f)])
                }
                Seg::ArcTo(rx, ry, rot, large, sweep, ex, ey) => {
                    for k in arc_to_cubics(last.0, last.1, rx, ry, rot, large, sweep, ex, ey) {
                        let p = [x(k[0]), y(k[1]), x(k[2]), y(k[3]), x(k[4]), y(k[5])];
                        self.segs.push(PathSeg { kind: 3, p });
                    }
                    last = (ex, ey);
                    continue;
                }
                Seg::Close => {
                    last = start;
                    (4, [0.0; 6])
                }
            };
            self.segs.push(PathSeg { kind, p });
        }
    }

    pub fn icon(&mut self, icon: Icon, r: Rect, color: Color) {
        let s = r.w.min(r.h) / 24.0;
        let ox = r.x + (r.w - 24.0 * s) / 2.0;
        let oy = r.y + (r.h - 24.0 * s) / 2.0;
        for part in parts(icon) {
            let Ok(segs) = parse(part.d) else { continue };
            let off = self.segs.len() as u32;
            self.add_segs(&segs, s, ox, oy);
            let len = self.segs.len() as u32 - off;
            let c = rgba(self.painted(color), self.alpha());
            let mut cmd = DrawCmd { op: op::PATH, off, len, ..DrawCmd::default() };
            if part.fill {
                cmd.flags = FILL;
                cmd.color = c;
            } else {
                cmd.flags = STROKED;
                cmd.color2 = c;
                cmd.a[0] = STROKE * s;
            }
            self.cmds.push(cmd);
        }
    }

    pub fn text(&mut self, s: &str, r: Rect, st: &TextStyle) {
        if s.is_empty() || r.w <= 0.0 || r.h <= 0.0 {
            return;
        }
        let off = self.text.len() as u32;
        self.text.extend_from_slice(s.as_bytes());
        let align = st.align as u32 as f32;
        let flags = u32::from(st.tabular) | u32::from(st.wrap) << 1 | u32::from(!st.vcenter) << 2;
        let a = [r.x, r.y, r.w, r.h, st.size, st.weight as u32 as f32, align, st.line];
        let c = self.push(op::TEXT, &a, st.color);
        c.flags = flags;
        c.off = off;
        c.len = s.len() as u32;
    }

    pub fn measure(&mut self, s: &str, st: &TextStyle, max_w: f32) -> (f32, f32) {
        let Some((f, ctx)) = self.measure_fn else {
            // Ohne Oberfläche (Tests): grob geschätzt.
            return ((s.chars().count() as f32 * st.size * 0.55).min(max_w), st.size * 1.3);
        };
        let (mut w, mut h) = (0.0, 0.0);
        f(
            ctx as *mut _,
            s.as_ptr(),
            s.len(),
            st.size,
            st.weight as u32,
            u32::from(st.tabular),
            max_w.max(1.0),
            u32::from(st.wrap),
            &mut w,
            &mut h,
        );
        (w, h)
    }

    pub fn clip(&mut self, r: Rect) {
        self.push(op::CLIP, &[r.x, r.y, r.w, r.h], Color::white(0.0));
    }

    pub fn unclip(&mut self) {
        self.push(op::UNCLIP, &[], Color::white(0.0));
    }

    pub fn save_transform(&self) -> Matrix3x2 {
        self.transform.unwrap_or(Matrix3x2::IDENTITY)
    }

    pub fn restore_transform(&mut self, m: Matrix3x2) {
        self.transform = Some(m);
        self.push(op::TRANSFORM, &[m.M11, m.M12, m.M21, m.M22, m.M31, m.M32], Color::white(0.0));
    }

    pub fn scale_about(&mut self, p: Point, s: f32) {
        let now = self.save_transform();
        self.restore_transform(scale_about(p, s) * now);
    }

    pub fn translate(&mut self, x: f32, y: f32) {
        let now = self.save_transform();
        self.restore_transform(Matrix3x2 { M31: x, M32: y, ..Matrix3x2::IDENTITY } * now);
    }

    /// Wie `with_alpha`, wenn die Fläche dabei in einer `Ui` steckt: die
    /// Deckkraft wird malgenommen.
    pub fn set_alpha_mul(&mut self, alpha: f32) -> f32 {
        let before = self.alpha();
        self.alpha = Some(before * alpha);
        before
    }

    pub fn set_alpha(&mut self, alpha: f32) {
        self.alpha = Some(alpha);
    }

    pub fn reset_alpha(&mut self, before: f32) {
        self.alpha = Some(before);
    }

    pub fn with_alpha<R>(&mut self, alpha: f32, f: impl FnOnce(&mut Self) -> R) -> R {
        let before = self.alpha;
        self.alpha = Some((before.unwrap_or(1.0) * alpha).clamp(0.0, 1.0));
        let out = f(self);
        self.alpha = before;
        out
    }
}
