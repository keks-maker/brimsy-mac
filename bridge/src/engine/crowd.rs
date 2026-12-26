//! Kopie von `upstream/core/src/crowd.rs` (MIT) mit vier statt drei Figuren,
//! wie auf dem Titelbild des Originals. Sonst unverändert.

use notchi_core::agent::{Act, Who};
use notchi_core::visit::{Moment, Visit, Visits};

/// Las que se ven a la vez; de las demás, solo cuántas son.
pub const CROWD_MAX: usize = 4;
/// El notch con una sola, el de siempre.
const ALONE_W: f32 = 150.0;
/// Lo que ocupa cada una con lo que la acompaña, que va a su derecha: por eso
/// la cara queda algo a la izquierda del centro de su sitio.
pub const CELL: f32 = 80.0;
pub const FACE_DX: f32 = -6.0;
pub const EDGE: f32 = 14.0;
/// El sitio del "+2".
pub const MORE_W: f32 = 22.0;
/// Lo que tardan en correrse (s).
const SLIDE_S: f64 = 0.3;

/// Lo que hace uno: su sesión, su mascota propia si la tiene, y el paso.
pub type Doing = (u64, Option<Who>, Act);

/// La que viene a contar algo no es de ninguna sesión.
const GUEST: u64 = u64::MAX;

#[derive(Debug)]
struct Member {
    session: u64,
    visits: Visits,
    from: f32,
    to: f32,
    moved: f64,
}

impl Member {
    fn x(&self, now: f64) -> f32 {
        let t = ((now - self.moved) / SLIDE_S).clamp(0.0, 1.0) as f32;
        self.from + (self.to - self.from) * t * t * (3.0 - 2.0 * t)
    }
}

#[derive(Debug, Default)]
pub struct Crowd {
    members: Vec<Member>,
    more: usize,
}

impl Crowd {
    /// Pone a cada una a hacer lo de su ayudante, y despide a las de los que
    /// acabaron. Con `free` a `false` no llega ni cambia ninguna. `resting`:
    /// la mascota ya se ve, y la primera sigue desde ahí. `true` si cambia algo.
    pub fn follow(&mut self, doing: &[Doing], free: bool, resting: bool, now: f64) -> bool {
        let seated = |d: &Doing| self.members.iter().any(|m| m.session == d.0);
        // Primero la que espera al usuario; luego las que ya están.
        let mut chosen: Vec<&Doing> = doing.iter().collect();
        chosen.sort_by_key(|d| (d.2 != Act::Wait, !seated(d)));
        chosen.truncate(CROWD_MAX);
        let mut changed = false;
        for m in &mut self.members {
            if !chosen.iter().any(|d| d.0 == m.session) {
                changed |= m.visits.release(now);
            }
        }
        if !free {
            return changed;
        }
        // En el orden en que llegaron, que no cambia mientras trabajan.
        for (session, who, act) in doing.iter().filter(|d| chosen.iter().any(|c| c.0 == d.0)) {
            let first = self.members.is_empty();
            if let Some(m) = self.members.iter_mut().find(|m| m.session == *session) {
                m.visits.who = *who;
                changed |= m.visits.stay(*act, now);
            } else if self.members.len() < CROWD_MAX {
                // Si no cabe, espera a que se agache la que se va.
                let mut visits = Visits::default();
                visits.here = first && resting && who.is_none();
                visits.who = *who;
                visits.stay(*act, now);
                self.members.push(Member {
                    session: *session,
                    visits,
                    from: f32::NAN,
                    to: f32::NAN,
                    moved: now,
                });
                changed = true;
            }
        }
        let more = doing.len().saturating_sub(CROWD_MAX);
        changed |= std::mem::replace(&mut self.more, more) != more;
        self.arrange(now);
        changed
    }

    fn arrange(&mut self, now: f64) {
        let n = self.members.len();
        let more = self.more_w();
        for (i, m) in self.members.iter_mut().enumerate() {
            let x = match n {
                1 if more == 0.0 => 0.0,
                _ => (i as f32 - (n as f32 - 1.0) / 2.0) * CELL + FACE_DX - more / 2.0,
            };
            if m.to.is_nan() {
                (m.from, m.to) = (x, x);
            } else if m.to != x {
                (m.from, m.to, m.moved) = (m.x(now), x, now);
            }
        }
    }

    fn more_w(&self) -> f32 {
        if self.more > 0 {
            MORE_W
        } else {
            0.0
        }
    }

    /// Quita las que se fueron; `true` si había alguna.
    pub fn tick(&mut self, now: f64) -> bool {
        let before = self.members.len();
        self.members.retain_mut(|m| !m.visits.tick(now));
        let ended = self.members.len() != before;
        if ended {
            self.arrange(now);
        }
        ended
    }

    /// Cuándo se va la próxima.
    pub fn next_change(&self) -> Option<f64> {
        let ends = self.members.iter().filter_map(|m| m.visits.showing()).filter(|v| !v.stays());
        ends.map(|v| v.until()).min_by(f64::total_cmp)
    }

    /// Todas se van.
    pub fn release(&mut self, now: f64) -> bool {
        self.more = 0;
        self.members.iter_mut().filter_map(|m| m.visits.release(now).then_some(())).count() > 0
    }

    /// El puntero llegó al notch: se van pronto, para que se abra.
    pub fn hurry(&mut self, now: f64) {
        self.members.iter_mut().for_each(|m| m.visits.hurry(now));
    }

    /// Pasó algo de `who`: lo cuenta la suya sin que las demás se muevan, o
    /// una que viene solo a eso, si cabe.
    pub fn react(&mut self, who: Option<Who>, m: Moment, now: f64) {
        let at = self.members.iter().position(|x| x.visits.who == who);
        let at = match at {
            None if self.members.len() >= CROWD_MAX => return,
            None => {
                let mut visits = Visits::default();
                visits.who = who;
                self.members.push(Member {
                    session: GUEST,
                    visits,
                    from: f32::NAN,
                    to: f32::NAN,
                    moved: now,
                });
                self.members.len() - 1
            }
            Some(i) => i,
        };
        self.members[at].visits.act_out(m, now);
        self.arrange(now);
    }

    /// Una caricia a la que está más cerca de `x`, desde el centro.
    pub fn pet(&mut self, x: f32, now: f64) {
        let far = |m: &Member| (m.x(now) - x).abs();
        if let Some(m) = self.members.iter_mut().min_by(|a, b| far(a).total_cmp(&far(b))) {
            m.visits.pet(now);
        }
    }

    pub fn clear(&mut self) {
        *self = Self::default();
    }

    pub fn is_empty(&self) -> bool {
        self.members.is_empty()
    }

    /// Las que trabajan y no caben.
    pub fn more(&self) -> usize {
        self.more
    }

    /// Las que se ven, y a cuánto del centro está cada una.
    pub fn seats(&self, now: f64) -> impl Iterator<Item = (f32, Visit)> + '_ {
        self.members.iter().filter_map(move |m| Some((m.x(now), m.visits.showing()?)))
    }

    /// Si alguna se está corriendo.
    pub fn sliding(&self, now: f64) -> bool {
        self.members.iter().any(|m| m.from != m.to && now - m.moved < SLIDE_S)
    }

    /// El ancho del notch para que quepan.
    pub fn width(&self) -> f32 {
        match self.members.len() {
            0 | 1 if self.more == 0 => ALONE_W,
            n => (n as f32 * CELL + 2.0 * EDGE + self.more_w()).max(ALONE_W),
        }
    }
}
