//! Was der Mac meldet und was die Einstellungen befehlen (JSON).

use super::Engine;

/// Nach längerem Schlaf als so kommt die Figur gähnend zurück (`LONG_SLEEP_S`).
const LONG_SLEEP_S: f64 = 30.0 * 60.0;

/// Die Uhr an der Wand. `clock::wall` läuft zwischen zwei Bildern nur mit der
/// Zeit, in der der Mac wach war, und sähe den Schlaf nicht.
pub(super) fn real_time() -> f64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0.0, |d| d.as_secs_f64())
}
use crate::clock;
use crate::events::{AppEvent, LyricsResult};
use crate::gfx::ImageData;
use crate::link;
use crate::pages::PageKind;
use crate::state::{self, HudKind, MediaSession, PeekKind, PowerState, VolumeState};
use crate::ui::KeyInput;
use notchi_core::agent::{NoticeKind, Signal, Who};
use notchi_core::antics::{Antics, Bit, Group};
use notchi_core::agent_hooks::Helper;
use notchi_core::hush::Caller;
use notchi_core::devices::{Battery, DeviceId, DeviceKind, DeviceReading, Parts, Source};
use notchi_core::ical::Occurrence;
use notchi_core::panels::News;
use notchi_core::settings::{GearNews, MascotKind, MascotTint, Settings};
use notchi_core::shelf::PathInfo;
use notchi_core::sysnews::{quiet, BRIGHTNESS_QUIET_S, RESUME_QUIET_S};
use notchi_core::textedit::Motion;
use notchi_core::timeline::Timeline;
use notchi_core::visit::Moment;
use serde_json::{json, Value};

impl Engine {
    /// Der Mac ist aufgewacht: Uhr, Pomodoro und Erinnerungen sofort, und
    /// was das Aufwachen selbst meldet, schweigt.
    fn on_resumed(&mut self) {
        if self.slept_at.take().is_some_and(|at| real_time() - at > LONG_SLEEP_S) {
            self.long_sleep = true;
            self.stretch_awake();
        }
        self.resumed_at = Some(clock::mono());
        // Eine Warnung, die in die Ruhezeit fällt, kommt danach.
        self.devices_recheck = self.resumed_at.filter(|_| self.st.settings.devices.enabled).map(|t| t + RESUME_QUIET_S + 0.5);
        self.net.resumed(clock::mono(), RESUME_QUIET_S);
        self.st.local = clock::local_now();
        self.st.wall = clock::wall();
        self.last_minute = None;
        self.request(json!({ "do": "devices" }));
    }

    /// Nach langem Schlaf räkelt sich die Figur, sobald man sie sieht.
    fn stretch_awake(&mut self) {
        if !self.locked && std::mem::take(&mut self.long_sleep) {
            self.offer_visit(None, Moment::WakeUp);
        }
    }

    /// Ein Programm benutzt Kamera oder Mikrofon. `first`: der erste Stand nach
    /// dem Einschalten der Beobachtung, also nichts Neues.
    fn on_in_use(&mut self, camera: bool, mic: bool, first: bool) {
        let before = std::mem::replace(&mut self.in_use, (camera, mic));
        // Der Punkt fragt nur, ob jemand zuhört; wer, zeigt der Mac nicht.
        self.st.in_use.microphone = if mic { vec!["mic".into()] } else { Vec::new() };
        if first {
            return;
        }
        if camera && !before.0 {
            self.offer_visit(None, Moment::OnCamera);
        } else if mic && !before.1 {
            self.offer_visit(None, Moment::OnMic);
        }
    }

    /// Ein Ergebnis eines Hintergrund-Threads.
    pub(super) fn on_app_event(&mut self, ev: AppEvent) {
        match ev {
            AppEvent::AgentTurn(who, usage) => self.check_full(who, &usage),
            AppEvent::AgentUsage(u) => {
                for (who, usage) in &u {
                    self.check_full(*who, usage);
                }
                self.st.usage = u;
            }
            AppEvent::SessionContext(c) => self.seats.contexts = c,
            AppEvent::SessionNames(found) => {
                for (who, session, title) in found {
                    self.st.seats.entitle(who, session, &title);
                }
            }
            AppEvent::Zip { name, path } => self.on_zip(name, path),
            AppEvent::SessionTokens(s, today, recent) => self.seats.tokens = Some((s, today, recent)),
            AppEvent::Lyrics { track_key, result } => self.on_lyrics(&track_key, result),
            AppEvent::Calendars => self.on_calendars(),
            AppEvent::Upcoming(list) => self.on_upcoming(list),
            #[cfg(test)]
            AppEvent::Media(m) => self.st.media = m,
        }
    }

    pub(super) fn on_lyrics(&mut self, track_key: &str, result: LyricsResult) {
        state::apply_lyrics(&mut self.st, track_key, result);
    }

    /// Ein Bild vom Mac: `art` (Schlüssel "Titel\u{1}Interpret") oder `thumb`
    /// (Schlüssel: Pfad); BGRA, vormultipliziert.
    pub fn put_image(&mut self, kind: &str, key: &str, w: u32, h: u32, pixels: Vec<u8>) {
        if w == 0 || h == 0 || pixels.len() != (w * h * 4) as usize {
            return;
        }
        // `app_icon@PX`: ohne leeren Rand und in einem Zug auf diese Größe.
        if let Some(px) = kind.strip_prefix("app_icon@").and_then(|p| p.parse::<u32>().ok()) {
            if let Some(fit) = notchi_core::icon_fit::trimmed(&pixels, w, h) {
                let (side, pixels) = notchi_core::icon_fit::shrunk(fit, px);
                self.st.app_icons.entry(px).or_default().insert(key.to_string(), Some(ImageData::new(side, side, pixels)));
            }
            return;
        }
        let image = Some(ImageData::new(w, h, pixels));
        match kind {
            "art" => state::apply_art(&mut self.st, key, image),
            "thumb" => {
                if let Some(slot) = self.st.shelf_thumbs.get_mut(key) {
                    *slot = image;
                }
            }
            _ => {}
        }
    }

