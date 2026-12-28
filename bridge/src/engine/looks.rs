//! Die fertigen Looks je Stil und die Regler dazu (wie
//! `sections/style_controls.rs` des Originals; Werte, Namen und Vergleich aus
//! `notchi_core::style_presets`). Gezeigt werden nur Regler, die auf dem Mac
//! etwas ändern.

use super::Engine;
use crate::gfx::Canvas;
use crate::ui::{Input, Ui};
use notchi_core::geom::{Color, Point, Rect};
use notchi_core::glass_prefs::{GlassMode, GlassPrefs, Range, RIM, SEE_THROUGH};
use notchi_core::i18n::{self, Lang, Text};
use notchi_core::look::{Look, GLASS_LIGHT, SMOKE};
use notchi_core::settings::{Settings, Style};
use notchi_core::style_presets::{
    glass_presets, same_glass, shown_percent, solid_presets, with_glass_look, SolidPrefs, EDGE, GREY, OPACITY,
};
use serde_json::{json, Value};

/// Die zuletzt selbst gemischten Werte eines Stils, solange Brimsy läuft.
#[derive(Clone, Copy)]
pub(super) enum Own {
    Glass(GlassPrefs),
    Solid(SolidPrefs),
}

/// Wie viele Kombinationen der Vorlage der Mac anbietet. "Prisma" (die vierte
/// bei Liquid Glass) sieht ohne Regenbogenkante wie "Standard" aus.
fn offered(style: Style) -> usize {
    if style == Style::Liquid {
        3
    } else {
        4
    }
}

/// Der Look der beiden Gläser über dem Material des Macs: je durchsichtiger,
/// desto weniger Schleier; der Randglanz ist die Linie am Rand.
pub(super) fn glass_look(dark: bool, see: f32, rim: f32) -> Look {
    let base = if dark { SMOKE } else { GLASS_LIGHT };
    let veil = (0.75 - 0.65 * see.clamp(0.0, 1.0)).clamp(0.08, 0.75);
    Look {
        ground: base.ground.with_alpha(veil),
        border: base.border.with_alpha((base.border.a * rim).min(1.0)),
        ..base
    }
}

/// Das Einstellungsfenster kennt nur Deutsch und Englisch.
fn said(t: Text) -> &'static str {
    if i18n::lang() == Lang::De {
        t.get()
    } else {
        t.en
    }
}

/// Die gewählte Kombination; `None`: selbst gemischt.
fn chosen(s: &Settings, style: Style) -> Option<usize> {
    match (s.glass_prefs(style), s.solid_prefs(style)) {
        (Some(g), _) => glass_presets(style)[..offered(style)].iter().position(|(_, p)| same_glass(p, g)),
        (_, Some(o)) => solid_presets(style).iter().position(|(_, p)| p.same_look(o)),
        _ => None,
    }
}

fn knob(key: String, title: Text, help: Text, r: Range, value: f32) -> Value {
    json!({
        "key": key, "title": said(title), "help": said(help), "value": value,
        "min": r.min, "max": r.max, "step": r.step, "percent": shown_percent(value, r),
    })
}

fn knobs(s: &Settings, style: Style) -> Vec<Value> {
    if let Some(g) = s.glass_prefs(style) {
        let at = |f: &str| format!("{}.{f}", if style == Style::Frost { "frost_glass" } else { "liquid_glass" });
        return vec![
            knob(
                at("see_through"),
                Text::new("Transparencia", "Transparency"),
                Text::new(
                    "Cuánto se ve lo de detrás. Con menos, el cristal es más oscuro y el texto destaca más.",
                    "How much of what is behind shows. With less, the glass is darker and the text stands out more.",
                ),
                SEE_THROUGH,
                g.see_through,
            ),
            knob(
                at("rim"),
                Text::new("Brillo del borde", "Edge highlight"),
                Text::new("La línea de luz que recorre el borde.", "The line of light that runs along the edge."),
                RIM,
                g.rim,
            ),
        ];
    }
    let Some(o) = s.solid_prefs(style) else { return Vec::new() };
    let at = |f: &str| {
        let key = match style {
            Style::Smoke => "smoke_look",
            Style::Light => "light_look",
            _ => "classic_look",
        };
        format!("{key}.{f}")
    };
    vec![
        knob(
            at("opacity"),
            Text::new("Opacidad", "Opacity"),
            Text::new("Cuánto tapa el notch lo que tiene detrás.", "How much the notch covers what is behind it."),
            OPACITY,
            o.opacity,
        ),
        knob(
            at("grey"),
            Text::new("Gris", "Grey"),
            Text::new(
                "Acerca el fondo al gris, para que no sea tan negro o tan blanco.",
                "Moves the background towards grey, so it is less black or less white.",
            ),
            GREY,
            o.grey,
        ),
        knob(
            at("edge"),
            Text::new("Línea del borde", "Edge line"),
            Text::new("La línea fina que recorre el borde.", "The thin line that runs along the edge."),
            EDGE,
            o.edge,
        ),
    ]
}

/// Ein Stil beim Namen der Einstellungen ("Frost").
fn style_named(name: &str) -> Option<Style> {
    serde_json::from_value(name.into()).ok()
}

impl Engine {
    /// Die Kombinationen und Regler des gewählten Stils.
    pub(super) fn looks_json(&self) -> Value {
        let s = &self.st.settings;
        let style = s.style;
        let mut names: Vec<&str> = if style.is_glass() {
            glass_presets(style)[..offered(style)].iter().map(|(n, _)| said(*n)).collect()
        } else {
            solid_presets(style).iter().map(|(n, _)| said(*n)).collect()
        };
        let at = chosen(s, style);
        if at.is_none() || self.own_looks.iter().any(|(o, _)| *o == style) {
            names.push(said(Text::new("Personalizado", "Custom")));
        }
        let presets = offered(style);
        json!({ "names": names, "presets": presets, "chosen": at.unwrap_or(presets), "knobs": knobs(s, style) })
    }

