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
/// Die Linie blendet von `a[1]` (unsichtbar) bis `a[2]` (voll) ein; die Füllung
/// läuft dabei von der Deckkraft `a[3]` nach `a[4]`.
pub const FADED: u32 = 4;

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

    /// The cover's own colour, for accents; `None` for a black-and-white one.
    pub fn accent_color(&self) -> Option<Color> {
        let step = ((self.width * self.height) as usize / 2048).max(1);
        notchi_core::cover::accent(self.pixels.chunks_exact(4).step_by(step).filter(|p| p[3] > 127).map(|p| {
            let a = p[3] as f32;
            (p[2] as f32 / a, p[1] as f32 / a, p[0] as f32 / a)
        }))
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

/// Ein Stück der Befehlsliste mit allem, worauf es zeigt.
pub struct Picture {
    cmds: Vec<DrawCmd>,
    segs: Vec<PathSeg>,
    text: Vec<u8>,
    images: Vec<Image>,
}

impl Picture {
    pub fn len(&self) -> usize {
        self.cmds.len()
    }
}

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
    /// Texte, die an ihrer Stelle anders heißen: für die eingebundenen
    /// Dateien, die nicht geändert werden.
    pub swaps: Vec<(&'static str, String)>,
    /// Die Windows-Taste, die die Vorlage zeichnet, als ⌘.
    pub command_key: bool,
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

    /// Die Befehle ab `from`, zum späteren Wiedergeben.
    pub fn take_picture(&self, from: usize) -> Picture {
        Picture { cmds: self.cmds[from..].to_vec(), segs: self.segs.clone(), text: self.text.clone(), images: self.images.clone() }
    }

    /// Hängt die ersten `len` Befehle von `p` an; liefert, wo sie beginnen.
    pub fn append(&mut self, p: &Picture, len: usize) -> usize {
        let from = self.cmds.len();
        let (segs, text, images) = (self.segs.len() as u32, self.text.len() as u32, self.images.len() as f32);
        self.segs.extend_from_slice(&p.segs);
        self.text.extend_from_slice(&p.text);
        self.images.extend_from_slice(&p.images);
        self.cmds.extend(p.cmds.iter().take(len).map(|c| {
            let mut c = *c;
            match c.op {
                op::PATH => c.off += segs,
                op::TEXT => c.off += text,
                op::IMAGE => c.a[5] += images,
                _ => {}
            }
            c
        }));
        from
    }

    /// Stellt die Befehle ab `from` um `by` versetzt und `alpha`-mal so deckend dar.
    pub fn place(&mut self, from: usize, by: Matrix3x2, alpha: f32) {
        self.place_range(from..self.cmds.len(), by, alpha);
    }

    pub fn place_range(&mut self, range: std::ops::Range<usize>, by: Matrix3x2, alpha: f32) {
        let set = |m: Matrix3x2| DrawCmd { op: op::TRANSFORM, a: [m.M11, m.M12, m.M21, m.M22, m.M31, m.M32, 0.0, 0.0], ..DrawCmd::default() };
        let get = |a: &[f32; 8]| Matrix3x2 { M11: a[0], M12: a[1], M21: a[2], M22: a[3], M31: a[4], M32: a[5] };
        // Was vor dem Stück und darin zuletzt galt.
        let last = |cmds: &[DrawCmd]| cmds.iter().rev().find(|c| c.op == op::TRANSFORM).map(|c| get(&c.a));
        let before = last(&self.cmds[..range.start]).unwrap_or(Matrix3x2::IDENTITY);
        let after = last(&self.cmds[range.clone()]).unwrap_or(before);
        for c in &mut self.cmds[range.clone()] {
            if c.op == op::TRANSFORM {
                *c = set(get(&c.a) * by);
            }
            c.color[3] *= alpha;
            c.color2[3] *= alpha;
        }
        self.cmds.insert(range.end, set(after));
        self.cmds.insert(range.start, set(before * by));
    }

    fn push(&mut self, op: u32, a: &[f32], color: Color) -> &mut DrawCmd {
        // Schrift behält auf hellem Grund einen lesbaren Ton.
        let color = if op == op::TEXT { self.painted_text(color) } else { self.painted(color) };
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

    /// Ein anderer Look, bis der alte zurückkommt.
    pub fn swap_look(&mut self, look: Look) -> Look {
        std::mem::replace(&mut self.look, Some(look)).unwrap_or(CLASSIC)
    }

    /// `f` malt die Farben genau wie genannt, außerhalb des Aussehens (das
    /// Gesicht von Figuren mit eigenen Farben).
    pub fn unthemed<R>(&mut self, f: impl FnOnce(&mut Self) -> R) -> R {
        let prev = self.look.replace(CLASSIC);
        let accent = self.accent.take();
        let r = f(self);
        self.look = prev;
        self.accent = accent;
        r
    }

    /// Wie `c` im Look und mit dem Akzent gemalt wird.
    pub fn painted(&self, c: Color) -> Color {
        self.accented(self.look().paint(c))
    }

    /// Wie [`Canvas::painted`], für Schrift.
    fn painted_text(&self, c: Color) -> Color {
        let look = self.look();
        look.legible(self.accented(look.paint_text(c)))
    }

    /// Licht um `at`, das bis `reach` ausläuft. Ohne Verlauf: drei Kreise
    /// übereinander.
    pub fn glow(&mut self, at: Point, reach: f32, c: Color) {
        for (share, alpha) in [(1.0, 0.16), (0.7, 0.3), (0.35, 0.45)] {
            self.fill_circle(at, reach * share, c.mul_alpha(alpha));
        }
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

    /// Füllt den Pfad mit `c`, von `alpha0` auf der Höhe `y0` nach `alpha1`
    /// bei `y1` verlaufend (`gfx.rs` der Vorlage).
    pub fn fill_path_fade(&mut self, segs: &[Seg], c: Color, y0: f32, y1: f32, alpha0: f32, alpha1: f32) {
        self.path(segs, Some(c), None);
        let cmd = self.cmds.last_mut().expect("path pushes a command");
        cmd.flags |= FADED;
        cmd.a[1..5].copy_from_slice(&[y0, y1, alpha0, alpha1]);
    }

    /// Eine Linie, die zwischen `y0` (unsichtbar) und `y1` (voll) einblendet.
    pub fn path_fading(&mut self, segs: &[Seg], color: Color, width: f32, y0: f32, y1: f32) {
        self.path(segs, None, Some((color, width)));
        if y1 > y0 {
            let cmd = self.cmds.last_mut().expect("path pushes a command");
            cmd.flags |= FADED;
            (cmd.a[1], cmd.a[2]) = (y0, y1);
        }
    }

    pub fn icon(&mut self, icon: Icon, r: Rect, color: Color) {
        if self.command_key && icon == Icon::Windows {
            let style = TextStyle::new(11.0).weight(Weight::Semibold).center().color(color);
            return self.text("⌘", r.inset(-4.0, -4.0), &style);
        }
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
        let swapped = self.swaps.iter().find(|(from, _)| *from == s).map(|(_, to)| to.clone());
        let s = swapped.as_deref().unwrap_or(s);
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

/// Nur damit die Prüfungen der eingebundenen Seiten bauen. Sie messen dort mit
/// den Schriften von Windows, ob Texte der Tour passen; ohne diese Schriften
/// wird jede Breite null, die Prüfungen sagen dann nur, dass nichts abstürzt.
#[cfg(test)]
pub struct Gfx;

#[cfg(test)]
impl Gfx {
    pub fn software(_dpi: f32, _window: windows::Win32::Foundation::HWND) -> Option<Self> {
        Some(Self)
    }

    pub fn set_surface(&mut self, _w: i32, _h: i32) -> Option<()> {
        Some(())
    }

    pub fn end(&mut self) -> Option<()> {
        Some(())
    }

    pub fn begin(&mut self, _dirty: windows::Win32::Foundation::RECT) -> Option<Canvas<'_>> {
        extern "C" fn nothing(
            _: *mut std::ffi::c_void, _: *const u8, _: usize, _: f32, _: u32, _: u32, _: f32, _: u32,
            _: *mut f32, _: *mut f32,
        ) {
        }
        Some(Canvas { measure_fn: Some((nothing as Measure, 0)), ..Canvas::default() })
    }
}