    fn on_media(&mut self, v: &Value) {
        let session = v.get("session").filter(|s| s.is_object()).map(parse_media);
        self.apply_session(session);
    }

    /// Die Sitzung zeigen, die gerade dran ist.
    pub(super) fn apply_session(&mut self, session: Option<MediaSession>) {
        let was_playing = self.st.media.as_ref().is_some_and(|m| m.is_playing());
        let changed = state::apply_media(&mut self.st, session);
        let playing = self.st.media.as_ref().is_some_and(|m| m.is_playing());
        // Eine kurze Pause (Titelwechsel) nimmt das Lied nicht aus der Notch.
        if playing || was_playing {
            self.st.closed_play_until = clock::mono() + crate::activities::CLOSED_PLAY_HOLD_S;
        }
        self.helpers_make_room();
        if playing {
            self.leave_rest(false);
        }
        if playing && (changed || !was_playing) {
            self.offer_visit(None, Moment::Music);
        }
        if changed {
            self.request_lyrics();
        }
    }

    fn on_power(&mut self, v: &Value) {
        let p = PowerState {
            percent: v["percent"].as_u64().map(|p| p.min(100) as u8),
            charging: v["charging"].as_bool().unwrap_or(false),
            has_battery: v["has_battery"].as_bool().unwrap_or(false),
            ac_online: v["ac_online"].as_bool().unwrap_or(true),
            saver: v["saver"].as_bool().unwrap_or(false),
            limited: false,
        };
        self.st.power = p;
        if let Some(charging) = self.charger.update(p.has_battery, p.ac_online) {
            self.charger_changed_at = Some(clock::mono());
            self.offer_system(PeekKind::Charger { charging, percent: p.percent });
        }
        let percent = p.percent.filter(|_| p.has_battery);
        if let Some(m) = self.battery_watch.update(percent, p.ac_online) {
            self.offer_visit(None, m);
        }
    }

    fn on_devices(&mut self, v: &Value) {
        let now = clock::mono();
        let mut seen = Vec::new();
        for d in v["readings"].as_array().into_iter().flatten() {
            let name = d["name"].as_str().unwrap_or("").to_string();
            let Some(percent) = d["percent"].as_u64() else { continue };
            let id = DeviceId(format!("mac:{}", d["id"].as_str().unwrap_or(&name)));
            seen.push(id.clone());
            self.st.devices.upsert(
                DeviceReading {
                    id,
                    source: Source::Bluetooth,
                    name,
                    kind: device_kind(&d["kind"]),
                    battery: Some(Battery { percent: percent.min(100) as u8, charging: d["charging"].as_bool() }),
                    parts: device_parts(&d["parts"]),
                    asleep: false,
                    link: Default::default(),
                },
                now,
            );
        }
        // Wer in dieser Runde fehlt, ist weg.
        for d in self.st.devices.all() {
            if !seen.contains(&d.id) {
                self.st.devices.gone(&d.id, Source::Bluetooth);
            }
        }
        if !self.st.settings.devices.enabled {
            return;
        }
        let threshold = self.st.settings.devices.low_threshold;
        // Wie im Original: Ausgeblendetes warnt nicht, und kurz nach dem
        // Aufwachen wartet die Warnung auf die nächste Runde.
        let calm = quiet(now, self.resumed_at, RESUME_QUIET_S);
        for d in self.st.devices.all() {
            if self.st.settings.devices.hidden.contains(&d.id.0) || !self.st.low_battery.observe(&d, threshold, calm) {
                continue;
            }
            if let Some(b) = d.battery {
                self.offer_system(PeekKind::LowBattery { name: d.name.clone(), kind: d.kind, percent: b.percent });
            }
        }
    }

    /// Ein Eingabegerät ist gekommen oder gegangen. `present`: es war beim Start
    /// schon da. `age`: wie lange das Verbinden her ist (auf den Akku gewartet).
    fn on_gear(&mut self, v: &Value) {
        let now = clock::mono();
        let id = DeviceId(format!("mac:{}", v["id"].as_str().unwrap_or("")));
        if v["connected"].as_bool().unwrap_or(false) {
            let at = now - v["age"].as_f64().unwrap_or(0.0).max(0.0);
            let calm = v["present"].as_bool().unwrap_or(false) || quiet(at, self.resumed_at, RESUME_QUIET_S);
            if self.gear.came(&id, at, calm, false) {
                let battery = v["battery"].as_u64().map(|b| b.min(100) as u8);
                self.tell_gear(&id, v["name"].as_str().unwrap_or("").to_string(), device_kind(&v["kind"]), battery);
            }
        } else {
            self.gear.left(&id, now);
            // Die Seite weiß es sofort, nicht erst nach der nächsten Runde.
            self.st.devices.gone(&id, Source::Bluetooth);
        }
        if self.st.settings.devices.enabled {
            self.request(json!({ "do": "devices" }));
        }
    }