    /// Eine Kombination für den gewählten Stil; ohne `index` wieder die eigene.
    pub(super) fn pick_look(&mut self, index: Option<usize>) {
        let style = self.st.settings.style;
        let own = self.own_looks.iter().find(|(s, _)| *s == style).map(|(_, o)| *o);
        let mix = chosen(&self.st.settings, style).is_none();
        let index = index.filter(|i| *i < offered(style));
        let kept = if let Some(prefs) = self.st.settings.glass_prefs_mut(style) {
            let kept = Own::Glass(*prefs);
            let look = match (index, own) {
                (Some(i), _) => Some(glass_presets(style)[i].1),
                (None, Some(Own::Glass(g))) => Some(g),
                _ => None,
            };
            if let Some(look) = look {
                *prefs = with_glass_look(prefs, &look);
            }
            kept
        } else if let Some(prefs) = self.st.settings.solid_prefs_mut(style) {
            let kept = Own::Solid(*prefs);
            match (index, own) {
                (Some(i), _) => *prefs = solid_presets(style)[i].1,
                (None, Some(Own::Solid(o))) => *prefs = o,
                _ => {}
            }
            kept
        } else {
            return;
        };
        // Die eigene Mischung nur merken, wenn sie gerade eine ist.
        if mix && index.is_some() {
            self.own_looks.retain(|(s, _)| *s != style);
            self.own_looks.push((style, kept));
        }
        self.save();
    }

    /// Ein Vorschaubild auf Fläche 2: "Frost" wie gerade eingestellt,
    /// "Frost:2" eine Kombination, "Frost:own" die eigene.
    pub fn preview_look(&mut self, what: &str) {
        let (name, which) = what.split_once(':').unwrap_or((what, ""));
        let Some(style) = style_named(name) else { return };
        let mut s = self.st.settings.clone();
        let own = self.own_looks.iter().find(|(o, _)| *o == style).map(|(_, o)| *o);
        let index = which.parse::<usize>().ok().filter(|i| *i < offered(style));
        // "own": die gemerkte, sonst die jetzige.
        let own = own.filter(|_| which == "own" && chosen(&s, style).is_some());
        if let Some(prefs) = s.glass_prefs_mut(style) {
            if let Some(i) = index {
                *prefs = with_glass_look(prefs, &glass_presets(style)[i].1);
            } else if let Some(Own::Glass(g)) = own {
                *prefs = with_glass_look(prefs, &g);
            }
        }
        if let Some(prefs) = s.solid_prefs_mut(style) {
            if let Some(i) = index {
                *prefs = solid_presets(style)[i].1;
            } else if let Some(Own::Solid(o)) = own {
                *prefs = o;
            }
        }
        let (look, haze) = match (s.glass_prefs(style), s.solid_prefs(style)) {
            (Some(g), _) => {
                let dark = match g.mode {
                    GlassMode::Dark => true,
                    GlassMode::Light => false,
                    GlassMode::Auto => self.sys_dark,
                };
                // Milchglas trübt, was dahinter liegt; Liquid Glass nicht.
                (glass_look(dark, g.see_through, g.rim), if style == Style::Frost { 0.3 } else { 0.0 })
            }
            (_, Some(o)) => (o.look(style), 0.0),
            _ => return,
        };
        let mut canvas: Canvas = std::mem::take(&mut self.canvas[1]);
        canvas.clear();
        let (mut input, mut hits) = (Input::default(), Vec::new());
        let mut ui = Ui::new(&mut canvas, &mut input, &mut hits, 0.0);
        sample(&mut ui, Rect::new(0.0, 0.0, 84.0, 40.0), &look, haze);
        self.canvas[1] = canvas;
    }
}

/// Die Notch mit diesem Look vor bunten Flecken (`sample` des Originals).
fn sample(ui: &mut Ui, r: Rect, look: &Look, haze: f32) {
    ui.c.clip(r);
    ui.c.fill_rrect(r, 8.0, Color::hex(0x4A3F7A));
    let dot = |x: f32, y: f32| Point::new(r.x + r.w * x, r.y + r.h * y);
    ui.c.fill_circle(dot(0.2, 0.45), r.h * 0.6, Color::hex(0xFF8A3D).with_alpha(0.9));
    ui.c.fill_circle(dot(0.85, 0.35), r.h * 0.6, Color::hex(0x2FD3C0).with_alpha(0.8));
    let n = Rect::new(r.x + r.w * 0.16, r.y - 6.0, r.w * 0.68, r.h * 0.62 + 6.0);
    if haze > 0.0 {
        ui.c.fill_rrect(n, 9.0, Color::rgba(0.45, 0.42, 0.55, haze));
    }
    ui.c.fill_rrect(n, 9.0, look.ground);
    // In klein ist die Linie etwas kräftiger als echt.
    let line = look.paint(look.border);
    ui.c.stroke_rrect(n.inset(0.5, 0.5), 8.5, line.with_alpha((line.a * 1.6).min(1.0)), 1.0);
    for (y, w, a) in [(9.0, 0.5, 0.95), (15.0, 0.3, 0.55)] {
        ui.c.fill_rrect(Rect::new(n.x + 9.0, r.y + y, n.w * w, 3.0), 1.5, look.ink.with_alpha(a));
    }
    ui.c.unclip();
}