    /// Wie in der Vorlage: nur die gewünschte Art, nichts Ausgeblendetes, und
    /// ein Controller nur einmal.
    fn tell_gear(&mut self, id: &DeviceId, name: String, kind: DeviceKind, battery: Option<u8>) {
        let s = &self.st.settings;
        if !s.notices.gear.wants(kind == DeviceKind::Headset) || s.devices.hidden.contains(&id.0) {
            return;
        }
        if kind == DeviceKind::Gamepad && !self.gear.pad(clock::mono()) {
            return;
        }
        self.offer_system(PeekKind::Gear { name, kind, battery });
    }

    fn on_key(&mut self, v: &Value) {
        let shift = v["shift"].as_bool().unwrap_or(false);
        let key = match v["key"].as_str().unwrap_or("") {
            "text" => {
                for c in v["text"].as_str().unwrap_or("").chars().filter(|c| !c.is_control()) {
                    self.key(KeyInput::Char(c));
                }
                return;
            }
            "paste" => KeyInput::Paste(v["text"].as_str().unwrap_or("").to_string()),
            "backspace" => KeyInput::Backspace,
            "delete" => KeyInput::Delete,
            "enter" => KeyInput::Enter,
            // Schließt immer, auch aus einem Feld heraus.
            "escape" => return self.escape(),
            "left" | "right" if self.tour_step().is_some() => return self.turn_tour(v["key"] == "right"),
            "up" => KeyInput::Up,
            "down" => KeyInput::Down,
            "left" => KeyInput::Move(Motion::Left, shift),
            "right" => KeyInput::Move(Motion::Right, shift),
            "home" => KeyInput::Move(Motion::Home, shift),
            "end" => KeyInput::Move(Motion::End, shift),
            "select_all" => KeyInput::SelectAll,
            "copy" => KeyInput::Copy,
            "cut" => KeyInput::Cut,
            _ => return,
        };
        self.key(key);
    }

    fn set_settings(&mut self, patch: &Value) {
        let mut all = serde_json::to_value(&self.st.settings).unwrap_or_default();
        merge(&mut all, patch);
        let Ok(s) = serde_json::from_value::<Settings>(all) else { return };
        self.apply_settings(s);
    }

    /// "Bewegung reduzieren" von macOS (`refresh_motion` der Vorlage): die
    /// Notch ändert ihre Größe ohne Fahrt, die Figur spielt nichts vor.
    fn set_calm(&mut self, calm: bool) {
        if calm == self.input.calm {
            return;
        }
        self.island.set_calm(calm);
        self.input.calm = calm;
    }

    /// Eine fertige Vorgabe füllt Dauern, Namen und Selbststart auf einmal.
    fn set_pomodoro_preset(&mut self, index: usize) {
        let Some(preset) = notchi_core::pomodoro::Preset::ALL.get(index) else { return };
        let mut s = self.st.settings.clone();
        preset.apply(&mut s.pomodoro);
        self.apply_settings(s);
    }

    /// Eine weitere Melodie des gewählten Klangs, wie beim erneuten Klick.
    fn play_tune(&mut self, index: usize) {
        use notchi_core::chime::Chime;
        self.chime(Chime::ALL[index % Chime::ALL.len()]);
    }

    /// Wer bei mehreren vorangeht. Eigener Befehl: beim Zusammenführen der
    /// Einstellungen blieben sonst zwei Arten zugleich stehen.
    fn set_several(&mut self, value: &Value) {
        let Ok(several) = serde_json::from_value(value.clone()) else { return };
        let mut s = self.st.settings.clone();
        s.agents.several = several;
        self.apply_settings(s);
    }

    /// Ein ganzer Charakter; was einzeln gewählt war, entfällt.
    fn set_mood(&mut self, mood: &Value) {
        let Ok(mood) = serde_json::from_value(mood.clone()) else { return };
        let mut s = self.st.settings.clone();
        (s.mascot_mood, s.mascot_own) = (mood, None);
        self.apply_settings(s);
    }

    /// Eine Gruppe von Dingen, die die Figur tut; ob daraus wieder ein
    /// Charakter wird, entscheidet `core`.
    fn set_antic(&mut self, key: &str, on: bool) {
        let Some(group) = antic_group_of(key) else { return };
        self.change_antics(|a| a.set_group(group, on));
    }

    /// Eine einzelne Animation; ohne die letzte geht ihre Gruppe aus.
    fn set_antic_bit(&mut self, key: &Value, on: bool) {
        let Ok(bit) = serde_json::from_value::<Bit>(key.clone()) else { return };
        self.change_antics(|a| a.set_bit(bit, on));
    }

    fn change_antics(&mut self, change: impl FnOnce(&mut Antics)) {
        let mut antics = self.st.settings.antics();
        change(&mut antics);
        let mut s = self.st.settings.clone();
        s.set_antics(antics);
        self.apply_settings(s);
    }

    /// Wer sich ändert, zeigt sich kurz, wie `apply_settings` der Vorlage: mit
    /// dem gerade Eingeschalteten oder mit einem Gruß.
    fn show_off(&mut self, old: &Settings) {
        let new = &self.st.settings;
        if !new.mascot {
            self.st.visits.clear();
            self.crowd.clear();
            return;
        }
        let face = |s: &Settings, who| {
            let look = s.mascot_look(who);
            (look.kind, look.tint)
        };
        let own = |w: &Who| new.own_mascot(*w).is_some() && face(old, Some(*w)) != face(new, Some(*w));
        let tools = new.custom_helpers.iter().map(|c| c.who());
        let changed = Helper::ALL.into_iter().map(Who::Built).chain(tools).find(own);
        let hello = (old.mascot_mood, face(old, None)) != (new.mascot_mood, face(new, None));
        if let Some(m) = new.antics().sample(&old.antics()).filter(|_| !hello) {
            self.offer_visit(None, m);
        } else if hello {
            self.offer_visit(None, Moment::Petted);
        } else if let Some(w) = changed {
            self.offer_visit_of(Caller::Mascot, Some(w), Moment::Petted);
        }
    }

    /// Die neuen Einstellungen gelten sofort, mit allem, was daran hängt.
    pub(super) fn apply_settings(&mut self, s: Settings) {
        let mut s = s.sanitized();
        canonical_hidden(&mut s);
        let old = std::mem::replace(&mut self.st.settings, s);
        // Die Hooks nur über "link".
        self.st.settings.agent_links = old.agent_links;
        // Die Taskleisten-Reihe ersetzt der Mac selbst.
        self.st.settings.taskbar_row = false;
        if old.update_check != self.st.settings.update_check {
            self.plan_updates();
        }
        self.apply_language();
        if old.appointment_notice != self.st.settings.appointment_notice {
            self.notice_changed();
        }
        if !super::downloads::shelf_takes_downloads(&self.st.settings) {
            self.downloads = None;
        }
        let new = &self.st.settings;
        if (old.agents.show, old.agents.several, old.agent_sessions.figures, old.mascot)
            != (new.agents.show, new.agents.several, new.agent_sessions.figures, new.mascot)
        {
            self.crowd.clear();
            self.st.visits.release(clock::mono());
            self.play_along();
        }
        if old.agent_sessions.names != self.st.settings.agent_sessions.names {
            self.name_sessions();
        }
        if old.pomodoro != self.st.settings.pomodoro {
            self.st.pomodoro.cfg = self.st.settings.pomodoro.clone();
        }
        // Die Batterie der Geräte hat eine Seite: beide Schalter gelten gemeinsam.
        if old.pages.devices != self.st.settings.pages.devices {
            self.st.settings.devices.enabled = self.st.settings.pages.devices;
            if self.st.settings.pages.devices {
                self.request(json!({ "do": "devices" }));
            } else {
                self.st.forget_devices();
            }
        }
        // Ohne Beobachter gilt nicht mehr, was über die Anwesenden bekannt war.
        if !self.st.settings.devices.enabled
            && self.st.settings.notices.gear == GearNews::Off
            && (old.devices.enabled || old.notices.gear != GearNews::Off)
        {
            self.gear = Default::default();
        }
        if old.water.reminders && !self.st.settings.water.reminders {
            self.water_queue.clear();
        }
        // Was jetzt abgeschaltet ist, bleibt nicht stehen.
        if self.peek.as_ref().is_some_and(|k| !super::alerts::system_peek_allowed(k, &self.st.settings)) {
            self.dismiss_peek();
        }
        self.st.page = crate::pages::next_enabled_page(self.st.page, &self.st.settings.pages);
        if old.keep_clipboard != self.st.settings.keep_clipboard {
            self.save_clips();
        }
        if old.alert_sound != self.st.settings.alert_sound {
            self.chime(notchi_core::chime::Chime::FocusDone);
        }
        self.show_off(&old);
        self.apply_hover();
        if old.dnd != self.st.settings.dnd || old.dnd_holds != self.st.settings.dnd_holds {
            self.dnd_changed();
        }
        self.save();
    }

    /// Ein Befehl der Einstellungen oder eine Meldung des Macs (JSON).
    pub fn command(&mut self, v: &Value) {
        clock::catch_up();
        let text = |k: &str| v[k].as_str().unwrap_or("");
        let on = v["on"].as_bool().unwrap_or(false);
        let helper = Helper::of(text("helper"));
        match text("cmd") {
            "set" => self.set_settings(&v["settings"]),
            "tour" => self.take_tour(),
            "tour_setup" => {
                self.tour.trackpad = v["trackpad"].as_bool().unwrap_or(false);
                self.tour.watches_snips = v["snips"].as_bool().unwrap_or(false);
            }
            "settings_opened" => self.tour_in_settings(),
            // Für den Selbsttest: wie „Weiter“, ohne den Knopf zu suchen.
            "tour_next" => self.turn_tour(true),
            "mood" => self.set_mood(&v["mood"]),
            "calm" => self.set_calm(on),
            // Nur für `--selftest`: der freie Timer, ohne die Seite zu öffnen.
            "timer_start" => {
                let timer = &mut self.st.clocks.timer;
                timer.set_minutes(v["minutes"].as_u64().unwrap_or(1) as u32);
                timer.toggle(crate::clock::wall());
            }
            "pomodoro_preset" => self.set_pomodoro_preset(v["index"].as_u64().unwrap_or(u64::MAX) as usize),
            "tune" => self.play_tune(v["index"].as_u64().unwrap_or(0) as usize),
            "antic" => self.set_antic(text("key"), on),
            "antic_bit" => self.set_antic_bit(&v["key"], on),
            "resumed" => {
                self.on_resumed();
                self.nudge_calendars();
                self.on_time_change();
                self.plan_updates();
            }
            "update_setup" => self.update_setup(v),
            "update_status" => self.update_status(v),
            "update_step" => self.update_step(v),
            "update_install" => self.update_install(false),
            // "ago": der Selbsttest lässt den Schlaf so viele Sekunden früher beginnen.
            "sleep" => self.slept_at = self.slept_at.or(Some(real_time() - v["ago"].as_f64().unwrap_or(0.0))),
            "follow_see" => self.follow_see(v),
            "follow_step" => self.follow_step(v),
            "follow_moved" => self.follow_moved(),
            "follow_forget" => self.follow_forget(),
            "locked" => {
                self.locked = on;
                if !on {
                    self.stretch_awake();
                    self.check_appointments();
                }
            }
            "mic" => self.on_mic(v),
            "mic_press" => self.on_mic_press(v),
            "in_use" => {
                let flag = |k: &str| v[k].as_bool().unwrap_or(false);
                self.on_in_use(flag("camera"), flag("mic"), flag("first"));
            }
            "text_read" => {
                let lines = v["lines"].as_array().map(|l| l.iter().filter_map(|x| x.as_str().map(str::to_string)).collect());
                self.on_text_read(v["id"].as_u64().unwrap_or(0), lines, v["copied"].as_bool().unwrap_or(false));
            }
            "keep_done" => self.set_keep_done(on),
            "reset" => self.on_reset(v),
            "shortcut" => self.on_shortcut_set(v),
            "action" => self.on_action(text("name")),
            "rusty" => self.on_rusty(v),
            "eq_layer" => self.eq_layer = true,
            "fullscreen" => self.set_fullscreen(on),
            "appearance" => self.sys_dark = v["dark"].as_bool().unwrap_or(true),
            "aside_input" => self.on_aside_input(v),
            "aside_lock" => self.toggle_aside_lock(v),
            "cutout" => self.cutout = (v["w"].as_f64().unwrap_or(0.0) as f32, v["h"].as_f64().unwrap_or(0.0) as f32),
            "language" => self.offer_hud(HudKind::Language { short: text("short").to_string(), layout: text("layout").to_string() }),
            "login_state" => self.on_login_state(on),
            "media" => self.on_media(v),
            "players" => self.on_players(v),
            "volume" => {
                let level = v["level"].as_f64().unwrap_or(0.0).clamp(0.0, 1.0) as f32;
                let muted = v["muted"].as_bool().unwrap_or(false);
                let known = self.st.volume.known;
                let before = ((self.st.volume.level * 100.0).round() as u8, self.st.volume.muted);
                self.st.volume = VolumeState { level, muted, known: true };
                if known && v["user"].as_bool().unwrap_or(true) {
                    let level = (level * 100.0).round() as u8;
                    let hud = HudKind::Volume { level, muted };
                    self.crosses(&hud, notchi_core::acting::sound_play(before, (level, muted)));
                    self.offer_hud(hud);
                }
            }
            "brightness" => {
                let n = v["level"].as_u64().unwrap_or(0).min(100) as u8;
                let before = self.brightness.replace(n);
                let now = clock::mono();
                let calm = quiet(now, self.charger_changed_at, BRIGHTNESS_QUIET_S) || quiet(now, self.resumed_at, BRIGHTNESS_QUIET_S);
                if let Some(b) = before.filter(|b| *b != n && !calm) {
                    self.crosses(&HudKind::Brightness(n), notchi_core::acting::light_play(b, n));
                    self.offer_hud(HudKind::Brightness(n));
                }
            }
            "capslock" => {
                if self.caps.replace(on).is_some_and(|b| b != on) {
                    self.offer_hud(HudKind::CapsLock(on));
                }
            }
            "power" => self.on_power(v),
            "headphones" => {
                // Was das Aufwachen selbst wieder verbindet, ist keine Nachricht.
                if !quiet(clock::mono(), self.resumed_at, RESUME_QUIET_S) {
                    let battery = v["battery"].as_u64().map(|b| b.min(100) as u8);
                    let id = DeviceId(format!("mac:{}", v["id"].as_str().unwrap_or(text("name"))));
                    self.tell_gear(&id, text("name").to_string(), DeviceKind::Headset, battery);
                }
            }
            "gear" => self.on_gear(v),
            "network" => {
                let online = v["online"].as_bool().unwrap_or(true);
                if online && self.st.online.is_some_and(|(was, _)| !was) {
                    self.nudge_calendars();
                }
                self.st.online = Some((online, v["wifi"].is_string()));
                if let Some(w) = v["wifi"].as_str() {
                    self.last_wifi = Some(w.to_string()).filter(|w| !w.is_empty());
                }
                // Nach dem Aufwachen fehlt das Netz noch kurz: keine Meldung.
                let now = clock::mono();
                let calm = self.resumed_at.map_or(0.0, |t| (t + RESUME_QUIET_S - now).max(0.0));
                let news = self.net.update(online, now, calm);
                self.net_news(news);
            }
            "devices" => self.on_devices(v),
            "clip_enabled" => self.clip_on = on,
            "quit" => {
                self.save_clips();
                self.clean_clips();
            }
            "clip_text" => {
                if self.clip_on && self.st.settings.pages.clipboard && self.st.clips.add(text("text"), clock::unix_now()).is_some() {
                    self.save_clips();
                }
            }
            "clip_image" => self.on_clip_image(v),
            "snip" => self.on_snip(v),
            "drag_enter" => {
                let paths = paths_of(v);
                let verdict = self.st.store.shelf.verdict(&paths);
                let open = self.st.settings.pages.shelf && !self.planner_open && !self.terminal_focused();
                let ok = open && notchi_core::shelf::drop_label(verdict).is_some()
                    && !matches!(verdict, notchi_core::shelf::DropVerdict::Full);
                if open {
                    self.st.drop_zone = Some(verdict);
                    self.st.drop_since = clock::mono();
                    // Der Ablageplatz ist schon zu sehen; die Seite kommt beim Ablegen.
                    if !(ok && self.st.carry && !self.expanded) {
                        self.set_page(PageKind::Shelf);
                        self.expand();
                    }
                }
                self.request(json!({ "do": "drag_accept", "ok": ok }));
            }
            "drag_leave" => {
                if self.st.drop_zone.take().is_some() && !self.hovering {
                    self.hover.pointer_outside(clock::mono());
                }
            }
            "drop" => {
                let paths = paths_of(v);
                self.st.drop_zone = None;
                if std::mem::take(&mut self.st.carry) && !self.expanded {
                    self.set_page(PageKind::Shelf);
                    self.expand();
                }
                if self.st.settings.pages.shelf {
                    let now = clock::local_now();
                    let added = self.st.store.shelf.add(&paths, now);
                    // Die Figur verschluckt, was fällt.
                    let hungry = added > 0 && !self.input.calm && notchi_core::acting::Play::Catch.comes(&self.st.settings);
                    self.st.gulp_at = hungry.then(clock::mono);
                    if added > 0 {
                        self.save_store();
                        self.island.gulp();
                    }
                    self.refresh_shelf();
                }
                if !self.hovering {
                    self.hover.pointer_outside(clock::mono());
                }
            }
            "carry" => {
                if on {
                    let at = v["x"].as_f64().zip(v["y"].as_f64()).map(|(x, y)| notchi_core::geom::Point::new(x as f32, y as f32));
                    self.carry_here(at);
                } else {
                    self.carry_over();
                }
            }
            "drag_done" => {
                if v["dropped"].as_bool().unwrap_or(false) {
                    for id in v["ids"].as_array().into_iter().flatten().filter_map(Value::as_u64) {
                        if !self.moved_watch.contains(&id) {
                            self.moved_watch.push(id);
                        }
                    }
                }
                // Ein Ziel verschiebt oft erst später: noch mehrmals nachsehen.
                self.drag_out_at = clock::mono();
                self.refresh_shelf();
                self.recheck_at = super::next_recheck(0.0).map(|s| self.drag_out_at + s);
            }
            "shelf_stat" => self.on_shelf_stat(v),
            "style_look" => self.pick_look(v["index"].as_u64().map(|i| i as usize)),
            "downloads_watch" => self.watch_downloads(v["dir"].as_str()),
            "downloads_changed" => self.downloads_changed(),
            "agenda" => {
                if let Ok(found) = serde_json::from_value::<Vec<Occurrence>>(v["events"].clone()) {
                    let found = self.with_own_calendars(found);
                    self.st.panels.take(News::Agenda(found));
                }
            }
            "upcoming" => {
                if let Ok(found) = serde_json::from_value::<Vec<Occurrence>>(v["events"].clone()) {
                    self.on_mac_appointments(found);
                }
            }
            "calendar_remove" => self.remove_calendar(text("id")),
            "mac_calendar_changed" => self.ask_mac_appointments(),
            "time_changed" => self.on_time_change(),
            "calendar" => {
                if !self.expanded {
                    self.expand();
                }
                if self.expanded {
                    self.toggle_calendar();
                }
            }
            "planner" => self.open_planner(v["task"].as_u64()),
            "page" => {
                if let Some(p) = PageKind::from_key(text("page")) {
                    self.set_page(p);
                    self.request_lyrics();
                }
            }
            "key" => self.on_key(v),
            // Von außerhalb: während eines Bildschirmfotos gehört beides ihm.
            "escape" | "outside" if self.held_by_snip() => {}
            "escape" => self.escape(),
            // Ein Klick neben die Notch.
            "outside" => {
                self.terminal_focus(false);
                self.close();
            }
            // Nach unten über einer Meldung: sie geht, und die Notch öffnet.
            "wheel" if !self.expanded && self.peek.is_some() && v["down"] == true => {
                self.dismiss_peek();
                self.come_back();
            }
            "wheel" => {
                // Ablage und Zwischenablage gleiten mit dem Bruchteil vom
                // Trackpad; sonst zählen nur ganze Rasten.
                let glides = matches!(self.mode(), state::Mode::Open(PageKind::Shelf | PageKind::Clipboard));
                let fine = v["fine"].as_f64().filter(|_| glides);
                self.wheel(fine.or(v["delta"].as_f64()).unwrap_or(0.0) as f32);
            }
            "drink" => self.drink(),
            "link" => self.on_link(helper, on),
            "refresh" => self.refresh_links(false),
            "agent_mascot" => {
                if let Some(h) = helper {
                    let old = self.st.settings.clone();
                    let kind = old.mascot_kind;
                    self.st.settings.agent_mascots.turn(h, on, kind);
                    if let Some(m) = self.st.settings.agent_mascots.at(h) {
                        if let Ok(k) = serde_json::from_value::<MascotKind>(v["kind"].clone()) {
                            m.look.kind = k;
                        }
                        if let Ok(t) = serde_json::from_value::<MascotTint>(v["tint"].clone()) {
                            m.look.tint = t;
                        }
                        if let Some(n) = v["name"].as_str() {
                            m.look.name = n.chars().take(notchi_core::settings::MASCOT_NAME_MAX).collect();
                        }
                    }
                    self.show_off(&old);
                    self.save();
                }
            }
            "add_custom" => {
                if self.st.settings.add_custom(text("name")) {
                    self.save();
                }
            }
            "remove_custom" => {
                let id = text("id");
                if let Some(c) = self.st.settings.custom_helpers.iter().find(|c| c.id == id) {
                    self.st.agents.forget(c.who());
                    self.seats.forget(c.who());
                    self.st.seats.forget(c.who());
                }
                self.st.settings.custom_helpers.retain(|c| c.id != id);
                self.save();
                self.play_along();
            }
            "custom_on" => {
                let id = text("id").to_string();
                if let Some(c) = self.st.settings.custom_helpers.iter_mut().find(|c| c.id == id) {
                    c.on = on;
                    self.save();
                }
            }
            "test_notice" => {
                if let Some(s) = Signal::from_event(text("id"), "done", Some("test"), "test") {
                    self.on_agent(&s, &Default::default());
                }
            }
            // Für Bilder und Prüfungen: ein Hook ohne Socket, auf- und zuklappen.
            "hook" => {
                if let Some(mut s) = Signal::from_hook(text("helper"), text("json").as_bytes()) {
                    if let Some(talk) = v["talk"].as_str() {
                        s.talk = notchi_core::agent::talk_id(Who::of(&s.who), talk);
                    }
                    s.at = v["at"].as_u64().unwrap_or(0);
                    let rex = serde_json::from_value::<crate::helper::Pane>(v["rex"].clone()).ok();
                    // Ohne Startzeit (Bilder): die des Prozesses selbst.
                    let proc = serde_json::from_value::<crate::proc::Proc>(v["proc"].clone())
                        .ok()
                        .or_else(|| crate::proc::Proc::of(i32::try_from(v["proc"]["pid"].as_i64()?).ok()?));
                    let mark = crate::helper::mark_of(&s, text("json").as_bytes());
                    let chain = serde_json::from_value(v["chain"].clone()).unwrap_or_default();
                    self.on_agent(&s, &crate::helper::Origin { rex, proc, mark, chain });
                }
            }
            // Ein Schritt eines eigenen Werkzeugs, wie ihn sein Befehl schickt; für die Bilder.
            "step" => {
                if let Some(s) = Signal::from_event(text("helper"), text("event"), v["session"].as_str(), text("folder")) {
                    let s = s.with_progress(v["progress"].as_str(), v["detail"].as_str());
                    self.on_agent(&s, &Default::default());
                }
            }
            "rex" => self.set_rex(on),
            // Swift fand kein Fenster zur Meldung.
            "agents_page" => self.open_agents_page(),
            "doors" => self.set_doors(&v["sessions"]),
            "doors_look" => self.look_at_doors(true),
            "several" => self.set_several(&v["value"]),
            "terminal_size" => self.terminal_size(v["w"].as_f64().unwrap_or(0.0) as f32, v["h"].as_f64().unwrap_or(0.0) as f32),
            "terminal_focus" => self.terminal_focus(on),
            "terminal_zoom" => self.set_rex_zoom(v["zoom"].as_i64().unwrap_or(0).clamp(-15, 15) as i32),
            "terminal_unavailable" => self.terminal_unavailable(),
            "open" => {
                if on {
                    self.expand();
                } else {
                    self.collapse();
                }
            }
            "dismiss" => {
                self.hud = None;
                if self.peek.take().is_some() {
                    self.release_pointer();
                }
            }
            _ => {}
        }
    }

    pub(super) fn on_link(&mut self, helper: Option<Helper>, on: bool) {
        let Some(h) = helper else { return };
        self.problem = None;
        let first = self.st.settings.agent_links == Default::default();
        if let Err(kind) = link::change(h, on, &self.exe) {
            self.problem = Some(match kind {
                NoticeKind::NotFound => notchi_core::tf!("No se encontró {}", "{} was not found", h.name()),
                _ => notchi_core::tf!("No se pudo conectar {}", "Could not connect {}", h.name()),
            });
        }
        self.refresh_links(false);
        // Mit dem ersten Helfer kommt seine Seite dazu.
        if on && first && self.st.settings.agent_links.get(h) {
            self.st.settings.pages.agents = true;
            self.save();
        }
        if !self.st.settings.agent_links.get(h) {
            self.st.agents.forget(Who::Built(h));
            self.seats.forget(Who::Built(h));
            self.st.seats.forget(Who::Built(h));
            self.st.usage.retain(|(u, _)| *u != h);
            self.play_along();
            self.look_at_doors(false);
        }
    }

    pub(super) fn net_news(&mut self, news: Option<notchi_core::sysnews::NetNews>) {
        if let Some(n) = news {
            self.tell_net(n);
        }
    }

    fn on_clip_image(&mut self, v: &Value) {
        let name = v["name"].as_str().unwrap_or("").to_string();
        if !self.clip_on || !self.st.settings.pages.clipboard || !self.st.settings.clip_images {
            self.delete_clip_files([name]);
            return;
        }
        let (w, h) = (v["w"].as_u64().unwrap_or(0) as u32, v["h"].as_u64().unwrap_or(0) as u32);
        let hash = v["hash"].as_u64().unwrap_or(0);
        self.add_clip_picture(w, h, hash, &name);
    }

    /// Ein gespeichertes Bild in den Verlauf; liefert seine Nummer.
    pub(super) fn add_clip_picture(&mut self, w: u32, h: u32, hash: u64, name: &str) -> u64 {
        let mut gone: Vec<String> = self.st.clips.images.iter().map(|c| c.name.clone()).chain([name.to_string()]).collect();
        // Die Kopie nur für die Meldung zählt nicht zum Verlauf: sonst würde sie
        // hinausgedrängt, solange die Meldung sie noch braucht.
        let temp = self
            .snip_temp
            .and_then(|t| self.st.clips.images.iter().position(|c| c.id == t))
            .map(|i| self.st.clips.images.remove(i));
        let id = self.st.clips.add_image(w, h, hash, name, clock::unix_now());
        self.st.clips.images.extend(temp);
        gone.retain(|n| !self.st.clips.images.iter().any(|c| c.name == *n));
        self.delete_clip_files(gone);
        self.save_clips();
        id
    }

    /// Größe und Vorhandensein der abgelegten Pfade neu erfragen.
    pub(super) fn refresh_shelf(&mut self) {
        let paths: Vec<String> = self.st.store.shelf.items.iter().map(|i| i.path.clone()).collect();
        if !paths.is_empty() {
            self.request(json!({ "do": "stat", "paths": paths }));
        }
    }

    fn on_shelf_stat(&mut self, v: &Value) {
        for s in v["items"].as_array().into_iter().flatten() {
            let Some(path) = s["path"].as_str() else { continue };
            let info = if s["missing"].as_bool().unwrap_or(false) {
                PathInfo::Missing
            } else if s["dir"].as_bool().unwrap_or(false) {
                PathInfo::Folder
            } else {
                PathInfo::File(s["size"].as_u64().unwrap_or(0))
            };
            let folder = matches!(info, PathInfo::Folder);
            if let Some(id) = self.st.store.shelf.items.iter().find(|i| i.path == path).map(|i| i.id) {
                if !matches!(info, PathInfo::Missing) && self.st.store.shelf.set_folder(id, folder) {
                    self.save_store();
                }
            }
            self.st.shelf_info.insert(path.to_string(), info);
        }
        // Was nach dem Hinausziehen verschoben wurde, verlässt die Ablage.
        let missing: Vec<u64> = self
            .st
            .store
            .shelf
            .items
            .iter()
            .filter(|i| matches!(self.st.shelf_info.get(&i.path), Some(PathInfo::Missing)))
            .map(|i| i.id)
            .collect();
        if self.st.store.shelf.remove_moved(&mut self.moved_watch, &missing) > 0 {
            self.save_store();
        }
    }

}

fn paths_of(v: &Value) -> Vec<String> {
    v["paths"].as_array().into_iter().flatten().filter_map(|p| p.as_str().map(String::from)).collect()
}

fn merge(into: &mut Value, from: &Value) {
    match (into, from) {
        (Value::Object(a), Value::Object(b)) => b.iter().for_each(|(k, v)| merge(a.entry(k.clone()).or_insert(Value::Null), v)),
        (a, b) => *a = b.clone(),
    }
}

/// Ohrhörer und Case; was fehlt, bleibt leer.
fn device_parts(v: &Value) -> Parts {
    let level = |k: &str| v[k].as_u64().map(|p| p.min(100) as u8);
    Parts { left: level("left"), right: level("right"), case: level("case") }
}

fn device_kind(v: &Value) -> DeviceKind {
    match v.as_str() {
        Some("mouse") => DeviceKind::Mouse,
        Some("keyboard") => DeviceKind::Keyboard,
        Some("headset") => DeviceKind::Headset,
        Some("gamepad") => DeviceKind::Gamepad,
        _ => DeviceKind::Other,
    }
}

/// Ausgeblendete Geräte in der einen Schreibweise der Adressen
/// (`aa-bb-cc-dd-ee-ff`); manche Stände kamen als `AA:BB:…`.
pub(super) fn canonical_hidden(s: &mut Settings) {
    for id in &mut s.devices.hidden {
        let Some(address) = id.strip_prefix("mac:") else { continue };
        let parts: Vec<&str> = address.split([':', '-']).collect();
        if parts.len() == 6 && parts.iter().all(|p| p.len() == 2 && p.bytes().all(|b| b.is_ascii_hexdigit())) {
            *id = format!("mac:{}", parts.join("-").to_ascii_lowercase());
        }
    }
}

/// Eine Sitzung, wie die Mac-App sie meldet.
pub(super) fn parse_media(s: &Value) -> MediaSession {
        let text = |k: &str| s[k].as_str().unwrap_or("").to_string();
        let flag = |k: &str| s[k].as_bool().unwrap_or(false);
        let number = |k: &str| s[k].as_f64().unwrap_or(0.0);
        let title = text("title");
        let artist = text("artist");
        MediaSession {
            track_key: MediaSession::make_track_key(&title, &artist, ""),
            app_id: text("app_id"),
            app_name: text("app_name"),
            untitled: title.trim().is_empty(),
            title: if title.trim().is_empty() { text("app_name") } else { title },
            artist,
            album: text("album"),
            art: None,
            art_color: None,
            timeline: Timeline {
                position_s: number("position"),
                duration_s: number("duration"),
                sampled_at: clock::mono() - number("age").max(0.0),
                playing: flag("playing"),
                rate: s["rate"].as_f64().filter(|r| *r > 0.0).unwrap_or(1.0),
            },
            can_prev: s["can_prev"].as_bool().unwrap_or(true),
            can_next: s["can_next"].as_bool().unwrap_or(true),
            can_play_pause: true,
            can_seek: s["can_seek"].as_bool().unwrap_or(number("duration") > 0.0),
            reported_video: flag("video"),
            video_pending: false,
        }
}

/// Die Gruppen mit ihrem Namen in den Einstellungen; die der KI-Helfer hat
/// keinen Schalter.
pub(super) const ANTIC_GROUPS: [(&str, Group); 9] = [
    ("celebrates", Group::Celebrates),
    ("worries", Group::Worries),
    ("notices", Group::Notices),
    ("lingers", Group::Lingers),
    ("petted", Group::Petted),
    ("music", Group::Music),
    ("keys", Group::Keys),
    ("calls", Group::Calls),
    ("helpers", Group::Helpers),
];

fn antic_group_of(key: &str) -> Option<Group> {
    ANTIC_GROUPS.iter().find(|(name, _)| *name == key).map(|(_, g)| *g)
}
