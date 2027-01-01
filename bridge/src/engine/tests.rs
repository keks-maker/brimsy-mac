//! Die Brücke von außen: Befehle rein, Zustand und Zeichnung raus.

use super::*;
use crate::state::PeekKind;
use notchi_core::agent::Act;
use notchi_core::panels::Kind;
use serde_json::{json, Value};
use std::sync::MutexGuard;

/// Umgebungsvariablen und Uhr gelten für den ganzen Prozess.
static ENV: Mutex<()> = Mutex::new(());

pub(super) struct Sandbox {
    pub(super) dir: PathBuf,
    _lock: MutexGuard<'static, ()>,
}

impl Sandbox {
    pub(super) fn new(name: &str) -> Self {
        let lock = ENV.lock().unwrap_or_else(PoisonError::into_inner);
        let dir = std::env::temp_dir().join(format!("brimsy-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("claude")).unwrap();
        std::env::set_var("BRIMSY_HOME", &dir);
        std::env::set_var("CLAUDE_CONFIG_DIR", dir.join("claude"));
        std::env::remove_var("CODEX_HOME");
        // Eine vorhandene Installation: die Extras sind an.
        std::fs::write(dir.join("bridge.json"), "{}").unwrap();
        Self { dir, _lock: lock }
    }

    pub(super) fn engine(&self) -> Engine {
        clock::set(100.0, 0.0);
        // Die Sprache gilt für den ganzen Prozess, und die Tests der Vorlage
        // erwarten ihre eigene.
        let mut e = Engine::new("/x/Brimsy".into(), "es", Arc::new(|| {}));
        // Eben angemeldet: sonst verdrängt je nach Uhrzeit des Rechners die
        // Trink-Erinnerung, was ein Test erwartet.
        e.presence = notchi_core::water::Presence::new(Some(clock::local_now()));
        e
    }
}

impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}

pub(super) fn hook(e: &mut Engine, session: &str, rest: &str) {
    let json = format!(r#"{{"session_id":"{session}","cwd":"/w/{session}",{rest}}}"#);
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json }));
}

pub(super) fn run(e: &mut Engine, from: f64, secs: f64) -> Frame {
    let mut f = Frame::default();
    let mut t = from;
    while t < from + secs {
        f = e.frame(t, 0.0, 0.0);
        t += 1.0 / 60.0;
    }
    f
}

#[test]
fn hooks_on_move_the_figures_and_off_restores_the_file() {
    let sb = Sandbox::new("round");
    let path = sb.dir.join("claude/settings.json");
    let before = "{\n    \"model\": \"opus\",\n    \"hooks\": {\"Stop\": [{\"hooks\": [{\"type\":\"command\",\"command\":\"other\"}]}]}\n}\n";
    std::fs::write(&path, before).unwrap();
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "link", "helper": "claude", "on": true }));
    let on = std::fs::read_to_string(&path).unwrap();
    assert!(on.contains("\"--helper\",\"claude\"") && on.contains("other"), "{on}");
    assert!(e.st.settings.agent_links.get(Helper::Claude));
    assert_eq!(std::fs::read_to_string(sb.dir.join("claude/settings.before-brimsy.json")).unwrap(), before);

    e.command(&json!({ "cmd": "set", "settings": { "agents": { "show": "Always" } } }));
    hook(&mut e, "a", r#""hook_event_name":"UserPromptSubmit""#);
    hook(&mut e, "b", r#""hook_event_name":"PreToolUse","tool_name":"Edit""#);
    hook(&mut e, "c", r#""hook_event_name":"PreToolUse","tool_name":"Read""#);
    run(&mut e, 101.0, 2.0);
    let acts: Vec<Act> = e.st.agents.all(103.0).map(|a| a.2).collect();
    assert_eq!(acts, [Act::Think, Act::Write, Act::Read]);
    assert_eq!(e.crowd.seats(103.0).count(), 3);
    hook(&mut e, "b", r#""hook_event_name":"Notification","notification_type":"permission_prompt""#);
    let f = run(&mut e, 104.0, 1.0);
    assert!(e.peek.is_some() && f.h > CLOSED_H, "Meldung: wartet");
    assert!(e.st.agents.all(105.0).any(|a| a.2 == Act::Wait));
    for s in ["a", "b", "c"] {
        hook(&mut e, s, r#""hook_event_name":"SessionEnd""#);
    }
    run(&mut e, 120.0, 4.0);
    assert!(e.crowd.is_empty());

    e.command(&json!({ "cmd": "link", "helper": "claude", "on": false }));
    assert_eq!(std::fs::read_to_string(&path).unwrap(), before);
}

#[test]
fn without_a_settings_file_off_leaves_none() {
    let sb = Sandbox::new("nofile");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "link", "helper": "claude", "on": true }));
    assert!(sb.dir.join("claude/settings.json").is_file());
    e.command(&json!({ "cmd": "link", "helper": "claude", "on": false }));
    assert!(!sb.dir.join("claude/settings.json").exists());
}

#[test]
fn an_unreadable_file_stays_and_is_reported() {
    let sb = Sandbox::new("broken");
    let path = sb.dir.join("claude/settings.json");
    std::fs::write(&path, "{ kaputt").unwrap();
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "link", "helper": "claude", "on": true }));
    assert!(e.problem.is_some() && !e.st.settings.agent_links.get(Helper::Claude));
    assert_eq!(std::fs::read_to_string(&path).unwrap(), "{ kaputt");
}

#[test]
fn idle_shows_no_frames_and_the_pointer_opens_and_closes() {
    let sb = Sandbox::new("hover");
    let mut e = sb.engine();
    let f = run(&mut e, 100.0, 2.0);
    assert_eq!((f.fps, f.h, f.open), (0.0, CLOSED_H, 0));
    assert!(f.next_wake > 102.0);
    e.pointer_move(Some(Point::new(50.0, 10.0)));
    let f = run(&mut e, 102.0, 1.5);
    assert!(f.open == 1 && f.h > CLOSED_H);
    assert!(!e.canvas[0].cmds.is_empty());
    e.pointer_move(None);
    let f = run(&mut e, 104.0, 2.0);
    assert_eq!((f.open, f.h, f.fps), (0, CLOSED_H, 0.0));
}

#[test]
fn a_resting_figure_appears_sleeps_and_greets() {
    let sb = Sandbox::new("rest");
    let mut e = sb.engine();
    assert_eq!(e.frame(100.0, 0.0, 30.0).resting, 0);
    assert_eq!(e.frame(200.0, 0.0, 95.0).resting, 1);
    let f = e.frame(300.0, 0.0, 195.0);
    assert!(f.resting == 1 && e.st.mascot.as_ref().unwrap().asleep(300.0));
    e.input_activity();
    assert!(e.st.mascot.as_ref().is_some_and(|m| m.greeting()));
}

#[test]
fn closed_it_stays_within_its_width() {
    let sb = Sandbox::new("width");
    let mut e = sb.engine();
    e.set_max_width(80.0);
    let f = run(&mut e, 100.0, 1.0);
    assert_eq!(f.w, FIGURE_W + 20.0, "nur die Figur");
    // Vier Sitzungen in ±133 Punkten: kleiner, aber alle da.
    e.set_max_width(266.0);
    e.command(&json!({ "cmd": "set", "settings": { "agents": { "show": "Always" } } }));
    for id in ["a", "b", "c", "d"] {
        e.command(&json!({ "cmd": "hook", "helper": "claude",
            "json": format!(r#"{{"session_id":"{id}","cwd":"/w/{id}","hook_event_name":"PreToolUse","tool_name":"Edit"}}"#) }));
    }
    let f = run(&mut e, 101.0, 3.0);
    assert!(e.crowd.seats(104.0).count() == 4 && e.crowd.width() > 246.0);
    assert!(f.w <= 266.0, "{}", f.w);
    assert!(draw::fit(246.0, 4, 0).0 == 4 && !texts(&e).contains("+1"));
    // Offen darf sie breiter sein.
    e.command(&json!({ "cmd": "open", "on": true }));
    assert!(run(&mut e, 110.0, 1.5).w > 266.0);
}

#[test]
fn keys_only_in_a_field_and_escape_or_outside_always_close() {
    let sb = Sandbox::new("keys");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "planner" }));
    let f = run(&mut e, 100.0, 1.0);
    assert_eq!((f.open, f.wants_keys), (1, 0), "der Planer allein nimmt die Tastatur nicht");
    e.text_focus = true;
    e.input.focused = Some(crate::ui::wid("planner.day.add"));
    e.st.ui.planner.day_buf = "halb getippt".into();
    e.command(&json!({ "cmd": "outside" }));
    let f = run(&mut e, 102.0, 1.5);
    assert_eq!((f.open, f.wants_keys, f.h), (0, 0, CLOSED_H));
    e.command(&json!({ "cmd": "planner" }));
    assert_eq!(e.st.ui.planner.day_buf, "halb getippt");
    e.text_focus = true;
    e.command(&json!({ "cmd": "key", "key": "escape" }));
    assert!(!e.expanded && !e.text_focus && !e.planner_open);
}

pub(super) fn requests(e: &mut Engine) -> Vec<serde_json::Value> {
    serde_json::from_str(&e.take_requests()).unwrap()
}

/// Mit allen Seiten, offen auf `page`.
pub(super) fn open_on(e: &mut Engine, page: &str) -> Frame {
    e.command(&json!({ "cmd": "open", "on": true }));
    e.command(&json!({ "cmd": "page", "page": page }));
    run(e, 200.0, 1.5)
}

pub(super) fn texts(e: &Engine) -> String {
    String::from_utf8_lossy(&e.canvas[0].text).into_owned()
}

#[test]
fn every_page_draws() {
    let sb = Sandbox::new("pages");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "devices": true } } }));
    for page in ["music", "pomodoro", "water", "shelf", "todo", "devices", "clipboard", "agents"] {
        let f = open_on(&mut e, page);
        assert!(f.open == 1 && f.h > 100.0, "{page}");
        assert!(e.canvas[0].cmds.len() > 10, "{page}");
    }
    e.command(&json!({ "cmd": "planner" }));
    let f = run(&mut e, 210.0, 1.5);
    assert!(f.wants_keys == 0 && f.w > 700.0);
}

#[test]
fn media_from_the_mac_is_shown_and_controlled() {
    let sb = Sandbox::new("media");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "media", "session": { "app_id": "com.apple.Music", "app_name": "Music",
        "title": "Song", "artist": "Band", "duration": 200.0, "position": 10.0, "playing": true } }));
    let key = e.st.media.as_ref().unwrap().track_key.clone();
    e.put_image("art", &key, 2, 2, vec![255; 16]);
    open_on(&mut e, "music");
    assert!(texts(&e).contains("Song") && !e.canvas[0].images.is_empty());
    requests(&mut e);
    e.st.cmd(crate::commands::Command::Media(crate::commands::MediaCmd::Seek(100.0)));
    run(&mut e, 202.0, 0.1);
    assert!(requests(&mut e).iter().any(|r| r["do"] == "media" && r["cmd"] == "seek" && r["s"] == 100.0));
    e.command(&json!({ "cmd": "media" }));
    assert!(e.st.media.is_none());
}

#[test]
fn water_counts_and_is_saved() {
    let sb = Sandbox::new("water");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "drink" }));
    let text = std::fs::read_to_string(sb.dir.join("data.json")).unwrap();
    assert!(text.contains("\"water\""), "{text}");
    assert_eq!(e.st.store.water.len(), 1);
}

#[test]
fn a_finished_pomodoro_is_told_and_leaves_again() {
    let sb = Sandbox::new("pomo");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "sound": true, "open_on_end": true } } }));
    clock::set(100.0, 1_800_000_000.0);
    e.st.pomodoro.toggle(clock::wall());
    let f = e.frame(100.5, 1_800_000_000.0, 0.0);
    assert!(f.next_wake > 0.0);
    let f = e.frame(161.0, 1_800_000_061.0, 0.0);
    assert!(f.open == 0 && alarm(&e) == Some(PeekKind::PhaseOver));
    assert!(requests(&mut e).iter().any(|r| r["do"] == "sound"));
    let f = e.frame(182.0, 1_800_000_082.0, 0.0);
    assert!(f.open == 0 && alarm(&e).is_none());
}

#[test]
fn a_task_is_added_by_typing_and_due_ones_report() {
    let sb = Sandbox::new("todo");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "planner" }));
    run(&mut e, 100.0, 1.0);
    let today = notchi_core::datetime::Date::of(&clock::local_now());
    e.st.store.todo.add("Alt", Some(today), clock::local_now());
    let id = e.st.store.todo.tasks.last().unwrap().id;
    e.st.store.todo.set_time(id, Some(0));
    e.command(&json!({ "cmd": "open", "on": false }));
    e.last_minute = None;
    let f = run(&mut e, 102.0, 1.0);
    assert!(matches!(e.peek, Some(PeekKind::Task(t)) if t == id) && f.h > CLOSED_H);
}

#[test]
fn the_shelf_takes_paths_and_never_touches_the_files() {
    let sb = Sandbox::new("shelf");
    let file = sb.dir.join("a.txt");
    std::fs::write(&file, "x").unwrap();
    let path = file.to_string_lossy().into_owned();
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "drag_enter", "paths": [path] }));
    assert!(requests(&mut e).iter().any(|r| r["do"] == "drag_accept" && r["ok"] == true));
    e.command(&json!({ "cmd": "drop", "paths": [path] }));
    assert_eq!(e.st.store.shelf.items.len(), 1);
    let id = e.st.store.shelf.items[0].id;
    e.st.cmd(crate::commands::Command::Shelf(crate::commands::ShelfCmd::Remove(vec![id])));
    run(&mut e, 100.0, 0.2);
    assert!(e.st.store.shelf.items.is_empty() && file.is_file());
}

#[test]
fn clipboard_stays_in_memory_unless_asked_to_keep() {
    let sb = Sandbox::new("clip");
    let mut e = sb.engine();
    let file = sb.dir.join("clipboard.json");
    e.command(&json!({ "cmd": "clip_text", "text": "vorher" }));
    assert!(e.st.clips.items.is_empty(), "ab Werk aus");
    e.command(&json!({ "cmd": "clip_enabled", "on": true }));
    e.command(&json!({ "cmd": "clip_text", "text": "geheim" }));
    assert_eq!(e.st.clips.items.len(), 1);
    assert!(!file.exists());
    e.command(&json!({ "cmd": "set", "settings": { "keep_clipboard": true } }));
    assert!(std::fs::read_to_string(&file).unwrap().contains("geheim"));
    e.command(&json!({ "cmd": "set", "settings": { "keep_clipboard": false } }));
    assert!(!file.exists());
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "clipboard": false } } }));
    e.command(&json!({ "cmd": "clip_text", "text": "zwei" }));
    assert_eq!(e.st.clips.items.len(), 1);
}

#[test]
fn notices_follow_their_switches() {
    let sb = Sandbox::new("notice");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "headphones", "name": "Buds" }));
    assert!(matches!(e.peek, Some(PeekKind::Gear { .. })));
    e.command(&json!({ "cmd": "dismiss" }));
    e.command(&json!({ "cmd": "set", "settings": { "notices": { "headphones": false } } }));
    e.command(&json!({ "cmd": "headphones", "name": "Buds" }));
    assert!(e.peek.is_none());
    // Der erste Stand ist keine Nachricht.
    e.command(&json!({ "cmd": "volume", "level": 0.5 }));
    assert!(e.hud.is_none());
    e.command(&json!({ "cmd": "volume", "level": 0.7 }));
    assert!(e.hud.is_some());
    e.command(&json!({ "cmd": "capslock", "on": false }));
    e.command(&json!({ "cmd": "capslock", "on": true }));
    assert!(matches!(e.hud, Some(crate::state::HudKind::CapsLock(true))));
    e.command(&json!({ "cmd": "dismiss" }));
    e.command(&json!({ "cmd": "power", "percent": 90, "has_battery": true, "ac_online": true }));
    e.command(&json!({ "cmd": "power", "percent": 90, "has_battery": true, "ac_online": false }));
    assert!(matches!(e.peek, Some(PeekKind::Charger { charging: false, .. })));
}

#[test]
fn a_lost_connection_is_told_after_a_moment() {
    let sb = Sandbox::new("net");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "network", "online": true }));
    e.command(&json!({ "cmd": "network", "online": false }));
    assert!(e.peek.is_none());
    run(&mut e, 100.0, 4.0);
    assert!(matches!(e.peek, Some(PeekKind::Network { online: false, .. })));
}

#[test]
fn the_calendar_asks_for_its_days_and_shows_events() {
    let sb = Sandbox::new("cal");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "calendar" }));
    run(&mut e, 100.0, 1.0);
    assert!(requests(&mut e).iter().any(|r| r["do"] == "agenda"));
    let today = notchi_core::datetime::Date::of(&clock::local_now());
    e.command(&json!({ "cmd": "agenda", "events": [{ "day": today, "time": 600, "title": "Zahnarzt" }] }));
    run(&mut e, 101.0, 1.0);
    assert!(texts(&e).contains("Zahnarzt"), "{}", texts(&e));
}

#[test]
fn device_batteries_show_when_the_page_is_on() {
    let sb = Sandbox::new("dev");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "devices": true } } }));
    assert!(requests(&mut e).iter().any(|r| r["do"] == "devices"));
    e.command(&json!({ "cmd": "devices", "readings": [{ "id": "1", "name": "Magic Mouse", "kind": "mouse", "percent": 8 }] }));
    assert_eq!(e.st.devices.all().len(), 1);
    assert!(matches!(e.peek, Some(PeekKind::LowBattery { .. })));
}

#[test]
fn low_battery_waits_after_waking_and_skips_hidden_devices() {
    let sb = Sandbox::new("dev-quiet");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "devices": true }, "devices": { "hidden": ["mac:2"] } } }));
    let readings = |id: &str| json!({ "cmd": "devices", "readings": [{ "id": id, "name": "Maus", "kind": "mouse", "percent": 8 }] });
    e.command(&readings("2"));
    assert!(e.peek.is_none(), "ausgeblendet");
    e.command(&json!({ "cmd": "resumed" }));
    e.command(&readings("1"));
    assert!(e.peek.is_none(), "eben aufgewacht");
    requests(&mut e);
    let f = e.frame(clock::mono(), 0.0, 0.0);
    assert!(f.next_wake > 0.0 && f.next_wake <= clock::mono() + 11.0);
    assert!(requests(&mut e).iter().all(|r| r["do"] != "devices"), "noch in der Ruhezeit");
    e.frame(clock::mono() + 11.0, 0.0, 0.0);
    assert!(requests(&mut e).iter().any(|r| r["do"] == "devices"), "einmal nach der Ruhezeit");
    e.frame(clock::mono() + 1.0, 0.0, 0.0);
    assert!(requests(&mut e).iter().all(|r| r["do"] != "devices"), "nur einmal");
    clock::age(11.0);
    e.command(&readings("1"));
    assert!(matches!(e.peek, Some(PeekKind::LowBattery { .. })));
}

#[test]
fn copied_images_do_not_survive_quitting_unless_the_history_is_kept() {
    let sb = Sandbox::new("clips");
    let dir = sb.dir.join("cache/clips");
    let old = sb.dir.join("clips");
    let put = |e: &mut Engine, name: &str| {
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join(name), b"x").unwrap();
        e.command(&json!({ "cmd": "clip_image", "name": name, "w": 4, "h": 4, "hash": 7 }));
    };
    let mut e = sb.engine();
    // Ausgeschaltet kommt nichts an, auch die Datei bleibt nicht.
    put(&mut e, "a.png");
    assert!(e.st.clips.images.is_empty() && !dir.join("a.png").exists());
    e.command(&json!({ "cmd": "clip_enabled", "on": true }));
    put(&mut e, "a.png");
    assert_eq!(e.st.clips.images.len(), 1);
    e.command(&json!({ "cmd": "quit" }));
    assert!(!dir.exists(), "nach dem Beenden liegt nichts mehr da");

    // Nach einem Absturz räumt der Start auf, auch den alten Ort.
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::create_dir_all(&old).unwrap();
    std::fs::write(dir.join("rest.png"), b"x").unwrap();
    let mut e = sb.engine();
    e.clean_clips();
    assert!(!dir.exists() && !old.exists());

    // Mit gespeichertem Verlauf bleibt, was darin steht.
    e.command(&json!({ "cmd": "set", "settings": { "keep_clipboard": true } }));
    e.command(&json!({ "cmd": "clip_enabled", "on": true }));
    put(&mut e, "b.png");
    std::fs::write(dir.join("fremd.png"), b"x").unwrap();
    e.command(&json!({ "cmd": "quit" }));
    assert!(dir.join("b.png").exists() && !dir.join("fremd.png").exists());
    let mut e = sb.engine();
    e.clean_clips();
    assert_eq!(e.st.clips.images.len(), 1);
}

fn state(e: &mut Engine) -> serde_json::Value {
    serde_json::from_str(&e.state_json()).unwrap()
}

#[test]
fn shortcuts_are_saved_as_words_move_and_go_away() {
    let sb = Sandbox::new("keys");
    let mut e = sb.engine();
    assert_eq!(state(&mut e)["settings"]["shortcuts"], json!({}), "ab Werk keine");
    e.command(&json!({ "cmd": "shortcut", "action": "open", "keys": "Ctrl+Alt+N" }));
    e.command(&json!({ "cmd": "shortcut", "action": "page.water", "keys": "Alt+Win+W" }));
    // Ein Kürzel, das gängige Mac-Befehle stört (eine Sondertaste), wird nicht genommen.
    e.command(&json!({ "cmd": "shortcut", "action": "dnd", "keys": "Win+C" }));
    // Dieselben Tasten ziehen zur neuen Aktion um.
    e.command(&json!({ "cmd": "shortcut", "action": "timer", "keys": "Ctrl+Alt+N" }));
    assert_eq!(state(&mut e)["settings"]["shortcuts"], json!({ "timer": "Ctrl+Alt+N", "page.water": "Alt+Win+W" }));
    e.command(&json!({ "cmd": "shortcut", "action": "timer", "keys": null }));
    assert_eq!(state(&mut e)["settings"]["shortcuts"], json!({ "page.water": "Alt+Win+W" }));
    e.command(&json!({ "cmd": "action", "name": "page.water" }));
    assert_eq!(e.mode(), Mode::Open(PageKind::Water));
    e.command(&json!({ "cmd": "action", "name": "page.water" }));
    assert_eq!(e.mode(), Mode::Closed, "noch einmal schließt");
    e.command(&json!({ "cmd": "action", "name": "new_task" }));
    assert_eq!(e.mode(), Mode::Open(PageKind::Todo));
    assert!(run(&mut e, 100.0, 0.3).wants_keys == 1, "das Feld hat die Tastatur");
}

#[test]
fn a_section_resets_and_comes_back() {
    let sb = Sandbox::new("reset");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "scale": 1.4, "water": { "goal_ml": 3000 } } }));
    let before = state(&mut e)["settings"].clone();
    e.command(&json!({ "cmd": "reset", "keys": ["water"] }));
    assert_eq!(e.st.settings.water.goal_ml, 1500);
    assert_eq!(e.st.settings.scale, 1.4, "nur dieser Abschnitt");
    e.command(&json!({ "cmd": "reset", "keys": ["water"], "from": before }));
    assert_eq!(e.st.settings.water.goal_ml, 3000);
    e.command(&json!({ "cmd": "set", "settings": { "scale": 7.0 } }));
    assert_eq!(e.st.settings.scale, 1.6, "Größe 80 bis 160 %");
    e.command(&json!({ "cmd": "set", "settings": { "scale": 0.1 } }));
    assert_eq!(e.st.settings.scale, 0.8);
}

#[test]
fn the_shape_takes_the_style_and_follows_rusty_files() {
    let sb = Sandbox::new("look");
    let mut e = sb.engine();
    let f = run(&mut e, 100.0, 0.1);
    assert_eq!((f.glass, f.light), (0, 0));
    for (style, glass, light) in [("Light", 0, 1), ("Frost", 1, 0), ("Liquid", 2, 0), ("Smoke", 0, 0)] {
        e.command(&json!({ "cmd": "set", "settings": { "style": style } }));
        e.command(&json!({ "cmd": "appearance", "dark": true }));
        let f = run(&mut e, 101.0, 0.1);
        assert_eq!((f.glass, f.light), (glass, light), "{style}");
    }
    let rusty = json!({ "cmd": "rusty", "dark": false, "material": "solid", "accent": "#FF8800", "surface": 60 });
    e.command(&rusty);
    assert_eq!(run(&mut e, 102.0, 0.1).light, 0, "nur auf Wunsch");
    e.command(&json!({ "cmd": "set", "settings": { "follow_rusty_alone": true } }));
    assert_eq!(run(&mut e, 103.0, 0.1).light, 1);
    assert!(e.canvas[0].accent.is_some());
    e.command(&json!({ "cmd": "rusty", "dark": true, "material": "glass", "surface": 50 }));
    let f = run(&mut e, 104.0, 0.1);
    assert_eq!((f.glass, f.light), (2, 0), "Glas ist Liquid Glass");
    e.command(&json!({ "cmd": "rusty", "dark": true, "material": "finder" }));
    assert_eq!(run(&mut e, 105.0, 0.1).glass, 1);
}

#[test]
fn minimal_real_notch_and_stepping_aside_change_the_shape() {
    let sb = Sandbox::new("shape");
    let mut e = sb.engine();
    let f = run(&mut e, 100.0, 1.0);
    assert_eq!((f.body_w, f.body_h), (CLOSED_W, CLOSED_H));
    e.command(&json!({ "cmd": "set", "settings": { "minimal": true } }));
    assert!(run(&mut e, 101.0, 2.0).body_h < 7.0, "eine dünne Linie");
    e.command(&json!({ "cmd": "set", "settings": { "minimal": false } }));
    e.command(&json!({ "cmd": "cutout", "w": 180.0, "h": 32.0 }));
    let f = run(&mut e, 103.0, 2.0);
    assert!((f.body_w - (180.0 + 2.0 * 64.0)).abs() < 1.0, "Platz links und rechts: {}", f.body_w);
    e.command(&json!({ "cmd": "open", "on": true }));
    let f = run(&mut e, 105.0, 2.0);
    assert!((f.body_h - (pages::PAGE_H + 32.0)).abs() < 1.0, "der Inhalt liegt unter der Aussparung");
    e.command(&json!({ "cmd": "open" }));
    e.command(&json!({ "cmd": "cutout" }));
    run(&mut e, 107.0, 1.0);
    // Umschalt nahe der Notch: sie weicht und kommt wieder.
    e.command(&json!({ "cmd": "aside_input", "key": true, "near": true }));
    let f = run(&mut e, 108.0, 2.0);
    assert_eq!(f.away, 1);
    assert!(f.body_h < 5.0 && f.aside_watch == 1);
    e.command(&json!({ "cmd": "aside_input" }));
    assert_eq!(run(&mut e, 110.0, 2.0).away, 0);
}

#[test]
fn sounds_login_question_and_keyboard_language() {
    let sb = Sandbox::new("misc");
    let mut e = sb.engine();
    requests(&mut e);
    e.command(&json!({ "cmd": "set", "settings": { "alert_sound": "Marimba" } }));
    let sound = requests(&mut e).into_iter().find(|r| r["do"] == "sound").expect("Probeton");
    let path = sound["path"].as_str().unwrap().to_string();
    assert!(path.ends_with("Marimba-FocusDone.wav") && std::fs::read(&path).unwrap().starts_with(b"RIFF"));
    e.command(&json!({ "cmd": "set", "settings": { "alert_sound": "Off" } }));
    assert!(requests(&mut e).iter().all(|r| r["do"] != "sound"), "keiner");

    e.command(&json!({ "cmd": "login_state", "on": false }));
    assert_eq!(e.mode(), Mode::Peek(PeekKind::AskAutostart));
    run(&mut e, 100.0, 0.3);
    assert!(requests(&mut e).iter().all(|r| r["do"] != "login"), "nichts ohne Ja");
    e.st.cmd(crate::commands::Command::AnswerAutostart(false));
    run(&mut e, 100.5, 0.3);
    assert!(e.st.settings.autostart_asked && requests(&mut e).iter().all(|r| r["do"] != "login"));
    e.command(&json!({ "cmd": "dismiss" }));
    e.command(&json!({ "cmd": "login_state", "on": false }));
    assert_eq!(e.mode(), Mode::Closed, "nur einmal gefragt");

    e.command(&json!({ "cmd": "language", "short": "DE", "layout": "Deutsch" }));
    assert!(matches!(e.mode(), Mode::Hud(crate::state::HudKind::Language { .. })));
}

#[test]
fn a_break_to_move_is_offered_after_long_sitting() {
    let sb = Sandbox::new("move");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "moves": { "on": true, "every_min": 20 }, "mascot": false } }));
    // Minute für Minute am Rechner.
    let mut t = 1000.0;
    for minute in 0..30u8 {
        e.st.local.minute = minute;
        e.last_minute = None;
        clock::set(t, 0.0);
        e.check_minute();
        t += 60.0;
        if e.mode() == Mode::Peek(PeekKind::Move) {
            assert!(minute >= 20);
            return;
        }
    }
    panic!("keine Erinnerung");
}

#[test]
fn a_hud_shows_although_the_last_frame_is_long_ago() {
    let sb = Sandbox::new("stale");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "volume", "level": 0.2, "muted": false }));
    run(&mut e, 100.0, 0.5);
    clock::age(600.0);
    e.command(&json!({ "cmd": "volume", "level": 0.6, "muted": false }));
    let f = e.frame(clock::mono() + 0.1, 0.0, 0.0);
    assert!(matches!(e.mode(), Mode::Hud(_)), "die Anzeige ist noch da");
    assert!(f.next_wake > 100.0);
}

#[test]
fn a_damaged_settings_file_is_set_aside_and_never_overwritten() {
    let sb = Sandbox::new("broken");
    std::fs::write(sb.dir.join("settings.json"), "{ \"scale\": 1.3,, kaputt").unwrap();
    let mut e = sb.engine();
    for scale in [1.1, 1.2, 1.3] {
        e.command(&json!({ "cmd": "set", "settings": { "scale": scale } }));
    }
    let kept = std::fs::read_dir(&sb.dir)
        .unwrap()
        .flatten()
        .any(|f| std::fs::read_to_string(f.path()).is_ok_and(|t| t.contains("kaputt")));
    assert!(kept, "die beschädigte Datei liegt noch da");
}

#[test]
fn waking_up_quiets_the_network_and_reads_the_clock_again() {
    let sb = Sandbox::new("wake");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "network", "online": true }));
    requests(&mut e);
    e.command(&json!({ "cmd": "resumed" }));
    assert!(requests(&mut e).iter().any(|r| r["do"] == "devices"));
    e.command(&json!({ "cmd": "network", "online": false }));
    // Wie im Original geht ein Verlust nicht verloren, er wird erst nach der Ruhe gemeldet.
    let wait = e.net.due().unwrap() - crate::clock::mono();
    assert!(wait > notchi_core::sysnews::RESUME_QUIET_S, "nach dem Aufwachen noch keine Meldung: {wait}");
}

fn unix(y: i32, mo: i32, d: i32, h: i32, mi: i32) -> f64 {
    // SAFETY: `tm` ist nur Zahlen und ein Zeiger, den niemand liest.
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    (tm.tm_year, tm.tm_mon, tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_isdst) = (y - 1900, mo - 1, d, h, mi, -1);
    unsafe { libc::mktime(&mut tm) as f64 }
}

#[test]
fn midnight_and_daylight_saving_keep_the_day_and_the_clock() {
    // Die Zeitzone gilt für den ganzen Prozess: dieser Test läuft deshalb in
    // einem eigenen und stört keinen anderen.
    if std::env::var_os("BRIMSY_TZ_CHILD").is_none() {
        let status = std::process::Command::new(std::env::current_exe().unwrap())
            .args(["--exact", "engine::tests::midnight_and_daylight_saving_keep_the_day_and_the_clock"])
            .env("TZ", "Europe/Berlin")
            .env("BRIMSY_TZ_CHILD", "1")
            .output()
            .unwrap();
        let out = String::from_utf8_lossy(&status.stdout);
        assert!(status.status.success() && out.contains("1 passed"), "{out}");
        return;
    }
    let sb = Sandbox::new("time");
    let mut e = sb.engine();
    let at = |e: &mut Engine, wall: f64| {
        e.frame(200.0, wall, 0.0);
        (e.st.local.day, e.st.local.hour, e.st.local.minute)
    };
    e.drink();
    assert_eq!(at(&mut e, unix(2026, 12, 31, 23, 59)), (31, 23, 59));
    assert_eq!(at(&mut e, unix(2026, 12, 31, 23, 59) + 60.0), (1, 0, 0));
    // Sommerzeit: auf 1:59 folgt 3:00, derselbe Tag.
    assert_eq!(at(&mut e, unix(2027, 3, 28, 1, 59) + 60.0), (28, 3, 0));
    // Winterzeit: die Stunde ab 2 Uhr kommt zweimal.
    let twice = unix(2027, 10, 31, 1, 59) + 60.0;
    assert_eq!(at(&mut e, twice), (31, 2, 0));
    assert_eq!(at(&mut e, twice + 3600.0), (31, 2, 0));
}

#[test]
fn a_task_of_the_planner_is_due_on_its_day_only() {
    let sb = Sandbox::new("plan");
    std::fs::write(
        sb.dir.join("data.json"),
        r#"{"version":3,"todo":{"tasks":[{"id":1,"title":"x","date":"2026-12-31","time":1439,"list":1}],"next_id":2}}"#,
    )
    .unwrap();
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "action", "name": "planner" }));
    assert_eq!(e.mode(), Mode::Planner);
    e.command(&json!({ "cmd": "action", "name": "planner" }));
    let minute = |e: &mut Engine, wall: f64| {
        e.frame(300.0, wall, 0.0);
        e.last_minute = None;
        e.check_minute();
        e.mode()
    };
    assert_eq!(minute(&mut e, unix(2026, 12, 31, 23, 0)), Mode::Closed);
    assert!(matches!(minute(&mut e, unix(2026, 12, 31, 23, 59)), Mode::Peek(PeekKind::Task(_))));
}

#[test]
fn a_step_of_a_helper_shows_out_of_the_rest_after_a_long_still_time() {
    let sb = Sandbox::new("glance");
    for show in ["Glances", "Always"] {
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "set", "settings": { "agents": { "show": show } } }));
        let mut t = 100.0;
        while t < 140.0 {
            e.frame(t, 0.0, 500.0);
            t += 0.1;
        }
        clock::age(600.0);
        hook(&mut e, "a", r#""hook_event_name":"PreToolUse","tool_name":"Edit""#);
        e.frame(clock::mono() + 1.0, 0.0, 0.0);
        assert!(e.st.visits.showing().is_some() || !e.crowd.is_empty(), "{show}");
    }
}

#[test]
fn the_mac_starts_with_always_and_the_first_helper_brings_its_page() {
    let sb = Sandbox::new("macdef");
    let mut e = sb.engine();
    assert_eq!(e.st.settings.agents.show, notchi_core::settings::AgentShow::Always);
    assert!(!e.st.settings.pages.agents);
    e.command(&json!({ "cmd": "link", "helper": "claude", "on": true }));
    assert!(e.st.settings.pages.agents);
    // Wer die Seite ausschaltet, behält das beim nächsten Helfer.
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "agents": false }, "agents": { "show": "Glances" } } }));
    e.command(&json!({ "cmd": "link", "helper": "codex", "on": true }));
    assert!(!e.st.settings.pages.agents);
    assert_eq!(sb.engine().st.settings.agents.show, notchi_core::settings::AgentShow::Glances, "gespeichert bleibt");
}

fn claude(e: &mut Engine, session: &str, event: &str) {
    hook(e, session, &format!(r#""hook_event_name":"{event}","tool_name":"Edit""#));
}

fn seat_looks(e: &mut Engine, sessions: &[&str]) -> Vec<(MascotKind, MascotTint)> {
    sessions
        .iter()
        .map(|s| {
            let id = notchi_core::agent::hash(s);
            let seat = e.seats.of(id).expect(s);
            let base = e.st.settings.mascot_look(Some(seat.who));
            let l = notchi_core::seats::figure(base, seat.slot);
            (l.kind, l.tint)
        })
        .collect()
}

use notchi_core::settings::{MascotKind, MascotTint};
use notchi_core::agent_hooks::Helper;

#[test]
fn every_session_keeps_its_own_mascot_until_it_ends() {
    use MascotKind::{Buh, Kero, Michi, Ollie, Pixel};
    let sb = Sandbox::new("seats");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "agent_mascot", "helper": "claude", "on": true, "kind": "Michi", "tint": "Own" }));
    for s in ["a", "b", "c", "d", "e"] {
        claude(&mut e, s, "PreToolUse");
    }
    let own = MascotTint::Own;
    assert_eq!(
        seat_looks(&mut e, &["a", "b", "c", "d", "e"]),
        [(Michi, own), (Pixel, own), (Buh, own), (Kero, own), (Ollie, own)]
    );
    // Fertig ist nicht beendet; beendet gibt die Figur frei, die anderen bleiben.
    claude(&mut e, "a", "Stop");
    claude(&mut e, "b", "SessionEnd");
    claude(&mut e, "f", "PreToolUse");
    assert_eq!(seat_looks(&mut e, &["a", "c", "f"]), [(Michi, own), (Buh, own), (Pixel, own)]);
    // Alle verstummt: ein Neuzugang ist allein und bekommt die eingestellte.
    run(&mut e, 100.0 + 21.0 * 60.0, 0.1);
    claude(&mut e, "g", "PreToolUse");
    assert_eq!(seat_looks(&mut e, &["g"]), [(Michi, own)]);
}

#[test]
fn a_new_installation_starts_with_the_extras_off_and_stays_so() {
    let sb = Sandbox::new("fresh");
    std::fs::remove_file(sb.dir.join("bridge.json")).unwrap();
    let off = |e: &mut Engine| {
        let s = state(e);
        (s["settings"]["agent_sessions"]["figures"] == true, s["keep_done"] == false, s["rex"] == false)
    };
    assert_eq!(off(&mut sb.engine()), (true, true, true));
    // Beim nächsten Start gibt es `settings.json`, die Vorgaben bleiben.
    std::fs::write(sb.dir.join("settings.json"), "{}").unwrap();
    assert_eq!(off(&mut sb.engine()), (true, true, true));
}

#[test]
fn an_installation_from_before_keeps_the_extras_on() {
    let sb = Sandbox::new("before");
    std::fs::write(sb.dir.join("settings.json"), "{}").unwrap();
    // Ohne `bridge.json`, dann mit einer, die die Schlüssel nicht kennt.
    for file in [None, Some(r#"{"rex":true}"#)] {
        match file {
            Some(text) => std::fs::write(sb.dir.join("bridge.json"), text).unwrap(),
            None => std::fs::remove_file(sb.dir.join("bridge.json")).unwrap(),
        }
        let s = state(&mut sb.engine());
        assert_eq!((&s["settings"]["agent_sessions"]["figures"], &s["keep_done"]), (&json!(true), &json!(true)));
    }
}

#[test]
fn the_old_switch_is_gone_and_figures_for_sessions_are_on() {
    let sb = Sandbox::new("seatpref");
    std::fs::write(sb.dir.join("settings.json"), "{}").unwrap();
    // Ein gespeichertes Aus war nur die alte Vorgabe, keine Wahl.
    for old in [r#"{"per_session":true}"#, r#"{"per_session":false}"#, "{}"] {
        std::fs::write(sb.dir.join("bridge.json"), old).unwrap();
        let mut e = sb.engine();
        claude(&mut e, "a", "PreToolUse");
        claude(&mut e, "b", "PreToolUse");
        run(&mut e, 100.0, 0.5);
        assert_eq!(e.figures().len(), 1, "die zweite hat ihre eigene: {old}");
    }
    let mut e = sb.engine();
    claude(&mut e, "a", "PreToolUse");
    claude(&mut e, "b", "PreToolUse");
    e.command(&json!({ "cmd": "set", "settings": { "agent_sessions": { "figures": false } } }));
    assert!(e.figures().is_empty());
    assert_eq!(e.all_cards()[0].look.kind, e.all_cards()[1].look.kind);
    assert_eq!(e.st.slot_of(id("b"), Helper::Claude.into()), 0);
    assert_eq!(state(&mut sb.engine())["settings"]["agent_sessions"]["figures"], false, "gespeichert");
}

/// Die Namen auf den Karten.
fn labels(e: &Engine) -> Vec<String> {
    e.all_cards().into_iter().map(|c| c.folder).collect()
}

fn names(e: &mut Engine, names: &str) {
    e.command(&json!({ "cmd": "set", "settings": { "agent_sessions": { "names": names } } }));
}

#[test]
fn session_names_follow_the_setting_and_the_titles_tell_twins_apart() {
    let sb = Sandbox::new("names");
    let dir = sb.dir.join("claude/projects/p");
    std::fs::create_dir_all(&dir).unwrap();
    let title = r#"{"type":"custom-title","customTitle":"Fix the login page bug","sessionId":"two"}"#;
    std::fs::write(dir.join("two.jsonl"), format!("{title}\n")).unwrap();
    let mut e = sb.engine();
    let at = |e: &mut Engine, session: &str, folder: &str| {
        let json = format!(r#"{{"session_id":"{session}","cwd":"/w/{folder}","hook_event_name":"PreToolUse","tool_name":"Edit"}}"#);
        e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json }));
    };
    let name = |e: &Engine, s: &str| e.session_name(id(s), Helper::Claude.into());
    at(&mut e, "one", "shop");
    assert_eq!(name(&e, "one"), None, "Auto, allein");
    names(&mut e, "Always");
    assert_eq!(name(&e, "one").as_deref(), Some("shop"));
    names(&mut e, "Auto");
    at(&mut e, "two", "shop");
    assert_eq!(name(&e, "one").as_deref(), Some("shop"));
    // Der Titel kommt nebenher.
    let asked = std::time::Instant::now();
    while name(&e, "two").as_deref() != Some("Fix the login") && asked.elapsed().as_secs() < 10 {
        std::thread::sleep(std::time::Duration::from_millis(10));
        e.frame(101.0, 0.0, 0.0);
    }
    assert_eq!(labels(&e), ["shop", "Fix the login"]);
    names(&mut e, "Never");
    assert_eq!(name(&e, "two"), None);
    assert_eq!(labels(&e), ["Claude Code", "Claude Code"], "nie: nur der Helfer");
    // Titel werden nicht gespeichert.
    let kept = std::fs::read_to_string(sb.dir.join("sessions.json")).unwrap_or_default();
    assert!(!kept.contains("login"), "{kept}");
}

#[test]
fn cards_say_the_folder_only_when_the_setting_says_so() {
    const CC: &str = "Claude Code";
    // Ordner der Sitzungen, dann die Karten bei Nie, Automatisch, Immer.
    let cases: [(&[&str], [&[&str]; 3]); 3] = [
        (&["shop"], [&[CC], &[CC], &["shop"]]),
        (&["shop", "docs"], [&[CC, CC], &["shop", "docs"], &["shop", "docs"]]),
        (&["shop", "shop"], [&[CC, CC], &["shop", "shop 2"], &["shop", "shop 2"]]),
    ];
    for (folders, wanted) in cases {
        let sb = Sandbox::new("cardnames");
        let programs: Vec<Program> = folders.iter().map(|_| Program::new()).collect();
        let mut e = sb.engine();
        clock::set(100.0, 0.0);
        for (n, (p, folder)) in programs.iter().zip(folders).enumerate() {
            let json = format!(r#"{{"session_id":"s{n}","cwd":"/w/{folder}",{EDIT}}}"#);
            e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "proc": p.proc() }));
        }
        let check = |e: &mut Engine, when: &str| {
            for (setting, want) in ["Never", "Auto", "Always"].into_iter().zip(wanted) {
                names(e, setting);
                assert_eq!(labels(e), want, "{when}, {setting}, {folders:?}");
            }
        };
        check(&mut e, "frisch");
        e.frame(LATER, 0.0, 0.0);
        check(&mut e, "lange still, gezeichnet");
        // Nach einem Neustart aus `sessions.json`, wieder lange still.
        names(&mut e, "Auto");
        drop(e);
        let mut e = sb.engine();
        check(&mut e, "Neustart");
        e.frame(LATER, 0.0, 0.0);
        check(&mut e, "Neustart, lange still");
    }
}

#[test]
fn quiet_twins_ask_for_their_titles_when_the_names_are_switched_on() {
    let sb = Sandbox::new("quiettitle");
    let dir = sb.dir.join("claude/projects/p");
    std::fs::create_dir_all(&dir).unwrap();
    let (p, q) = (Program::new(), Program::new());
    let mut e = sb.engine();
    clock::set(100.0, 0.0);
    names(&mut e, "Never");
    for (s, p) in [("one", &p), ("two", &q)] {
        let json = format!(r#"{{"session_id":"{s}","cwd":"/w/shop",{EDIT}}}"#);
        e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "proc": p.proc() }));
    }
    let title = r#"{"type":"custom-title","customTitle":"Fix the login page bug","sessionId":"two"}"#;
    std::fs::write(dir.join("two.jsonl"), format!("{title}\n")).unwrap();
    // Lange kein Bild, dann die Namen an.
    clock::set(LATER, 0.0);
    names(&mut e, "Auto");
    let asked = std::time::Instant::now();
    let mut t = LATER;
    while !labels(&e).contains(&"Fix the login".to_string()) && asked.elapsed().as_secs() < 10 {
        std::thread::sleep(std::time::Duration::from_millis(10));
        t += 0.01;
        e.frame(t, 0.0, 0.0);
    }
    assert_eq!(labels(&e), ["shop", "Fix the login"]);
}

#[test]
fn a_long_quiet_session_with_a_running_program_keeps_its_figure_and_name() {
    let sb = Sandbox::new("quiet");
    let (p, q) = (Program::new(), Program::new());
    let mut e = sb.engine();
    clock::set(100.0, 0.0);
    from(&mut e, &p, "a", EDIT);
    from(&mut e, &q, "b", EDIT);
    e.frame(LATER, 0.0, 0.0);
    assert_eq!((slot(&e, "a"), slot(&e, "b")), (0, 1));
    assert_eq!(e.st.slot_of(id("b"), Helper::Claude.into()), 1);
    assert_eq!(e.session_name(id("b"), Helper::Claude.into()).as_deref(), Some("b"));
}

#[test]
fn sessions_saved_by_the_version_before_load_with_their_figures() {
    let sb = Sandbox::new("oldfile");
    let (p, q) = (Program::new(), Program::new());
    let saved = |name: &str, slot: u32, p: &Program| {
        let proc = serde_json::to_string(&p.proc()).unwrap();
        format!(
            r#"{{"session":{},"helper":"claude","slot":{slot},"folder":"shop","act":null,"background":false,"proc":{proc},"rex":null}}"#,
            id(name)
        )
    };
    let file = format!(r#"{{"sessions":[{},{}]}}"#, saved("a", 2, &p), saved("b", 5, &q));
    std::fs::write(sb.dir.join("sessions.json"), file).unwrap();
    let e = sb.engine();
    assert_eq!((slot(&e, "a"), slot(&e, "b")), (2, 5));
    assert_eq!(e.st.slot_of(id("b"), Helper::Claude.into()), 5);
    assert_eq!(labels(&e), ["shop", "shop 2"]);
}

#[test]
fn notices_and_cards_show_the_session_with_its_folder_and_context() {
    let sb = Sandbox::new("cards");
    let dir = sb.dir.join("claude/projects/p");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(
        dir.join("b.jsonl"),
        r#"{"type":"assistant","cwd":"/w/b","timestamp":"2026-12-26T10:00:00Z","message":{"id":"m","model":"claude-opus-5-6","usage":{"input_tokens":2000,"cache_creation_input_tokens":0,"cache_read_input_tokens":98000,"output_tokens":10}}}"#,
    )
    .unwrap();
    let mut e = sb.engine();
    claude(&mut e, "a", "PreToolUse");
    assert!(e.cards().is_empty(), "eine Sitzung: die Seite der Vorlage");
    claude(&mut e, "b", "PreToolUse");
    hook(&mut e, "b", r#""hook_event_name":"Notification","notification_type":"permission_prompt","message":"x""#);
    let second = notchi_core::agent::hash("b");
    assert_eq!(e.seats.peek, Some(second));
    assert_eq!(e.st.slot_of(second, Helper::Claude.into()), 1, "die zweite Figur");
    let cards = e.cards();
    assert_eq!(cards.iter().map(|c| c.folder.as_str()).collect::<Vec<_>>(), ["a", "b"]);
    assert_eq!(cards[1].act, Some(Act::Wait));
    e.command(&json!({ "cmd": "open", "on": true }));
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "agents": true } } }));
    e.command(&json!({ "cmd": "page", "page": "agents" }));
    run(&mut e, 101.0, 0.5);
    for _ in 0..200 {
        std::thread::sleep(std::time::Duration::from_millis(5));
        run(&mut e, 102.0, 0.05);
        if e.cards()[1].context.is_some() {
            break;
        }
    }
    let c = e.cards();
    assert!(c[0].context.is_none() && c[1].context.is_some_and(|x| x > 0.0), "Kontext je Sitzung");
}

#[test]
fn up_to_four_figures_show_at_once_and_shrink_before_they_leave() {
    use super::draw::fit;
    // Vier bei 266 und 250 Punkten (ohne Ränder der Form), dann erst weniger.
    for w in [266.0, 250.0, 240.0] {
        let (shown, q) = fit(w, 4, 0);
        assert!(shown == 4 && (0.6..1.0).contains(&q), "{w}: {shown} {q}");
    }
    assert_eq!(fit(400.0, 4, 0), (4, 1.0));
    assert_eq!(fit(250.0, 4, 1).0, 4, "die fünfte als +1");
    assert!(fit(170.0, 4, 0).0 < 4);
    let sb = Sandbox::new("four");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "agents": { "show": "Always" } } }));
    e.set_max_width(266.0);
    for s in ["a", "b", "c", "d", "e"] {
        claude(&mut e, s, "PreToolUse");
    }
    run(&mut e, 101.0, 1.5);
    assert_eq!(e.crowd.seats(clock::mono()).count(), 4);
    assert_eq!(e.crowd.more(), 1);
}

#[test]
fn closed_the_equalizer_moves_on_its_own_layer_and_costs_no_frames() {
    let sb = Sandbox::new("eq");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "media", "session": { "app_id": "com.apple.Music", "app_name": "Music",
        "title": "Song", "artist": "Band", "duration": 200.0, "position": 10.0, "playing": true } }));
    let bars = |e: &Engine| -> Vec<[f32; 2]> {
        let white = |c: &&crate::gfx::DrawCmd| c.color == [1.0, 1.0, 1.0, 0.95] && c.a[2] < 4.0;
        e.canvas[0].cmds.iter().filter(white).map(|c| [c.a[0], c.a[1] + c.a[3] / 2.0]).collect()
    };
    let drawn = run(&mut e, 100.0, 2.0);
    let original = bars(&e);
    assert_eq!((original.len(), drawn.eq), (5, 0));
    assert!(drawn.fps > 0.0);

    e.command(&json!({ "cmd": "eq_layer" }));
    let f = run(&mut e, 102.0, 1.0);
    assert_eq!((f.fps, f.eq, bars(&e).len()), (0.0, 1, 0));
    assert_eq!([f.eq_x, f.eq_y], original[0]);

    // Die Schleife: die Höhen der Vorlage, nahtlos nach 72 Bildern.
    let all = crate::engine::equalizer_loop();
    assert_eq!((all[0], all[3], all.len()), (8.0, 5.0, 4 + 72 * 5));
    assert!((all[2] - (original[1][0] - original[0][0])).abs() < 0.001);
    for (a, b) in notchi_core::equalizer::heights(9.0, true, 5).iter().zip(notchi_core::equalizer::heights(0.0, true, 5)) {
        assert!((a - b).abs() < 0.001);
    }

    // Offen zeichnet er wie gewohnt.
    e.command(&json!({ "cmd": "open", "on": true }));
    assert_eq!(run(&mut e, 104.0, 1.5).eq, 0);
}

#[test]
fn a_card_opens_the_figures_of_its_own_session_and_back_leads_to_all() {
    let sb = Sandbox::new("detail");
    let mut e = sb.engine();
    let projects = sb.dir.join("claude/projects/p");
    std::fs::create_dir_all(&projects).unwrap();
    let at = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs();
    let now = iso(at as i64 - 30);
    for (name, read, out) in [("alpha", 30_000, 4_000), ("beta", 150_000, 61_000)] {
        let line = format!(
            r#"{{"type":"assistant","cwd":"/w/{name}","timestamp":"{now}","message":{{"id":"{name}","model":"claude-opus-5-6","usage":{{"input_tokens":2000,"cache_read_input_tokens":{read},"output_tokens":{out}}}}}}}"#
        );
        std::fs::write(projects.join(format!("{name}.jsonl")), line + "\n").unwrap();
    }
    e.command(&json!({ "cmd": "link", "helper": "claude", "on": true }));
    hook(&mut e, "alpha", r#""hook_event_name":"PreToolUse","tool_name":"Edit""#);
    hook(&mut e, "beta", r#""hook_event_name":"PreToolUse","tool_name":"Bash""#);
    open_on(&mut e, "agents");
    let ids: Vec<u64> = e.cards().iter().map(|c| c.session).collect();
    let mut t = 300.0;
    for (i, (folder, other, context, tokens, act)) in
        [("alpha", "beta", "32k", "6k", "Escribe"), ("beta", "alpha", "152k", "63k", "Ejecuta")].into_iter().enumerate()
    {
        e.seats.detail = Some(ids[i]);
        e.seats.asked = None;
        // Die Zahlen liest ein eigener Faden.
        let mut shown = String::new();
        for _ in 0..50 {
            run(&mut e, t, 3.2);
            t += 3.2;
            shown = texts(&e);
            if shown.contains(tokens) && shown.contains(context) {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        for part in [folder, context, tokens, act, "Claude Code", "‹"] {
            assert!(shown.contains(part), "{part} fehlt: {shown}");
        }
        assert!(!shown.contains(other), "{shown}");
        // Die Sitzungen und Verbindungen bleiben, wie sie waren.
        assert!(e.st.agents.all(t).count() == 2 && e.st.settings.agent_links.get(Helper::Claude));
    }
    e.seats.detail = None;
    run(&mut e, t, 0.5);
    assert!(texts(&e).contains("alpha") && texts(&e).contains("beta"));
}

fn iso(secs: i64) -> String {
    // Tage seit 1970 in ein Datum (Howard Hinnant, `civil_from_days`).
    let (days, rest) = (secs.div_euclid(86_400), secs.rem_euclid(86_400));
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let (d, m) = (doy - (153 * mp + 2) / 5 + 1, if mp < 10 { mp + 3 } else { mp - 9 });
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z", rest / 3600, rest / 60 % 60, rest % 60)
}

#[test]
fn alone_after_a_silent_session_the_newcomer_gets_the_chosen_figure() {
    let sb = Sandbox::new("lost");
    let mut e = sb.engine();
    // Abgeschossen ohne SessionEnd, über 20 Minuten her.
    say(&mut e, 100.0, "a");
    say(&mut e, 2000.0, "b");
    assert_eq!((slot(&e, "b"), e.seats.live().count()), (0, 1));
    say(&mut e, 4000.0, "c");
    assert_eq!(slot(&e, "c"), 0);
}

#[test]
fn a_returning_silent_session_takes_a_free_figure_if_its_own_is_worn() {
    let sb = Sandbox::new("back");
    let mut e = sb.engine();
    say(&mut e, 100.0, "a");
    say(&mut e, 101.0, "b");
    say(&mut e, 2000.0, "c");
    assert_eq!(slot(&e, "c"), 0);
    // Die eigene ist frei: sie behält sie; sonst eine unbenutzte.
    say(&mut e, 2001.0, "b");
    assert_eq!(slot(&e, "b"), 1);
    say(&mut e, 2002.0, "a");
    assert_eq!(slot(&e, "a"), 2);
    // Beendet ist frei; ist die alte Figur vergeben, gibt es eine andere.
    hook(&mut e, "c", r#""hook_event_name":"SessionEnd""#);
    say(&mut e, 2003.0, "d");
    assert_eq!(slot(&e, "d"), 0);
    say(&mut e, 2004.0, "c");
    assert_eq!(slot(&e, "c"), 3);
}

#[test]
fn a_silent_session_no_longer_holds_its_figure() {
    let sb = Sandbox::new("beside");
    let mut e = sb.engine();
    say(&mut e, 100.0, "a");
    say(&mut e, 101.0, "b");
    say(&mut e, 1000.0, "b");
    // "a" ist verstummt, "b" läuft.
    say(&mut e, 1400.0, "c");
    assert_eq!((slot(&e, "c"), e.seats.live().count()), (0, 2));
}

fn say(e: &mut Engine, at: f64, name: &str) {
    clock::set(at, 0.0);
    claude(e, name, "PreToolUse");
}

fn slot(e: &Engine, name: &str) -> usize {
    e.seats.of(notchi_core::agent::hash(name)).unwrap().slot
}

#[test]
fn the_colour_stays_the_helpers_on_every_seat() {
    let sb = Sandbox::new("colour");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "agent_mascot", "helper": "claude", "on": true, "kind": "Michi", "tint": "Blue" }));
    for n in 0..12 {
        claude(&mut e, &format!("s{n}"), "PreToolUse");
    }
    let cards = e.all_cards();
    assert!(cards.iter().all(|c| c.look.tint == MascotTint::Blue));
    let kinds: std::collections::HashSet<_> = cards.iter().map(|c| format!("{:?}", c.look.kind)).collect();
    assert_eq!((cards.len(), kinds.len()), (12, 10), "zehn Figuren, dann von vorn");
}

// ---- Terminals aus Rex ----

/// Der Hook einer Sitzung in einem Rex-Block; `pid` ist dieser Prozess.
fn in_rex(e: &mut Engine, session: &str, block: &str) {
    let json = format!(r#"{{"session_id":"{session}","cwd":"/w/{session}","hook_event_name":"PreToolUse","tool_name":"Edit"}}"#);
    let pane = json!({ "block": block, "server": "unix:///tmp/rex.sock", "pids": [std::process::id()] });
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "rex": pane }));
}

fn asked(e: &mut Engine) -> Vec<String> {
    let v: Vec<Value> = serde_json::from_str(&e.take_requests()).unwrap();
    v.iter().filter_map(|r| r["do"].as_str()).filter(|d| d.starts_with("terminal")).map(str::to_string).collect()
}

fn open_card(e: &mut Engine, x: f32) {
    e.command(&json!({ "cmd": "open", "on": true }));
    e.command(&json!({ "cmd": "page", "page": "agents" }));
    let f = run(e, 101.0, 1.0);
    let at = Point::new(f.w / 2.0 + x, 76.0);
    e.pointer_move(Some(at));
    e.pointer_down(at);
    e.pointer_up(at);
    run(e, 102.0, 0.5);
}

#[test]
fn without_the_switch_a_card_never_asks_for_a_terminal() {
    let sb = Sandbox::new("rexoff");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "agents": true } } }));
    in_rex(&mut e, "a", "block:0a");
    assert!(e.cards().is_empty(), "wie bisher: eine Sitzung ohne Karte");
    assert_eq!(state(&mut e)["rex"], false);
    in_rex(&mut e, "b", "block:0b");
    open_card(&mut e, -49.0);
    assert!(e.seats.detail.is_some(), "die Detailansicht");
    assert_eq!(asked(&mut e), Vec::<String>::new());
    assert!(e.terminal.is_none());
}

#[test]
fn a_card_opens_its_terminal_and_the_switch_is_kept() {
    let sb = Sandbox::new("rexon");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "rex", "on": true }));
    assert!(e.st.settings.pages.agents);
    in_rex(&mut e, "a", "block:0a");
    assert_eq!(e.cards().len(), 1, "mit Terminal schon ab einer Sitzung");
    open_card(&mut e, 0.0);
    assert_eq!(asked(&mut e), ["terminal_open"]);
    e.command(&json!({ "cmd": "terminal_size", "w": 900.0, "h": 500.0 }));
    let f = run(&mut e, 103.0, 2.0);
    assert_eq!((f.term, f.body_w, f.body_h), (1, 900.0, 500.0));
    assert!((f.term_full_w - 880.0).abs() < 0.1 && (f.term_w - f.term_full_w).abs() < 0.5, "{f:?}");
    // Mit der Tastatur im Terminal bleibt sie auch ohne Zeiger offen.
    e.command(&json!({ "cmd": "terminal_focus", "on": true }));
    e.pointer_move(None);
    run(&mut e, 106.0, 3.0);
    assert!(e.expanded && e.terminal.is_some());
    e.command(&json!({ "cmd": "outside" }));
    assert_eq!(asked(&mut e), ["terminal_close"]);
    assert!(e.terminal.is_none() && !e.expanded);
    assert_eq!(state(&mut sb.engine())["rex"], true);
}

#[test]
fn the_end_of_the_session_or_another_one_in_the_block_locks_the_input() {
    for other in [false, true] {
        let sb = Sandbox::new("rexlock");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "rex", "on": true }));
        in_rex(&mut e, "a", "block:0a");
        open_card(&mut e, 0.0);
        asked(&mut e);
        if other {
            in_rex(&mut e, "neu", "block:0a");
        } else {
            hook(&mut e, "a", r#""hook_event_name":"SessionEnd""#);
        }
        run(&mut e, 104.0, 0.2);
        assert_eq!(asked(&mut e), ["terminal_lock"], "{other}");
        assert!(e.terminal.as_ref().is_some_and(|t| t.locked));
        e.command(&json!({ "cmd": "rex", "on": false }));
        assert_eq!(asked(&mut e), ["terminal_close"]);
    }
}

#[test]
fn a_block_that_is_not_the_sessions_falls_back_to_the_details() {
    let sb = Sandbox::new("rexelse");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "rex", "on": true }));
    in_rex(&mut e, "a", "block:0a");
    open_card(&mut e, 0.0);
    asked(&mut e);
    e.command(&json!({ "cmd": "terminal_unavailable" }));
    assert_eq!(asked(&mut e), ["terminal_close"]);
    assert_eq!(e.seats.detail, Some(notchi_core::agent::hash("a")));
    assert!(e.seats.pane_of(notchi_core::agent::hash("a")).is_none());
}

#[test]
fn only_a_click_beside_or_back_takes_the_focused_terminal_away() {
    let sb = Sandbox::new("rexheld");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "rex", "on": true }));
    in_rex(&mut e, "a", "block:0a");
    open_card(&mut e, 0.0);
    e.command(&json!({ "cmd": "terminal_focus", "on": true }));
    asked(&mut e);
    // Ausweichen: Umschalt am Zeiger, Seitentaste, Einrasten.
    e.command(&json!({ "cmd": "aside_input", "key": true, "near": true, "over": true, "close": true }));
    e.command(&json!({ "cmd": "aside_input", "button": true, "near": true, "close": true }));
    e.command(&json!({ "cmd": "aside_lock", "over": true, "close": true }));
    e.command(&json!({ "cmd": "aside_input", "near": true, "close": true }));
    assert!(!e.aside.away() && !e.aside.locked());
    // Kürzel, Meldungen des Macs, Ziehen, Esc daneben.
    for name in ["open", "close", "settings", "planner", "new_task", "aside", "page.music", "page.todo", "page.agents"] {
        e.command(&json!({ "cmd": "action", "name": name }));
    }
    for cmd in [
        json!({ "cmd": "escape" }),
        json!({ "cmd": "open", "on": false }),
        json!({ "cmd": "open", "on": true }),
        json!({ "cmd": "calendar" }),
        json!({ "cmd": "planner" }),
        json!({ "cmd": "page", "page": "music" }),
        json!({ "cmd": "drag_enter", "paths": ["/tmp/x"] }),
        json!({ "cmd": "drag_leave" }),
        json!({ "cmd": "resumed" }),
        json!({ "cmd": "cutout", "w": 200.0, "h": 32.0 }),
        json!({ "cmd": "volume", "level": 0.5 }),
        json!({ "cmd": "terminal_unavailable" }),
    ] {
        e.command(&cmd);
        run(&mut e, 103.0, 0.1);
        assert!(e.expanded && e.terminal.is_some() && !e.planner_open && e.open_settings == 0, "{cmd}");
    }
    // Der Monitor ändert sich, die Zeit vergeht, der Zeiger ist weg.
    e.set_screen(1280.0, 700.0, 2.0);
    e.pointer_move(None);
    let f = run(&mut e, 200.0, 40.0);
    assert!(e.expanded && f.term == 1);
    assert!(asked(&mut e).iter().all(|a| a == "terminal_lock"));
    // Sitzung vorbei: gesperrt, aber sie bleibt stehen.
    hook(&mut e, "a", r#""hook_event_name":"SessionEnd""#);
    let f = run(&mut e, 260.0, 20.0);
    assert!(e.expanded && f.term == 1 && e.terminal.as_ref().is_some_and(|t| t.locked));
    asked(&mut e);
    e.command(&json!({ "cmd": "outside" }));
    assert_eq!(asked(&mut e), ["terminal_close"]);
    assert!(!e.expanded);
}

#[test]
fn the_shape_follows_the_terminal_up_to_the_screen() {
    let sb = Sandbox::new("rexbig");
    let mut e = sb.engine();
    e.set_screen(2752.0, 1122.0, 2.0);
    e.command(&json!({ "cmd": "rex", "on": true }));
    in_rex(&mut e, "a", "block:0a");
    open_card(&mut e, 0.0);
    for (ask, got) in [((1500.0, 930.0), (1500.0, 930.0)), ((600.0, 300.0), (600.0, 300.0)), ((4000.0, 3000.0), (2712.0, 1112.0))] {
        e.command(&json!({ "cmd": "terminal_size", "w": ask.0, "h": ask.1 }));
        let f = run(&mut e, 103.0, 3.0);
        assert_eq!((f.body_w.round(), f.body_h.round()), got);
    }
}

#[test]
fn the_font_difference_of_the_terminal_is_kept_and_missing_is_zero() {
    let sb = Sandbox::new("rexzoom");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "rex", "on": true }));
    e.command(&json!({ "cmd": "terminal_zoom", "zoom": 3 }));
    let mut e = sb.engine();
    in_rex(&mut e, "a", "block:0a");
    open_card(&mut e, 0.0);
    let asked: Vec<Value> = serde_json::from_str(&e.take_requests()).unwrap();
    let open = asked.iter().find(|r| r["do"] == "terminal_open").unwrap();
    assert_eq!(open["zoom"], 3);
    // Eine `bridge.json` von früher.
    std::fs::write(sb.dir.join("bridge.json"), r#"{"per_session":true,"rex":true}"#).unwrap();
    let e = sb.engine();
    assert_eq!((e.rex, e.rex_zoom), (true, 0));
}

// ---- Sitzungen, deren Programm läuft ----

/// Ein eigener Prozess als „Programm des Helfers“.
pub(super) struct Program(std::process::Child);

impl Program {
    pub(super) fn new() -> Self {
        Self(std::process::Command::new("/bin/sleep").arg("120").spawn().unwrap())
    }

    pub(super) fn proc(&self) -> crate::proc::Proc {
        crate::proc::Proc::of(self.0.id() as i32).unwrap()
    }

    pub(super) fn quit(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

impl Drop for Program {
    fn drop(&mut self) {
        self.quit();
    }
}

/// Ein Hook aus `p`; `rest` sind die Felder des JSON.
fn from(e: &mut Engine, p: &Program, session: &str, rest: &str) {
    let json = format!(r#"{{"session_id":"{session}","cwd":"/w/{session}",{rest}}}"#);
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "proc": p.proc() }));
}

const EDIT: &str = r#""hook_event_name":"PreToolUse","tool_name":"Edit""#;
const STOP: &str = r#""hook_event_name":"Stop""#;
const IDLE: &str = r#""hook_event_name":"Notification","notification_type":"idle_prompt""#;
const ASKS: &str = r#""hook_event_name":"Notification","notification_type":"permission_prompt""#;
const LATER: f64 = 3.0 * 3600.0;

fn id(s: &str) -> u64 {
    notchi_core::agent::hash(s)
}

/// Die Figuren zugeklappt: ob jede schläft.
fn closed_row(e: &Engine, t: f64) -> Vec<bool> {
    e.crowd.seats(t).map(|s| s.2.is_none()).collect()
}

fn cards(e: &Engine) -> Vec<(String, String)> {
    e.cards().iter().map(|c| (c.folder.clone(), super::seats::doing(c))).collect()
}

pub(super) fn always(sb: &Sandbox) -> Engine {
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "agents": { "show": "Always", "done_after_s": 0 } } }));
    e
}

#[test]
fn a_finished_session_stays_while_its_program_runs_and_idle_does_not_end_it() {
    let sb = Sandbox::new("stays");
    let p = Program::new();
    let mut e = always(&sb);
    from(&mut e, &p, "a", EDIT);
    run(&mut e, 101.0, 1.0);
    from(&mut e, &p, "a", STOP);
    from(&mut e, &p, "a", IDLE);
    e.command(&json!({ "cmd": "dismiss" }));
    let f = run(&mut e, 110.0, 20.0);
    assert_eq!(closed_row(&e, 130.0), [true], "schläft");
    assert_eq!(f.fps, 0.0, "und bewegt sich nicht");
    assert_eq!(cards(&e), [("Claude Code".to_string(), super::draw::own("Fertig", "Done").to_string())]);
    e.frame(LATER, 0.0, 0.0);
    assert_eq!((e.seats.live().count(), e.cards().len()), (1, 1), "keine Zeitgrenze");
    // Der Zeiger öffnet sie trotz der Figur.
    e.pointer_move(Some(Point::new(f.w / 2.0, 10.0)));
    assert_eq!(run(&mut e, LATER + 1.0, 2.0).open, 1);
}

#[test]
fn a_question_stays_a_question_and_the_end_or_the_dead_program_take_it_away() {
    let sb = Sandbox::new("ends");
    let (mut p, q) = (Program::new(), Program::new());
    let mut e = always(&sb);
    from(&mut e, &p, "a", ASKS);
    from(&mut e, &p, "a", IDLE);
    from(&mut e, &q, "b", EDIT);
    e.command(&json!({ "cmd": "dismiss" }));
    run(&mut e, 101.0, 3.0);
    assert_eq!(e.cards()[0].act, Some(Act::Wait));
    from(&mut e, &q, "b", r#""hook_event_name":"SessionEnd","reason":"prompt_input_exit""#);
    assert_eq!(e.seats.live().count(), 1);
    p.quit();
    // Der Kern meldet das Ende; ein Bild verarbeitet es.
    std::thread::sleep(std::time::Duration::from_millis(300));
    assert_eq!(e.inbox.lock().unwrap().ended.len(), 1, "kqueue");
    run(&mut e, 104.0, 3.0);
    assert_eq!(e.seats.live().count(), 0);
    assert!(e.crowd.is_empty() && e.st.agents.all(107.0).next().is_none());
}

#[test]
fn a_missed_end_is_found_and_a_reused_pid_is_not_taken_for_the_program() {
    let sb = Sandbox::new("reuse");
    let mut p = Program::new();
    let mut e = always(&sb);
    let mut old = p.proc();
    old.start -= 1;
    assert!(!old.alive() && !old.ended_as(old.pid));
    let json = format!(r#"{{"session_id":"a","cwd":"/w/a",{STOP}}}"#);
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "proc": old }));
    assert!(e.seats.procs().next().is_none(), "ein anderer Prozess mit der PID zählt nicht");
    // Ohne Meldung des Kerns findet es der Blick beim nächsten Bild.
    from(&mut e, &p, "b", EDIT);
    p.quit();
    e.inbox.lock().unwrap().ended.clear();
    e.frame(200.0, 0.0, 0.0);
    assert!(e.seats.live().all(|x| x.session != id("b")));
}

#[test]
fn clear_resume_and_a_new_session_in_the_same_program_make_no_double() {
    let sb = Sandbox::new("clear");
    let (p, q) = (Program::new(), Program::new());
    let mut e = always(&sb);
    from(&mut e, &p, "a", STOP);
    from(&mut e, &q, "other", EDIT);
    let slot = e.seats.of(id("a")).unwrap().slot;
    from(&mut e, &p, "a", r#""hook_event_name":"SessionEnd","reason":"clear""#);
    assert_eq!(e.seats.live().count(), 2, "das Programm läuft weiter");
    from(&mut e, &p, "c", r#""hook_event_name":"UserPromptSubmit""#);
    let live: Vec<u64> = e.seats.live().map(|s| s.session).collect();
    assert_eq!(live, [id("c"), id("other")], "an ihrer Stelle");
    assert_eq!(e.seats.of(id("c")).unwrap().slot, slot, "dieselbe Figur");
    from(&mut e, &p, "c", r#""hook_event_name":"SessionEnd","reason":"resume""#);
    from(&mut e, &p, "a", EDIT);
    assert_eq!(e.seats.live().count(), 2);
    assert!(e.st.agents.all(101.0).all(|w| w.0 != id("c")));
}

#[test]
fn the_closed_row_is_asking_working_resting_and_counts_the_rest() {
    let sb = Sandbox::new("order");
    let programs: Vec<Program> = (0..6).map(|_| Program::new()).collect();
    let mut e = always(&sb);
    e.set_max_width(500.0);
    for (i, p) in programs.iter().enumerate() {
        from(&mut e, p, &i.to_string(), EDIT);
    }
    for i in [0, 1, 2] {
        from(&mut e, &programs[i], &i.to_string(), STOP);
    }
    e.command(&json!({ "cmd": "dismiss" }));
    from(&mut e, &programs[5], "5", ASKS);
    e.command(&json!({ "cmd": "dismiss" }));
    run(&mut e, 101.0, 6.0);
    // 5 fragt, 3 und 4 arbeiten, dann eine Ruhende; zwei weitere als "+2".
    assert_eq!(closed_row(&e, 107.0), [false, false, false, true]);
    assert_eq!(e.crowd.more(), 2);
    assert!(texts(&e).contains("+2"));
    assert_eq!(e.cards().iter().map(|c| c.folder.clone()).collect::<Vec<_>>(), ["0", "1", "2", "3", "4", "5"]);
    // Der Schalter: zugeklappt wie früher, die Karten bleiben.
    e.command(&json!({ "cmd": "keep_done", "on": false }));
    run(&mut e, 110.0, 3.0);
    assert_eq!(closed_row(&e, 113.0), [false, false, false]);
    assert_eq!(e.cards().len(), 6);
    assert_eq!(state(&mut sb.engine())["keep_done"], false);
}

#[test]
fn a_long_tool_and_background_agents_are_not_finished() {
    let sb = Sandbox::new("long");
    let (p, q) = (Program::new(), Program::new());
    let mut e = always(&sb);
    from(&mut e, &p, "a", r#""hook_event_name":"PreToolUse","tool_name":"Bash""#);
    from(&mut e, &q, "b", r#""hook_event_name":"Stop","background_tasks":[{"type":"subagent"}]"#);
    from(&mut e, &q, "b", IDLE);
    run(&mut e, 101.0, 2.0);
    let t = 100.0 + 45.0 * 60.0;
    run(&mut e, t, 3.0);
    assert_eq!(e.cards().iter().map(|c| c.act).collect::<Vec<_>>(), [Some(Act::Run), Some(Act::Think)]);
    assert_eq!(closed_row(&e, t + 3.0), [false, false]);
    // Vertauscht angekommen: was vor dem Ende ausging, macht sie nicht wieder fleißig.
    let at = |act: &str, at: u64| Signal { at, session: 7, ..Signal::from_event("claude", act, None, "/w/c").unwrap() };
    let origin = crate::helper::Origin { proc: Some(p.proc()), ..Default::default() };
    e.on_agent(&at("done", 10_000), &origin);
    e.on_agent(&at("running", 9_000), &origin);
    assert!(e.seats.of(7).unwrap().act.is_none());
}

#[test]
fn after_a_restart_the_running_sessions_are_back_and_nothing_else() {
    use std::os::unix::fs::PermissionsExt;
    let sb = Sandbox::new("restart");
    let (mut p, q) = (Program::new(), Program::new());
    let path = sb.dir.join("sessions.json");
    {
        let mut e = always(&sb);
        e.command(&json!({ "cmd": "rex", "on": true }));
        from(&mut e, &p, "gone", STOP);
        let json = format!(r#"{{"session_id":"a","cwd":"/w/a",{STOP},"last_assistant_message":"geheim"}}"#);
        let pane = json!({ "block": "block:0a", "server": "unix:///tmp/rex.sock", "pids": [q.proc().pid] });
        e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "proc": q.proc(), "rex": pane }));
        claude(&mut e, "no-pid", "PreToolUse");
    }
    assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
    let kept = std::fs::read_to_string(&path).unwrap();
    assert!(!kept.contains("geheim") && !kept.contains(&id("no-pid").to_string()), "{kept}");
    p.quit();
    let mut e = sb.engine();
    let live: Vec<u64> = e.seats.live().map(|s| s.session).collect();
    assert_eq!(live, [id("a")]);
    assert_eq!(e.seats.of(id("a")).unwrap().slot, 1, "dieselbe Figur");
    assert_eq!(e.seats.pane_of(id("a")).unwrap().block, "block:0a");
    run(&mut e, 101.0, 3.0);
    assert_eq!(closed_row(&e, 104.0), [true]);
    for broken in ["{ kaputt", r#"{"sessions":[{"session":1}]}"#, ""] {
        std::fs::write(&path, broken).unwrap();
        assert_eq!(sb.engine().seats.live().count(), 0);
    }
}

fn live(e: &Engine) -> Vec<u64> {
    e.seats.live().map(|s| s.session).collect()
}

#[test]
fn resume_in_another_program_leaves_one_session_per_process() {
    let sb = Sandbox::new("resume");
    let (mut p, q) = (Program::new(), Program::new());
    let mut e = always(&sb);
    from(&mut e, &p, "a", STOP);
    from(&mut e, &p, "a", r#""hook_event_name":"SessionEnd","reason":"prompt_input_exit""#);
    p.quit();
    from(&mut e, &q, "c", EDIT);
    from(&mut e, &q, "c", r#""hook_event_name":"SessionEnd","reason":"resume""#);
    from(&mut e, &q, "a", EDIT);
    assert_eq!(live(&e), [id("a")]);
    assert!(e.st.agents.all(101.0).all(|w| w.0 != id("c")));
    assert_eq!(live(&sb.engine()), [id("a")], "auch nach dem Neustart");
    // Eine Datei von früher mit beiden: je Programm eine, die arbeitende.
    let path = sb.dir.join("sessions.json");
    let seat = |s: &str, act: Value| json!({ "session": id(s), "helper": "claude", "slot": 0, "folder": s, "act": act, "proc": q.proc(), "rex": null });
    for (first, second) in [("a", "c"), ("c", "a")] {
        let working = |s: &str| if s == "a" { json!(Act::Write) } else { Value::Null };
        std::fs::write(&path, json!({ "sessions": [seat(first, working(first)), seat(second, working(second))] }).to_string()).unwrap();
        assert_eq!(live(&sb.engine()), [id("a")]);
    }
}

#[test]
fn every_step_names_the_block_anew() {
    let sb = Sandbox::new("outside");
    let (mut p, q) = (Program::new(), Program::new());
    let mut e = always(&sb);
    let pane = json!({ "block": "block:0a", "server": "unix:///tmp/rex.sock", "pids": [p.proc().pid] });
    let json = format!(r#"{{"session_id":"a","cwd":"/w/a",{STOP}}}"#);
    e.command(&json!({ "cmd": "rex", "on": true }));
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "proc": p.proc(), "rex": pane }));
    assert!(e.seats.pane_of(id("a")).is_some());
    p.quit();
    // Außerhalb von Rex fortgesetzt.
    from(&mut e, &q, "a", EDIT);
    assert!(e.seats.pane_of(id("a")).is_none() && !e.has_terminals());
}

#[test]
fn a_late_older_step_changes_nothing() {
    let sb = Sandbox::new("swapped");
    let p = Program::new();
    let mut e = always(&sb);
    let at = |e: &mut Engine, at: u64, s: &str, rest: &str| {
        let json = format!(r#"{{"session_id":"{s}","cwd":"/w/{s}",{rest}}}"#);
        e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "proc": p.proc(), "at": at }));
    };
    at(&mut e, 100_000, "a", EDIT);
    for late in [ASKS, STOP] {
        at(&mut e, 99_000, "a", late);
        assert_eq!(e.seats.of(id("a")).unwrap().act, Some(Act::Write), "{late}");
    }
    // `/clear`: das Ende der alten kommt nach der neuen an.
    at(&mut e, 102_000, "d", EDIT);
    for late in [r#""hook_event_name":"SessionEnd","reason":"clear""#, STOP] {
        at(&mut e, 101_000, "a", late);
        assert_eq!(live(&e), [id("d")], "{late}");
    }
    // Ohne Stempel (ältere Helfer) wie bisher.
    at(&mut e, 0, "d", STOP);
    assert!(e.seats.of(id("d")).unwrap().act.is_none());
}

#[test]
fn shift_never_takes_an_open_notch_away() {
    let sb = Sandbox::new("shift");
    let mut e = sb.engine();
    // Die Einstellung des Nutzers: Umschalt ist die Ausweichtaste (ab Werk).
    e.command(&json!({ "cmd": "set", "settings": { "aside": { "first": "Shift" } } }));
    e.command(&json!({ "cmd": "rex", "on": true }));
    let shift = json!({ "cmd": "aside_input", "key": true, "near": true, "over": true, "close": true });
    let let_go = json!({ "cmd": "aside_input", "near": true, "close": true });
    // Terminal offen, ohne und mit Tastatur.
    in_rex(&mut e, "a", "block:0a");
    open_card(&mut e, 0.0);
    for focus in [false, true] {
        e.command(&json!({ "cmd": "terminal_focus", "on": focus }));
        for c in [&shift, &json!({ "cmd": "aside_lock", "over": true, "close": true }), &json!({ "cmd": "action", "name": "aside" })] {
            e.command(c);
            run(&mut e, 104.0, 0.1);
            assert!(e.expanded && e.terminal.is_some() && !e.aside.away(), "{focus} {c}");
        }
        e.command(&let_go);
    }
    e.command(&json!({ "cmd": "outside" }));
    // Ohne Terminal, bewusst geöffnet.
    e.command(&json!({ "cmd": "open", "on": true }));
    run(&mut e, 106.0, 1.0);
    e.command(&shift);
    assert!(e.expanded && !e.aside.away());
    e.command(&let_go);
    // Zugeklappt weicht sie weiter aus.
    e.command(&json!({ "cmd": "open", "on": false }));
    run(&mut e, 108.0, 2.0);
    e.command(&shift);
    assert!(e.aside.away() && !e.expanded);
}

/// Dateien, wie Brimsy 0.7.1 sie geschrieben hat, laden mit 0.9.2 weiter.
#[test]
fn files_of_the_older_version_still_load() {
    let sb = Sandbox::new("older");
    std::fs::write(
        sb.dir.join("settings.json"),
        r#"{"notices":{"headphones":false,"charger":true},"alert_sound":"Glass","pages":{"water":true}}"#,
    )
    .unwrap();
    std::fs::write(sb.dir.join("data.json"), r#"{"version":3,"water":[{"at":{"year":2026,"month":1,"day":2,"hour":9,"minute":0,"second":0},"ml":250}]}"#).unwrap();
    let mut e = sb.engine();
    assert_eq!(e.st.settings.notices.gear, notchi_core::settings::GearNews::Off);
    assert!(e.st.settings.notices.charger);
    assert_eq!(e.st.settings.alert_sound, notchi_core::settings::AlertSound::Glass);
    assert_eq!(e.st.store.water.len(), 1);
    assert!(e.st.store.water_reminded.is_none());
    e.command(&json!({ "cmd": "set", "settings": { "notices": { "headphones": "All" } } }));
    e.command(&json!({ "cmd": "headphones", "name": "Buds" }));
    assert!(matches!(e.peek, Some(PeekKind::Gear { .. })));
}

/// Die Farbe kommt vom Cover; schwarzweiße haben keine und die Notch nimmt Weiß.
#[test]
fn a_cover_gives_its_colour() {
    let pixels = |b: u8, g: u8, r: u8| [b, g, r, 255].repeat(64);
    assert!(crate::gfx::ImageData::new(8, 8, pixels(40, 40, 200)).accent_color().is_some_and(|c| c.r > c.b + 0.3));
    assert!(crate::gfx::ImageData::new(8, 8, pixels(90, 90, 90)).accent_color().is_none());
}

#[test]
fn a_stale_sound_file_is_replaced() {
    use notchi_core::chime::{wav, Chime};
    let sb = Sandbox::new("sound");
    let mut e = sb.engine();
    let voice = e.st.settings.alert_sound.voice().unwrap();
    let c = Chime::Water;
    let dir = sb.dir.join("sounds");
    let path = dir.join(format!("{voice:?}-{c:?}.wav"));
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(&path, b"alt").unwrap();
    e.chime(c);
    assert_eq!(std::fs::read(&path).unwrap(), wav(c, voice));
    assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 1);
}

#[test]
fn an_old_sound_file_still_plays_if_it_cannot_be_replaced() {
    use notchi_core::chime::Chime;
    use std::os::unix::fs::PermissionsExt;
    let sb = Sandbox::new("sound-readonly");
    let mut e = sb.engine();
    let voice = e.st.settings.alert_sound.voice().unwrap();
    let c = Chime::Water;
    let dir = sb.dir.join("sounds");
    let path = dir.join(format!("{voice:?}-{c:?}.wav"));
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(&path, b"alt").unwrap();
    requests(&mut e);
    std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o555)).unwrap();
    e.chime(c);
    std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o755)).unwrap();
    assert_eq!(requests(&mut e).iter().filter(|r| r["do"] == "sound").count(), 1);
    assert_eq!(std::fs::read(&path).unwrap(), b"alt");
}

#[test]
fn a_click_on_the_headphones_notice_opens_devices_if_that_page_is_on() {
    let sb = Sandbox::new("gear-click");
    let mut e = sb.engine();
    for on in [true, false] {
        e.command(&json!({ "cmd": "set", "settings": { "pages": { "devices": on } } }));
        e.st.page = PageKind::Music;
        e.command(&json!({ "cmd": "headphones", "name": "Buds" }));
        assert!(matches!(e.peek, Some(PeekKind::Gear { .. })));
        let p = Point { x: e.surface_w / 2.0, y: 4.0 };
        e.pointer_down(p);
        e.pointer_up(p);
        assert!(e.expanded);
        assert_eq!(e.st.page, if on { PageKind::Devices } else { PageKind::Music });
        e.close();
    }
}

fn gear(e: &mut Engine, id: &str, kind: &str, extra: serde_json::Value) {
    let mut c = json!({ "cmd": "gear", "id": id, "name": id, "kind": kind, "connected": true });
    c.as_object_mut().unwrap().extend(extra.as_object().unwrap().clone());
    e.command(&c);
}

fn told(e: &mut Engine) -> Option<(String, Option<u8>)> {
    match e.peek.take() {
        Some(PeekKind::Gear { name, battery, .. }) => Some((name, battery)),
        _ => None,
    }
}

#[test]
fn a_connecting_device_is_news_with_its_battery_and_only_once() {
    let sb = Sandbox::new("gear");
    let mut e = sb.engine();
    gear(&mut e, "old", "mouse", json!({ "present": true }));
    assert_eq!(told(&mut e), None, "beim Start schon da");
    gear(&mut e, "m", "mouse", json!({ "battery": 70 }));
    assert_eq!(told(&mut e), Some(("m".into(), Some(70))));
    gear(&mut e, "m", "mouse", json!({}));
    assert_eq!(told(&mut e), None, "noch da");
    e.command(&json!({ "cmd": "gear", "id": "m", "connected": false }));
    clock::set(130.0, 0.0);
    gear(&mut e, "m", "mouse", json!({}));
    assert_eq!(told(&mut e), None, "kurz weg");
    e.command(&json!({ "cmd": "gear", "id": "m", "connected": false }));
    clock::set(200.0, 0.0);
    gear(&mut e, "m", "mouse", json!({}));
    assert_eq!(told(&mut e), Some(("m".into(), None)));
    gear(&mut e, "p1", "gamepad", json!({}));
    assert!(told(&mut e).is_some());
    gear(&mut e, "p2", "gamepad", json!({}));
    assert_eq!(told(&mut e), None, "derselbe Controller auf zweitem Weg");
}

#[test]
fn what_waking_up_reconnects_is_silent() {
    let sb = Sandbox::new("gear-wake");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "resumed" }));
    clock::set(104.0, 0.0);
    gear(&mut e, "k", "keyboard", json!({}));
    e.command(&json!({ "cmd": "headphones", "name": "Buds" }));
    assert_eq!(told(&mut e), None);
    // Verbunden kurz nach dem Aufwachen, gemeldet erst nach dem Warten.
    clock::set(113.0, 0.0);
    gear(&mut e, "t", "mouse", json!({ "age": 5.0 }));
    assert_eq!(told(&mut e), None);
    gear(&mut e, "n", "mouse", json!({}));
    assert!(told(&mut e).is_some());
}

#[test]
fn gear_notices_follow_the_setting_hidden_devices_and_need_no_page() {
    let sb = Sandbox::new("gear-setting");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "devices": false } } }));
    requests(&mut e);
    gear(&mut e, "a", "mouse", json!({}));
    assert!(told(&mut e).is_some(), "Vorgabe: alle, auch ohne Geräteseite");
    assert!(requests(&mut e).iter().all(|r| r["do"] != "devices"));
    e.command(&json!({ "cmd": "set", "settings": { "notices": { "headphones": "Audio" } } }));
    gear(&mut e, "b", "keyboard", json!({}));
    assert_eq!(told(&mut e), None);
    e.command(&json!({ "cmd": "headphones", "name": "Buds", "id": "AA", "battery": 40 }));
    assert_eq!(told(&mut e), Some(("Buds".into(), Some(40))));
    e.command(&json!({ "cmd": "set", "settings": { "devices": { "hidden": ["mac:AA"] } } }));
    e.command(&json!({ "cmd": "headphones", "name": "Buds", "id": "AA" }));
    assert_eq!(told(&mut e), None, "ausgeblendet");
    e.command(&json!({ "cmd": "set", "settings": { "notices": { "headphones": "Off" } } }));
    gear(&mut e, "c", "mouse", json!({}));
    e.command(&json!({ "cmd": "headphones", "name": "Buds" }));
    assert_eq!(told(&mut e), None);
}

#[test]
fn a_disconnected_device_leaves_the_page_at_once() {
    let sb = Sandbox::new("gear-gone");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "devices": true } } }));
    e.command(&json!({ "cmd": "devices", "readings": [{ "id": "AA", "name": "Maus", "kind": "mouse", "percent": 80 }] }));
    assert_eq!(e.st.devices.all().len(), 1);
    requests(&mut e);
    e.command(&json!({ "cmd": "gear", "id": "AA", "connected": false }));
    assert!(e.st.devices.all().is_empty());
    assert!(requests(&mut e).iter().any(|r| r["do"] == "devices"));
}

#[test]
fn the_wait_for_the_battery_does_not_stretch_the_time_away() {
    let sb = Sandbox::new("gear-wait");
    let mut e = sb.engine();
    gear(&mut e, "m", "mouse", json!({}));
    told(&mut e);
    e.command(&json!({ "cmd": "gear", "id": "m", "connected": false }));
    // Nach 56 s zurück, gemeldet 5 s später.
    clock::set(161.0, 0.0);
    gear(&mut e, "m", "mouse", json!({ "age": 5.0 }));
    assert_eq!(told(&mut e), None);
}

#[test]
fn hidden_devices_saved_with_colons_stay_hidden() {
    let sb = Sandbox::new("gear-hidden");
    std::fs::write(sb.dir.join("settings.json"), r#"{"devices":{"hidden":["mac:AA:BB:00:00:00:01","mac:Maus X"]}}"#).unwrap();
    let mut e = sb.engine();
    assert_eq!(e.st.settings.devices.hidden, ["mac:aa-bb-00-00-00-01", "mac:Maus X"]);
    gear(&mut e, "aa-bb-00-00-00-01", "mouse", json!({}));
    assert_eq!(told(&mut e), None);
}

#[test]
fn earbuds_and_case_are_one_device_and_the_case_does_not_warn() {
    let sb = Sandbox::new("gear-parts");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "devices": true } } }));
    e.command(&json!({ "cmd": "devices", "readings": [{ "id": "AA", "name": "Buds", "kind": "headset",
        "percent": 80, "charging": false, "parts": { "left": 80, "right": 90, "case": 2 } }] }));
    let all = e.st.devices.all();
    assert_eq!(all.len(), 1);
    assert_eq!((all[0].parts.left, all[0].parts.right, all[0].parts.case), (Some(80), Some(90), Some(2)));
    assert_eq!(all[0].battery.map(|b| (b.percent, b.charging)), Some((80, Some(false))));
    assert!(e.peek.is_none(), "das Case warnt nicht");
}

/// Die Meldung „wartet“ einer Sitzung, dann ein Klick darauf.
fn click_notice(e: &mut Engine, extra: serde_json::Value) -> Vec<serde_json::Value> {
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "agents": true } } }));
    let json = r#"{"session_id":"a","cwd":"/w/a","hook_event_name":"Notification","notification_type":"permission_prompt"}"#;
    let mut hook = json!({ "cmd": "hook", "helper": "claude", "json": json });
    hook.as_object_mut().unwrap().extend(extra.as_object().unwrap().clone());
    e.command(&hook);
    run(e, 101.0, 1.0);
    assert!(matches!(e.peek, Some(PeekKind::Agent(_))));
    requests(e);
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0);
    e.pointer_down(at);
    e.pointer_up(at);
    requests(e)
}

fn window_request(all: &[serde_json::Value]) -> Option<&serde_json::Value> {
    all.iter().find(|r| r["do"] == "agent_window")
}

#[test]
fn a_click_on_the_notice_asks_for_its_window_and_falls_back_to_the_agents_page() {
    let sb = Sandbox::new("window");
    let mut e = always(&sb);
    let chain = json!([{ "pid": 4711, "start": 5 }, { "pid": 4712, "start": 6 }]);
    let asked = click_notice(&mut e, json!({ "chain": chain }));
    let r = window_request(&asked).expect("Auftrag");
    assert_eq!((&r["chain"], &r["folder"], r["rex"].is_null()), (&chain, &json!("a"), true));
    assert!(e.peek.is_none() && !e.expanded);
    e.command(&json!({ "cmd": "agents_page" }));
    assert!(e.expanded && e.st.page == PageKind::Agents);
}

#[test]
fn without_a_known_program_the_notice_opens_the_agents_page() {
    let sb = Sandbox::new("window-none");
    let mut e = always(&sb);
    let asked = click_notice(&mut e, json!({}));
    assert!(window_request(&asked).is_none());
    assert!(e.expanded && e.st.page == PageKind::Agents);
}

#[test]
fn a_notice_from_rex_opens_its_terminal_only_with_the_switch_on() {
    let sb = Sandbox::new("window-rex");
    let pane = json!({ "block": "block:0a", "server": "unix:///tmp/rex.sock", "pids": [4711] });
    for on in [true, false] {
        let mut e = always(&sb);
        e.command(&json!({ "cmd": "rex", "on": on }));
        let asked = click_notice(&mut e, json!({ "rex": pane }));
        assert_eq!(window_request(&asked).is_none(), on);
        assert_eq!(e.expanded, on);
        let open = asked.iter().find(|r| r["do"] == "terminal_open");
        assert_eq!(open.is_some(), on);
        if let Some(r) = window_request(&asked) {
            assert_eq!(r["rex"]["block"], "block:0a");
        }
        if on {
            assert_eq!(open.unwrap()["block"], "block:0a");
            assert!(!e.terminal_focused(), "die Tastatur erst nach einem Klick hinein");
        }
    }
}

fn waits_in_rex(e: &mut Engine, session: &str, block: &str) {
    let json = format!(
        r#"{{"session_id":"{session}","cwd":"/w/{session}","hook_event_name":"Notification","notification_type":"permission_prompt"}}"#
    );
    let pane = json!({ "block": block, "server": "unix:///tmp/rex.sock", "pids": [std::process::id()] });
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "rex": pane }));
}

/// Zwei Sitzungen desselben Helfers in Rex; die Meldung kommt von der ersten.
fn click_notice_of_a(e: &mut Engine) -> Vec<String> {
    in_rex(e, "a", "block:0a");
    in_rex(e, "b", "block:0b");
    waits_in_rex(e, "a", "block:0a");
    run(e, 101.0, 1.0);
    assert!(matches!(e.peek, Some(PeekKind::Agent(_))));
    requests(e);
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0);
    e.pointer_down(at);
    e.pointer_up(at);
    asked(e)
}

#[test]
fn the_notice_opens_the_terminal_of_its_own_session_even_without_the_agents_page() {
    let sb = Sandbox::new("notice-own");
    let mut e = always(&sb);
    e.command(&json!({ "cmd": "rex", "on": true }));
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "agents": false } } }));
    assert_eq!(click_notice_of_a(&mut e), ["terminal_open"]);
    assert_eq!(e.terminal.as_ref().map(|t| t.session), Some(id("a")));
    assert_eq!(run(&mut e, 103.0, 1.0).term, 1);
    // Rex hat den Block nicht (tmux, beendet): die Ansicht der Sitzung.
    e.command(&json!({ "cmd": "terminal_unavailable" }));
    assert_eq!(asked(&mut e), ["terminal_close"]);
    assert_eq!(e.seats.detail, Some(id("a")));
}

#[test]
fn the_notice_of_an_ended_session_opens_no_terminal() {
    let sb = Sandbox::new("notice-gone");
    let mut e = always(&sb);
    e.command(&json!({ "cmd": "rex", "on": true }));
    in_rex(&mut e, "b", "block:0b");
    waits_in_rex(&mut e, "a", "block:0a");
    run(&mut e, 101.0, 1.0);
    assert!(matches!(e.peek, Some(PeekKind::Agent(_))));
    hook(&mut e, "a", r#""hook_event_name":"SessionEnd""#);
    requests(&mut e);
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0);
    e.pointer_down(at);
    e.pointer_up(at);
    assert!(!asked(&mut e).contains(&"terminal_open".to_string()));
    assert!(e.terminal.is_none());
}

// ---- Meldungen gleichen Inhalts ----

/// Eine Sitzung in Rex wartet; alle im gleichnamigen Ordner, die Meldungen
/// gleichen sich also.
fn same_folder(e: &mut Engine, session: &str, event: &str) {
    let json = format!(r#"{{"session_id":"{session}","cwd":"/w/{session}/proj",{event}}}"#);
    let block = format!("block:{session}");
    let pane = json!({ "block": block, "server": "unix:///tmp/rex.sock", "pids": [std::process::id()] });
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "rex": pane }));
}

const WAITS: &str = r#""hook_event_name":"Notification","notification_type":"permission_prompt""#;
const ANSWERED: &str = r#""hook_event_name":"PreToolUse","tool_name":"Edit""#;
const DONE: &str = r#""hook_event_name":"Stop""#;
const ENDS: &str = r#""hook_event_name":"SessionEnd""#;

/// Klick auf die gezeigte Meldung: die Sitzung, deren Terminal aufgeht.
fn click_shown(e: &mut Engine, at_s: f64) -> Option<u64> {
    run(e, at_s, 1.0);
    assert!(matches!(e.peek, Some(PeekKind::Agent(_))), "Meldung");
    e.terminal = None;
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0);
    e.pointer_down(at);
    e.pointer_up(at);
    e.terminal.as_ref().map(|t| t.session)
}

fn rex_engine(sb: &Sandbox, sessions: &[&str]) -> Engine {
    let mut e = always(sb);
    e.command(&json!({ "cmd": "rex", "on": true }));
    for s in sessions {
        same_folder(&mut e, s, ANSWERED);
    }
    e
}

/// Die Schritte bei offener Notch, dann zu und der Reihe nach klicken.
fn late_clicks(name: &str, steps: &[(&str, &str)], expected: &[&str]) {
    let sb = Sandbox::new(name);
    let mut e = rex_engine(&sb, &["a", "b", "c"]);
    e.command(&json!({ "cmd": "open", "on": true }));
    for (session, event) in steps {
        same_folder(&mut e, session, event);
    }
    e.command(&json!({ "cmd": "open", "on": false }));
    for (i, s) in expected.iter().enumerate() {
        assert_eq!(click_shown(&mut e, 101.0 + i as f64), Some(id(s)), "{name} {i}");
        e.command(&json!({ "cmd": "open", "on": false }));
    }
    assert!(!matches!(e.peek, Some(PeekKind::Agent(_))), "{name}: keine weitere");
}

#[test]
fn a_late_notice_opens_its_own_session() {
    late_clicks("late-answered", &[("a", WAITS), ("a", ANSWERED), ("b", WAITS)], &["b"]);
    late_clicks("late-replaced", &[("a", WAITS), ("b", WAITS), ("a", ANSWERED), ("a", WAITS)], &["b", "a"]);
    late_clicks("late-done", &[("a", WAITS), ("b", WAITS), ("a", DONE)], &["b", "a"]);
    late_clicks("late-reversed", &[("b", WAITS), ("a", WAITS)], &["b", "a"]);
    late_clicks("late-reversed-answered", &[("b", WAITS), ("a", WAITS), ("b", ANSWERED)], &["a"]);
    late_clicks("late-three", &[("a", WAITS), ("b", WAITS), ("c", WAITS), ("b", ANSWERED)], &["a", "c"]);
    late_clicks("late-ended", &[("a", WAITS), ("b", WAITS), ("a", ENDS)], &["b"]);
}

#[test]
fn an_expired_notice_does_not_lend_its_session() {
    let sb = Sandbox::new("late-expired");
    let mut e = rex_engine(&sb, &["a", "b"]);
    e.command(&json!({ "cmd": "open", "on": true }));
    same_folder(&mut e, "a", WAITS);
    let now = crate::clock::mono();
    let old = e.st.agents.take_late(now).expect("zurückgehalten");
    e.st.agents.later(old, id("a"), now - 181.0);
    same_folder(&mut e, "b", WAITS);
    e.command(&json!({ "cmd": "open", "on": false }));
    assert_eq!(click_shown(&mut e, 101.0), Some(id("b")));
}

#[test]
fn with_the_notch_closed_the_newer_notice_waits_and_opens_its_own_session() {
    let sb = Sandbox::new("closed-same");
    let mut e = rex_engine(&sb, &["a", "b"]);
    same_folder(&mut e, "a", WAITS);
    same_folder(&mut e, "a", ANSWERED);
    same_folder(&mut e, "b", WAITS);
    // Wie in der Vorlage: die neue wartet, bis die sichtbare abgelaufen ist.
    run(&mut e, 101.0, 4.0);
    assert_eq!(click_shown(&mut e, 106.0), Some(id("b")));
}

/// Offen mit aufgeschlagener Sitzung oder mit dem Kalender, dann geht der Zeiger und kommt nach
/// `away` Sekunden wieder. Liefert Feld und Ansicht der Sitzung danach.
fn leave_and_return(keep: &str, away: f64, calendar: bool) -> (bool, Option<u64>, Option<Kind>) {
    let sb = Sandbox::new("place");
    let program = Program::new();
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "keep_place": keep, "pages": { "agents": true } } }));
    from(&mut e, &program, "a", EDIT);
    open_on(&mut e, "agents");
    assert_eq!(e.st.page, PageKind::Agents);
    e.seats.detail = Some(id("a"));
    e.st.panel = calendar.then_some(Kind::Calendar);
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0);
    e.pointer_move(Some(at));
    e.pointer_move(None);
    // Er ist anderswo, wie es Swift vor dem nächsten Schritt meldet.
    e.pointer_check(notchi_core::geom::Point::new(-300.0, 500.0));
    run(&mut e, 202.0, 2.0);
    assert!(!e.expanded && e.st.panel.is_none(), "zugeklappt");
    let back = e.left.as_ref().map_or(0.0, |l| l.at) + away;
    run(&mut e, back - 0.3, 0.1);
    // Die Fläche ist zugeklappt schmal: derselbe Ort, neu gerechnet.
    e.pointer_move(Some(notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0)));
    run(&mut e, back - 0.2, 1.0);
    (e.expanded, e.seats.detail, e.st.panel)
}

#[test]
fn coming_back_in_time_is_where_you_left_off() {
    let session = Some(id("a"));
    assert_eq!(leave_and_return("Normal", 5.0, false), (true, session, None));
    assert_eq!(leave_and_return("Long", 20.0, false), (true, session, None));
    assert_eq!(leave_and_return("Normal", 5.0, true), (true, None, Some(Kind::Calendar)));
    for (keep, away) in [("Normal", 15.0), ("Short", 7.0), ("Off", 1.0)] {
        assert_eq!(leave_and_return(keep, away, false), (true, None, None), "{keep}");
        assert_eq!(leave_and_return(keep, away, true), (true, None, None), "{keep}");
    }
}

#[test]
fn closing_on_purpose_forgets_the_place() {
    let sb = Sandbox::new("place-esc");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "agents": true } } }));
    claude(&mut e, "a", "PreToolUse");
    open_on(&mut e, "agents");
    assert_eq!(e.st.page, PageKind::Agents);
    e.seats.detail = Some(id("a"));
    e.escape();
    assert!(!e.expanded && e.left.is_none());
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0);
    e.pointer_move(None);
    e.pointer_move(Some(at));
    run(&mut e, 202.0, 2.0);
    assert!(e.expanded && e.seats.detail.is_none());
}

#[test]
fn coming_back_in_time_brings_the_terminal_of_the_card_back() {
    let sb = Sandbox::new("place-rex");
    let program = Program::new();
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "agents": true } } }));
    e.command(&json!({ "cmd": "rex", "on": true }));
    let json = format!(r#"{{"session_id":"a","cwd":"/w/a",{EDIT}}}"#);
    let pane = json!({ "block": "block:0a", "server": "unix:///tmp/rex.sock", "pids": [program.proc().pid] });
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json, "proc": program.proc(), "rex": pane }));
    open_on(&mut e, "agents");
    assert!(e.open_terminal(id("a")));
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0);
    e.pointer_move(Some(at));
    e.pointer_move(None);
    e.pointer_check(notchi_core::geom::Point::new(-300.0, 500.0));
    run(&mut e, 202.0, 2.0);
    assert!(!e.expanded && e.terminal.is_none());
    requests(&mut e);
    e.pointer_move(Some(notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0)));
    run(&mut e, 204.0, 1.0);
    assert!(e.terminal.is_some() && requests(&mut e).iter().any(|r| r["do"] == "terminal_open"));
}

fn downloads_on(e: &mut Engine, dir: &std::path::Path) {
    e.command(&json!({ "cmd": "set", "settings": { "shelf_downloads": true, "pages": { "shelf": true } } }));
    e.command(&json!({ "cmd": "downloads_watch", "dir": dir }));
}

/// Meldet eine Änderung und lässt die Zeit laufen; die Namen auf der Ablage.
fn arrive_downloads(e: &mut Engine, from: f64) -> Vec<String> {
    e.command(&json!({ "cmd": "downloads_changed" }));
    run(e, from, 3.0);
    let mut names: Vec<String> = e.st.store.shelf.items.iter().map(|i| notchi_core::shelf::path_name(&i.path)).collect();
    names.sort();
    names
}

#[test]
fn finished_downloads_land_on_the_shelf_and_are_told() {
    let sb = Sandbox::new("downloads");
    let dir = sb.dir.join("Downloads");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join("old.zip"), "x").unwrap();
    std::fs::write(dir.join("half.iso.part"), "x").unwrap();
    let mut e = sb.engine();
    downloads_on(&mut e, &dir);
    let write = |n: &str| std::fs::write(dir.join(n), "data").unwrap();
    let rename = |a: &str, b: &str| std::fs::rename(dir.join(a), dir.join(b)).unwrap();
    // Halbes, Verstecktes, Eigenes und Ordner bleiben liegen.
    for n in ["x.crdownload", "y.opdownload", "z.tmp", ".hidden", "mine.txt"] {
        write(n);
    }
    std::fs::create_dir(dir.join("Folder")).unwrap();
    std::fs::create_dir(dir.join("App.app")).unwrap();
    assert!(arrive_downloads(&mut e, 100.0).is_empty());
    // Umbenennen: fertig. Auch das Halbe von vorher.
    rename("x.crdownload", "report.pdf");
    rename("half.iso.part", "half.iso");
    assert_eq!(arrive_downloads(&mut e, 200.0), ["half.iso", "report.pdf"]);
    assert!(matches!(&e.peek, Some(PeekKind::Download { kept: true, more: 1, .. })), "{:?}", e.peek);
    assert!(dir.join("report.pdf").is_file() && dir.join("old.zip").is_file());
    // Safari: Paket, Datei heraus, Paket weg.
    std::fs::create_dir(dir.join("song.mp3.download")).unwrap();
    std::fs::write(dir.join("song.mp3.download/song.mp3"), "data").unwrap();
    arrive_downloads(&mut e, 250.0);
    rename("song.mp3.download/song.mp3", "song.mp3");
    std::fs::remove_dir(dir.join("song.mp3.download")).unwrap();
    assert!(arrive_downloads(&mut e, 300.0).contains(&"song.mp3".to_string()));
}

#[test]
fn a_click_on_the_download_notice_opens_the_shelf() {
    let sb = Sandbox::new("download-click");
    let dir = sb.dir.join("Downloads");
    std::fs::create_dir_all(&dir).unwrap();
    let mut e = sb.engine();
    downloads_on(&mut e, &dir);
    std::fs::write(dir.join("a.part"), "data").unwrap();
    e.command(&json!({ "cmd": "downloads_changed" }));
    std::fs::rename(dir.join("a.part"), dir.join("a.pdf")).unwrap();
    e.command(&json!({ "cmd": "downloads_changed" }));
    let f = run(&mut e, 100.0, 2.0);
    assert!(matches!(e.peek, Some(PeekKind::Download { .. })));
    let p = Point::new(f.w / 2.0, f.h / 2.0);
    e.pointer_move(Some(p));
    e.pointer_down(p);
    e.pointer_up(p);
    assert!(e.expanded && e.st.page == PageKind::Shelf);
}

#[test]
fn switched_off_nothing_is_watched() {
    let sb = Sandbox::new("downloads-off");
    let dir = sb.dir.join("Downloads");
    std::fs::create_dir_all(&dir).unwrap();
    let mut e = sb.engine();
    assert!(!e.st.settings.shelf_downloads, "ab Werk aus");
    e.command(&json!({ "cmd": "downloads_watch", "dir": dir }));
    assert!(e.downloads.is_none());
    downloads_on(&mut e, &dir);
    assert!(e.downloads.is_some());
    e.command(&json!({ "cmd": "set", "settings": { "shelf_downloads": false } }));
    assert!(e.downloads.is_none());
    std::fs::write(dir.join("a.part"), "x").unwrap();
    std::fs::rename(dir.join("a.part"), dir.join("a.pdf")).unwrap();
    assert!(arrive_downloads(&mut e, 100.0).is_empty());
    // Wieder an: was inzwischen kam, ist Altbestand.
    downloads_on(&mut e, &dir);
    assert!(arrive_downloads(&mut e, 200.0).is_empty());
}

fn ground(e: &mut Engine) -> (f32, f32) {
    run(e, 100.0, 0.1);
    let look = e.skin().look;
    (look.ground.a, look.border.a)
}

fn look_state(e: &mut Engine) -> (Vec<String>, u64) {
    let l = state(e)["looks"].clone();
    let names = l["names"].as_array().unwrap().iter().map(|n| n.as_str().unwrap().to_string()).collect();
    (names, l["chosen"].as_u64().unwrap())
}

#[test]
fn old_style_settings_look_as_before() {
    let sb = Sandbox::new("old-look");
    // So hat die Version davor gespeichert: nur Stil, Seite und Durchsicht.
    std::fs::create_dir_all(&sb.dir).unwrap();
    let old = r#"{"settings_version":6,"style":"Frost","frost_glass":{"mode":"Dark","see_through":0.5},
                  "liquid_glass":{"mode":"Light","see_through":0.9}}"#;
    std::fs::write(sb.dir.join("settings.json"), old).unwrap();
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "appearance", "dark": true }));
    for (style, see, base) in [("Frost", 0.5f32, notchi_core::look::SMOKE), ("Liquid", 0.9, notchi_core::look::GLASS_LIGHT)] {
        e.command(&json!({ "cmd": "set", "settings": { "style": style } }));
        assert_eq!(ground(&mut e), (0.75 - 0.65 * see, base.border.a), "{style}");
    }
    for style in ["Classic", "Smoke", "Light"] {
        e.command(&json!({ "cmd": "set", "settings": { "style": style } }));
        run(&mut e, 101.0, 0.1);
        let mut expected = *notchi_core::look::look_for(e.st.settings.style);
        // "Klassisch" hatte keine Linie: jetzt "Ohne Rand".
        if style == "Classic" {
            expected.border = expected.border.with_alpha(0.0);
        }
        assert_eq!(e.skin().look, expected, "{style}");
        assert_eq!(look_state(&mut e).1, if style == "Classic" { 2 } else { 0 }, "{style}");
    }
}

/// Die Linie am Rand, wie sie gezeichnet wird.
fn line(e: &mut Engine) -> f32 {
    run(e, 200.0, 0.1);
    let cmd = e.canvas[0].cmds.iter().find(|c| c.op == crate::gfx::op::PATH && c.flags & crate::gfx::STROKED != 0).unwrap();
    cmd.color2[3]
}

#[test]
fn classic_without_a_line_is_carried_over_once() {
    let sb = Sandbox::new("line");
    // Wie die Version davor gespeichert hat, mit und ohne die Werte.
    for old in ["{}", r#"{"classic_look":{"opacity":1.0,"grey":0.0,"edge":1.0}}"#] {
        std::fs::write(sb.dir.join("bridge.json"), "{}").unwrap();
        std::fs::write(sb.dir.join("settings.json"), old).unwrap();
        let mut e = sb.engine();
        assert_eq!(look_state(&mut e).1, 2, "Ohne Rand {old}");
        assert_eq!(line(&mut e), 0.0, "{old}");
        e.command(&json!({ "cmd": "style_look", "index": 0 }));
        assert!(line(&mut e) > 0.0, "Standard hat die Linie");
        drop(e);
        // Wer "Standard" wählt, behält es.
        assert_eq!(look_state(&mut sb.engine()).1, 0);
    }
    // Selbst Gemischtes hatte die Linie und behält sie.
    std::fs::write(sb.dir.join("bridge.json"), "{}").unwrap();
    std::fs::write(sb.dir.join("settings.json"), r#"{"classic_look":{"opacity":0.9}}"#).unwrap();
    assert_eq!(sb.engine().st.settings.classic_look.edge, 1.0);
}

#[test]
fn a_new_installation_gets_the_standard_line() {
    let sb = Sandbox::new("line-new");
    std::fs::remove_file(sb.dir.join("bridge.json")).unwrap();
    for _ in 0..2 {
        let mut e = sb.engine();
        assert_eq!(look_state(&mut e).1, 0);
        assert!(line(&mut e) > 0.0);
        e.command(&json!({ "cmd": "set", "settings": { "scale": 1.1 } }));
    }
}

#[test]
fn every_offered_look_can_be_told_apart() {
    let sb = Sandbox::new("apart");
    let mut e = sb.engine();
    for style in ["Classic", "Smoke", "Light", "Frost", "Liquid"] {
        for dark in [true, false] {
            e.command(&json!({ "cmd": "appearance", "dark": dark }));
            e.command(&json!({ "cmd": "set", "settings": { "style": style } }));
            let offered = state(&mut e)["looks"]["presets"].as_u64().unwrap();
            let looks: Vec<_> = (0..offered)
                .map(|i| {
                    e.command(&json!({ "cmd": "style_look", "index": i }));
                    run(&mut e, 100.0, 0.1);
                    e.skin().look
                })
                .collect();
            for (i, a) in looks.iter().enumerate() {
                for b in &looks[..i] {
                    let apart = [a.ground.a - b.ground.a, a.ground.r - b.ground.r, a.border.a - b.border.a];
                    assert!(apart.iter().any(|d| d.abs() * 255.0 > 4.0), "{style} {dark}: {a:?} {b:?}");
                }
            }
        }
    }
}

#[test]
fn prism_is_not_offered_but_stays_as_saved() {
    let sb = Sandbox::new("prism");
    let prism = notchi_core::style_presets::glass_presets(notchi_core::settings::Style::Liquid)[3].1;
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "style": "Liquid", "liquid_glass": prism } }));
    drop(e);
    e = sb.engine();
    let (names, at) = look_state(&mut e);
    assert_eq!((names.len(), at), (4, 3), "drei und die eigene");
    assert_eq!(e.st.settings.liquid_glass, prism);
    // Wer probiert, kommt zu den Werten zurück.
    e.command(&json!({ "cmd": "style_look", "index": 1 }));
    e.command(&json!({ "cmd": "style_look" }));
    assert_eq!(e.st.settings.liquid_glass, prism);
}

#[test]
fn every_style_has_its_looks_and_keeps_the_own_mix() {
    let sb = Sandbox::new("looks");
    let mut e = sb.engine();
    for style in ["Classic", "Smoke", "Light", "Frost", "Liquid"] {
        e.command(&json!({ "cmd": "set", "settings": { "style": style } }));
        let offered = if style == "Liquid" { 3 } else { 4 };
        assert_eq!(look_state(&mut e).0.len(), offered as usize, "{style}");
        for i in 0..offered {
            e.command(&json!({ "cmd": "style_look", "index": i }));
            assert_eq!(look_state(&mut e).1, i, "{style} {i}");
        }
    }
    e.command(&json!({ "cmd": "set", "settings": { "style": "Classic", "classic_look": { "opacity": 0.8 } } }));
    let (names, at) = look_state(&mut e);
    assert_eq!((names.len(), at), (5, 4), "Eigene");
    assert_eq!(ground(&mut e).0, 0.8, "Klassisch wird durchsichtig");
    e.command(&json!({ "cmd": "style_look", "index": 1 }));
    e.command(&json!({ "cmd": "style_look", "index": 3 }));
    assert_eq!(look_state(&mut e), (look_state(&mut e).0, 3));
    assert_eq!(look_state(&mut e).0.len(), 5, "die eigene bleibt wählbar");
    e.command(&json!({ "cmd": "style_look" }));
    assert_eq!(e.st.settings.classic_look.opacity, 0.8);
    // Glas: Hell/Dunkel bleibt, der Randglanz wirkt.
    e.command(&json!({ "cmd": "set", "settings": { "style": "Liquid", "liquid_glass": { "mode": "Dark" } } }));
    e.command(&json!({ "cmd": "style_look", "index": 1 }));
    assert_eq!(e.st.settings.liquid_glass.mode, notchi_core::glass_prefs::GlassMode::Dark);
    assert!(ground(&mut e).1 < notchi_core::look::SMOKE.border.a);
    // Jedes Vorschaubild zeichnet etwas.
    for what in ["Classic", "Frost:2", "Liquid:own"] {
        e.preview_look(what);
        assert!(!e.canvas[1].cmds.is_empty(), "{what}");
    }
}

#[test]
fn shape_and_line_follow_the_original() {
    let sand = Sandbox::new("shape");
    let mut e = sand.engine();
    e.command(&json!({ "cmd": "set", "settings": { "style": "Frost" } }));
    e.command(&json!({ "cmd": "open", "on": true }));
    let f = run(&mut e, 100.0, 2.0);
    // Die Seite hat Radius 32: Schulter 22 wie im Original.
    assert_eq!((f.radius, f.shoulder, f.shoulder_h), (32.0, 22.0, 22.0));
    let c = &e.canvas[0];
    let paths: Vec<_> = c.cmds.iter().filter(|c| c.op == crate::gfx::op::PATH).take(2).collect();
    let (fill, line) = (paths[0], paths[1]);
    assert_eq!(fill.flags, crate::gfx::FILL);
    assert_eq!(line.flags, crate::gfx::STROKED | crate::gfx::FADED);
    // Die Linie ist die Form ohne die obere Kante und blendet an der Schulter ein.
    assert_eq!(line.len, fill.len - 1);
    assert_eq!(line.a[1], 0.0);
    assert!((line.a[2] - 22.0 * 0.4).abs() < 1e-4);
}

#[test]
fn outline_for_the_glass_spans_body_and_shoulders() {
    for (w, h, radius) in [(180.0, 34.0, 14.0), (400.0, 260.0, 32.0), (60.0, 6.0, 14.0)] {
        let (_, s, sh) = draw::shape_of(w, h, radius);
        let segs = outline_segs(w, h, radius);
        assert_eq!((segs[0].p[0], segs[0].p[1]), (0.0, 0.0));
        let ends = segs.iter().filter(|g| g.kind != 4).map(|g| {
            let i = if g.kind == 3 { 4 } else { 0 };
            (g.p[i], g.p[i + 1])
        });
        let ends: Vec<_> = ends.collect();
        assert!(ends.iter().all(|&(x, y)| x >= -1e-3 && x <= w + 2.0 * s + 1e-3 && y >= -1e-3 && y <= h + 1e-3));
        assert!(ends.iter().any(|&(x, y)| (x - s).abs() < 1e-3 && (y - sh).abs() < 1e-3));
        assert!(ends.iter().any(|&(x, y)| (x - (w + 2.0 * s)).abs() < 1e-3 && y.abs() < 1e-3));
    }
}

/// Die Einstellungen des Berichts: Helfer schauen nur kurz vorbei.
fn glancing(sb: &Sandbox) -> (Engine, Frame) {
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "mascot_mood": "Quiet", "agents": { "show": "Glances" } } }));
    let f = run(&mut e, 100.0, 1.0);
    (e, f)
}

/// Eine Meldung; der Zeiger liegt danach unter der zugeklappten Form.
fn on_the_notice(e: &mut Engine) -> Point {
    hook(e, "a", r#""hook_event_name":"Notification","notification_type":"permission_prompt""#);
    let f = run(e, 101.0, 1.0);
    assert!(e.peek.is_some() && f.body_h > CLOSED_H + 20.0);
    Point::new(f.w / 2.0, 50.0)
}

/// Die Meldung geht, danach kommt und geht ein Helfer zu Besuch.
fn notice_ends_and_a_visit_passes(e: &mut Engine) {
    e.end_peek();
    hook(e, "b", r#""hook_event_name":"UserPromptSubmit""#);
    hook(e, "b", r#""hook_event_name":"Stop""#);
}

fn stays_closed(e: &mut Engine, from: f64, secs: f64) {
    let mut t = from;
    while t < from + secs {
        let f = e.frame(t, 0.0, 0.0);
        assert_eq!(f.open, 0, "von selbst aufgeklappt bei {t}");
        t += 1.0 / 60.0;
    }
}

#[test]
fn a_pointer_that_was_only_on_the_notice_opens_nothing_later() {
    let sb = Sandbox::new("stale-notice");
    let (mut e, _) = glancing(&sb);
    let at = on_the_notice(&mut e);
    e.pointer_move(Some(at));
    // Kein Verlassen: die Meldung geht einfach weg.
    notice_ends_and_a_visit_passes(&mut e);
    stays_closed(&mut e, 102.0, 30.0);
}

#[test]
fn a_resting_pointer_under_a_shrinking_notice_does_not_open() {
    let sb = Sandbox::new("shrink");
    let (mut e, _) = glancing(&sb);
    let at = on_the_notice(&mut e);
    e.pointer_move(Some(at));
    e.pointer_move(None);
    e.end_peek();
    e.frame(102.0, 0.0, 0.0);
    // AppKit meldet den ruhenden Zeiger erneut, die Form schrumpft noch.
    e.pointer_move(Some(at));
    stays_closed(&mut e, 102.02, 10.0);
}

#[test]
fn the_window_margin_beside_the_shape_is_not_the_notch() {
    let sb = Sandbox::new("margin");
    let (mut e, _) = glancing(&sb);
    on_the_notice(&mut e);
    e.end_peek();
    let f = e.frame(102.0, 0.0, 0.0);
    e.pointer_move(Some(Point::new(2.0, f.body_h + 3.0)));
    stays_closed(&mut e, 102.02, 10.0);
}

#[test]
fn a_real_pointer_still_opens_and_a_return_while_closing_too() {
    let sb = Sandbox::new("real");
    let (mut e, f) = glancing(&sb);
    let on = Point::new(f.w / 2.0, 10.0);
    e.pointer_move(Some(on));
    assert_eq!(e.frame(101.05, 0.0, 0.0).open, 0, "erst nach der Zeit");
    let f = run(&mut e, 101.06, 1.0);
    assert_eq!(f.open, 1);
    e.pointer_move(None);
    let mut t = 102.1;
    let mut f = e.frame(t, 0.0, 0.0);
    while f.open == 1 {
        t += 1.0 / 60.0;
        f = e.frame(t, 0.0, 0.0);
    }
    // Die Form schließt sich noch und ist breiter als zugeklappt.
    e.pointer_move(Some(Point::new(f.w / 2.0, 40.0)));
    assert_eq!(run(&mut e, t + 0.02, 0.5).open, 1);
}

#[test]
fn a_missed_exit_is_made_up_from_the_real_pointer() {
    let sb = Sandbox::new("missed");
    let (mut e, f) = glancing(&sb);
    let on = Point::new(f.w / 2.0, 10.0);
    e.pointer_move(Some(on));
    assert!(!e.pointer_check(on), "er liegt auf der Notch");
    assert_eq!(run(&mut e, 101.0, 1.0).open, 1);
    assert!(e.pointer_check(Point::new(-300.0, 500.0)));
    assert!(!e.pointer_check(Point::new(-300.0, 500.0)), "nur einmal");
    assert_eq!(run(&mut e, 102.0, 2.0).open, 0);
    // Von selbst führt die Nachfrage nie hinein.
    assert!(!e.pointer_check(on));
    stays_closed(&mut e, 104.0, 2.0);
}

#[test]
fn a_held_notice_stays_while_the_pointer_is_on_it() {
    let sb = Sandbox::new("held");
    let (mut e, _) = glancing(&sb);
    let at = on_the_notice(&mut e);
    e.pointer_move(Some(at));
    run(&mut e, 102.0, 30.0);
    assert!(e.peek.is_some() && !e.pointer_check(at));
    assert!(e.pointer_check(Point::new(at.x, 400.0)));
    run(&mut e, 132.0, 10.0);
    assert!(e.peek.is_none());
}

/// Ein Zeiger an fester Stelle des Bildschirms, `x` ab der Mitte der Notch.
/// Wie in Swift: die linke Fensterkante sitzt auf ganzen Punkten, die
/// Koordinate in der Fläche wandert deshalb beim Größenwechsel.
fn on_screen(e: &mut Engine, center: f32, k: f32, x: f32, y: f32) -> Point {
    let left = (center - e.surface_w * k / 2.0).round();
    e.screen_pointer(Point::new(center + x, y));
    Point::new((center + x - left) / k, y / k)
}

/// Wie Swift vor jedem Schritt: wo der Zeiger ist, ab der Mitte der Fläche.
fn at_rest(e: &mut Engine, dx: f32, y: f32) -> Point {
    let p = on_screen(e, 700.0, 1.0, dx, y);
    e.pointer_check(p);
    p
}

fn click(e: &mut Engine, p: Point) {
    e.pointer_down(p);
    e.pointer_up(p);
}

/// Zeiger neben der zugeklappten Form, darunter wächst ein HUD.
fn hud_over_a_resting_pointer(e: &mut Engine, f: &Frame) -> f32 {
    let dx = f.body_w / 2.0 + 25.0;
    assert!(dx < 108.0, "unter dem HUD: {dx}");
    at_rest(e, dx, 10.0);
    e.offer_hud(crate::state::HudKind::Volume { level: 50, muted: false });
    let f = e.frame(101.02, 0.0, 0.0);
    assert!(e.hud.is_some() && f.w / 2.0 > dx);
    dx
}

/// Der Zeiger ruht, und Swift fragt vor jedem Schritt nach ihm.
fn rests(e: &mut Engine, from: f64, secs: f64, dx: f32, y: f32) {
    let mut t = from;
    while t < from + secs {
        at_rest(e, dx, y);
        assert_eq!(e.frame(t, 0.0, 0.0).open, 0, "von selbst aufgeklappt bei {t}");
        t += 1.0 / 60.0;
    }
}

#[test]
fn a_hud_growing_under_a_resting_pointer_opens_nothing() {
    let sb = Sandbox::new("hud-rest");
    let (mut e, f) = glancing(&sb);
    let dx = hud_over_a_resting_pointer(&mut e, &f);
    // Das nachgelieferte mouseEntered an derselben Stelle.
    let p = at_rest(&mut e, dx, 10.0);
    e.pointer_move(Some(p));
    rests(&mut e, 101.04, 5.0, dx, 10.0);
}

#[test]
fn a_real_move_onto_the_hud_still_opens() {
    let sb = Sandbox::new("hud-move");
    let (mut e, f) = glancing(&sb);
    let dx = hud_over_a_resting_pointer(&mut e, &f);
    let p = at_rest(&mut e, dx - 4.0, 12.0);
    e.pointer_move(Some(p));
    assert_eq!(run(&mut e, 101.04, 0.5).open, 1);
}

#[test]
fn a_notice_that_ends_lets_the_resting_pointer_go() {
    let sb = Sandbox::new("end-rest");
    let (mut e, _) = glancing(&sb);
    on_the_notice(&mut e);
    let p = at_rest(&mut e, 0.0, 10.0);
    e.pointer_move(Some(p));
    notice_ends_and_a_visit_passes(&mut e);
    e.frame(102.0, 0.0, 0.0);
    let p = at_rest(&mut e, 0.0, 10.0);
    e.pointer_move(Some(p));
    rests(&mut e, 102.02, 30.0, 0.0, 10.0);
    // Eine echte Bewegung öffnet, ohne vorher zu verlassen.
    let p = at_rest(&mut e, 5.0, 10.0);
    e.pointer_move(Some(p));
    assert_eq!(run(&mut e, 133.0, 0.5).open, 1);
}

#[test]
fn a_hud_over_a_notice_lets_the_pointer_go_too() {
    let sb = Sandbox::new("hud-notice");
    let (mut e, _) = glancing(&sb);
    on_the_notice(&mut e);
    let p = at_rest(&mut e, 0.0, 10.0);
    e.pointer_move(Some(p));
    e.offer_hud(crate::state::HudKind::Volume { level: 50, muted: false });
    hook(&mut e, "b", r#""hook_event_name":"UserPromptSubmit""#);
    hook(&mut e, "b", r#""hook_event_name":"Stop""#);
    rests(&mut e, 102.0, 30.0, 0.0, 10.0);
}

#[test]
fn only_a_click_on_the_visible_shape_opens() {
    let sb = Sandbox::new("click-margin");
    let (mut e, f) = glancing(&sb);
    click(&mut e, Point::new(f.w / 2.0, f.body_h + 8.0));
    stays_closed(&mut e, 101.0, 1.0);
    e.pointer_down(Point::new(f.w / 2.0, 10.0));
    e.pointer_up(Point::new(f.w / 2.0, 200.0));
    stays_closed(&mut e, 102.0, 1.0);
    click(&mut e, Point::new(f.w / 2.0, 10.0));
    assert_eq!(run(&mut e, 103.0, 0.5).open, 1);
}

#[test]
fn a_click_on_hud_or_notice_opens_as_before() {
    let sb = Sandbox::new("click-hud");
    let (mut e, _) = glancing(&sb);
    e.offer_hud(crate::state::HudKind::Volume { level: 50, muted: false });
    let f = run(&mut e, 101.0, 0.6);
    click(&mut e, Point::new(f.w / 2.0 + 90.0, 20.0));
    assert_eq!(run(&mut e, 101.6, 0.5).open, 1);
    e.command(&json!({ "cmd": "outside" }));
    run(&mut e, 103.0, 2.0);
    let at = on_the_notice(&mut e);
    click(&mut e, at);
    assert!(e.expanded);
}

const SCALES: [f32; 4] = [0.56, 0.8, 1.0, 1.25];

/// Der Zeiger ruht auf dem Bildschirm; nach jedem Fensterwechsel meldet macOS
/// ihn erneut.
fn stays_under(e: &mut Engine, from: f64, secs: f64, center: f32, k: f32, x: f32, y: f32) {
    let mut t = from;
    while t < from + secs {
        // Erst wächst oder schrumpft das Fenster, dann kommt die Meldung.
        let p = on_screen(e, center, k, x, y);
        e.pointer_check(p);
        assert_eq!(e.frame(t, 0.0, 0.0).open, 0, "Skalierung {k}, Mitte {center}: offen bei {t}");
        let p = on_screen(e, center, k, x, y);
        e.pointer_move(Some(p));
        t += 1.0 / 60.0;
    }
}

#[test]
fn a_resting_pointer_stays_resting_at_every_scale() {
    for k in SCALES {
        for center in [700.0, 700.3, 700.5, 700.7] {
            // Ein HUD wächst neben der Form unter ihn.
            let sb = Sandbox::new("scale-hud");
            let (mut e, f) = glancing(&sb);
            let x = (f.body_w / 2.0 + 25.0) * k;
            let p = on_screen(&mut e, center, k, x, 10.0 * k);
            e.pointer_check(p);
            e.offer_hud(crate::state::HudKind::Volume { level: 50, muted: false });
            stays_under(&mut e, 101.02, 4.0, center, k, x, 10.0 * k);
            drop((e, sb));
            // Eine Meldung endet über ihm.
            let sb = Sandbox::new("scale-end");
            let (mut e, _) = glancing(&sb);
            on_the_notice(&mut e);
            let p = on_screen(&mut e, center, k, 3.0, 10.0 * k);
            e.pointer_check(p);
            e.pointer_move(Some(p));
            notice_ends_and_a_visit_passes(&mut e);
            stays_under(&mut e, 102.0, 8.0, center, k, 3.0, 10.0 * k);
        }
    }
}

#[test]
fn a_slow_movement_adds_up() {
    let sb = Sandbox::new("slow");
    let (mut e, f) = glancing(&sb);
    let dx = hud_over_a_resting_pointer(&mut e, &f);
    for step in 0..5 {
        let p = at_rest(&mut e, dx - 0.2 * step as f32, 10.0);
        e.pointer_move(Some(p));
        assert_eq!(e.hovering, step >= 3, "Schritt {step}");
    }
}

#[test]
fn a_quick_landing_opens_although_the_shape_changes_at_once() {
    for k in SCALES {
        let sb = Sandbox::new("landing");
        let (mut e, _) = glancing(&sb);
        let p = on_screen(&mut e, 700.3, k, 400.0, 300.0);
        e.pointer_check(p);
        // Gelandet; Swift fragt, bevor das mouseEntered ankommt, und im
        // selben Schritt wechselt die Form.
        let p = on_screen(&mut e, 700.3, k, 2.0, 10.0 * k);
        e.pointer_check(p);
        e.offer_hud(crate::state::HudKind::Volume { level: 50, muted: false });
        e.frame(101.02, 0.0, 0.0);
        let p = on_screen(&mut e, 700.3, k, 2.0, 10.0 * k);
        e.pointer_move(Some(p));
        assert_eq!(run(&mut e, 101.04, 0.6).open, 1, "Skalierung {k}");
    }
}

// ---- Vollbild, Ausweichen, "Nicht stören" ----

/// Eine Aufgabe, die jetzt fällig ist; gemeldet wird sie erst beim Nachsehen.
fn due_task(e: &mut Engine) -> u64 {
    let today = notchi_core::datetime::Date::of(&clock::local_now());
    e.st.store.todo.add("Fällig", Some(today), clock::local_now());
    let id = e.st.store.todo.tasks.last().unwrap().id;
    e.st.store.todo.set_time(id, Some(0));
    id
}

fn sounds(e: &mut Engine) -> usize {
    requests(e).iter().filter(|r| r["do"] == "sound").count()
}

fn fullscreen(e: &mut Engine, on: bool) {
    e.command(&json!({ "cmd": "fullscreen", "on": on }));
}

/// Der Wecker, der gerade steht.
pub(super) fn alarm(e: &Engine) -> Option<PeekKind> {
    match e.mode() {
        Mode::Peek(k @ (PeekKind::PhaseOver | PeekKind::TimerOver)) => Some(k),
        _ => None,
    }
}

fn task_shown(e: &Engine, id: u64) -> bool {
    e.mode() == Mode::Peek(PeekKind::Task(id))
}

#[test]
fn in_full_screen_reminders_wait_silently_and_come_after() {
    let sb = Sandbox::new("full-wait");
    let mut e = sb.engine();
    requests(&mut e);
    fullscreen(&mut e, true);
    let id = due_task(&mut e);
    e.check_tasks();
    assert!(e.peek.is_none() && sounds(&mut e) == 0, "ungesehen, also noch nicht");
    fullscreen(&mut e, false);
    assert!(task_shown(&e, id));
    assert_eq!(sounds(&mut e), 1);
}

#[test]
fn full_screen_takes_a_visible_reminder_back_and_closes_the_notch() {
    let sb = Sandbox::new("full-back");
    let mut e = sb.engine();
    let id = due_task(&mut e);
    e.check_tasks();
    assert!(task_shown(&e, id));
    requests(&mut e);
    fullscreen(&mut e, true);
    assert!(e.peek.is_none());
    fullscreen(&mut e, false);
    assert!(task_shown(&e, id), "kommt wieder");
    assert_eq!(sounds(&mut e), 0, "ohne zweiten Ton");
    e.command(&json!({ "cmd": "open", "on": true }));
    fullscreen(&mut e, true);
    assert!(!e.expanded);
    assert_eq!(run(&mut e, 101.0, 1.0).fps, 0.0, "versteckt: keine Bilder");
}

#[test]
fn a_pomodoro_that_ends_in_full_screen_rings_after_it() {
    let sb = Sandbox::new("full-pomo");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "sound": true, "open_on_end": true } } }));
    clock::set(100.0, 1_800_000_000.0);
    e.st.pomodoro.toggle(clock::wall());
    fullscreen(&mut e, true);
    requests(&mut e);
    let f = e.frame(161.0, 1_800_000_061.0, 0.0);
    assert!(f.open == 0 && sounds(&mut e) == 0);
    fullscreen(&mut e, false);
    assert_eq!(alarm(&e), Some(PeekKind::PhaseOver));
    assert_eq!(sounds(&mut e), 1);
}

#[test]
fn in_full_screen_helpers_wait_nothing_else_shows_and_the_figure_does_not_rest() {
    let sb = Sandbox::new("full-rest");
    let mut e = sb.engine();
    requests(&mut e);
    fullscreen(&mut e, true);
    hook(&mut e, "a", r#""hook_event_name":"Notification","notification_type":"permission_prompt""#);
    assert!(e.peek.is_none() && sounds(&mut e) == 0);
    e.command(&json!({ "cmd": "language", "short": "DE", "layout": "Deutsch" }));
    assert_eq!(e.mode(), Mode::Closed);
    assert!(!e.can_rest());
    fullscreen(&mut e, false);
    assert!(matches!(e.peek, Some(PeekKind::Agent(_))));
}

#[test]
fn a_pomodoro_does_not_open_over_a_standing_reminder() {
    let sb = Sandbox::new("pomo-back");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "sound": true, "open_on_end": true } } }));
    clock::set(100.0, 1_800_000_000.0);
    e.st.pomodoro.toggle(clock::wall());
    let id = due_task(&mut e);
    e.frame(150.0, 1_800_000_050.0, 0.0);
    e.check_tasks();
    assert!(task_shown(&e, id));
    requests(&mut e);
    assert_eq!(e.frame(161.0, 1_800_000_061.0, 0.0).open, 0, "nicht über die Erinnerung");
    assert!(task_shown(&e, id));
    assert_eq!(sounds(&mut e), 1, "das Ende klingt pünktlich");
    // Die Erinnerung läuft aus: jetzt öffnet sie, einmal und wieder zu.
    assert_eq!(e.frame(171.0, 1_800_000_071.0, 0.0).open, 0);
    assert_eq!(alarm(&e), Some(PeekKind::PhaseOver));
    e.frame(192.0, 1_800_000_092.0, 0.0);
    assert!(alarm(&e).is_none() && e.peek.is_none());
}

#[test]
fn a_reminder_comes_back_after_the_notch_was_opened_on_purpose() {
    let sb = Sandbox::new("opened-back");
    let mut e = sb.engine();
    let id = due_task(&mut e);
    e.check_tasks();
    requests(&mut e);
    e.command(&json!({ "cmd": "open", "on": true }));
    assert!(e.expanded && e.peek.is_none());
    e.command(&json!({ "cmd": "open", "on": false }));
    assert!(task_shown(&e, id));
    assert_eq!(sounds(&mut e), 0, "ohne zweiten Ton");
}

fn aside(e: &mut Engine, on: bool) {
    e.command(&json!({ "cmd": "aside_input", "key": on, "near": on }));
}

#[test]
fn a_hidden_notch_leaves_no_line_when_it_steps_aside() {
    for (hidden, h) in [(false, 4.0), (true, 0.0)] {
        let sb = Sandbox::new("aside-line");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "set", "settings": { "minimal": hidden, "closed_hidden": hidden } }));
        run(&mut e, 100.0, 1.0);
        aside(&mut e, true);
        run(&mut e, 101.0, 1.0);
        assert!(e.aside.away());
        assert_eq!(e.resting_geom().h, h);
    }
}

#[test]
fn a_reminder_waits_out_stepping_aside() {
    let sb = Sandbox::new("aside-stay");
    let mut e = sb.engine();
    let id = due_task(&mut e);
    e.check_tasks();
    requests(&mut e);
    aside(&mut e, true);
    run(&mut e, 101.0, 40.0);
    assert!(task_shown(&e, id), "läuft ungesehen nicht ab");
    aside(&mut e, false);
    run(&mut e, 141.0, 1.0);
    assert!(task_shown(&e, id));
    assert_eq!(sounds(&mut e), 0);
    run(&mut e, 142.0, 6.0);
    assert!(e.peek.is_none(), "danach läuft die Zeit");
}

#[test]
fn a_reminder_due_while_aside_comes_on_return() {
    let sb = Sandbox::new("aside-due");
    let mut e = sb.engine();
    requests(&mut e);
    aside(&mut e, true);
    let id = due_task(&mut e);
    e.check_tasks();
    assert!(e.peek.is_none() && sounds(&mut e) == 0);
    aside(&mut e, false);
    assert!(task_shown(&e, id));
    assert_eq!(sounds(&mut e), 1);
}

#[test]
fn a_pomodoro_that_ends_while_aside_does_not_open_unseen() {
    let sb = Sandbox::new("aside-pomo");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "sound": true, "open_on_end": true } } }));
    clock::set(100.0, 1_800_000_000.0);
    e.st.pomodoro.toggle(clock::wall());
    let id = due_task(&mut e);
    e.check_tasks();
    aside(&mut e, true);
    requests(&mut e);
    e.frame(161.0, 1_800_000_061.0, 0.0);
    assert!(!e.expanded, "unsichtbar offen");
    assert_eq!(sounds(&mut e), 1, "der Ton kommt wie im Original");
    aside(&mut e, false);
    assert!(!e.expanded, "bei der Rückkehr nicht offen");
    assert!(task_shown(&e, id));
    run(&mut e, 162.0, 30.0);
    assert!(e.peek.is_none(), "nicht ein zweites Mal aus der Schlange");
}

#[test]
fn a_helper_notice_waits_behind_a_visible_reminder() {
    let sb = Sandbox::new("notice-waits");
    let mut e = sb.engine();
    let id = due_task(&mut e);
    e.check_tasks();
    requests(&mut e);
    hook(&mut e, "a", r#""hook_event_name":"Notification","notification_type":"permission_prompt""#);
    assert!(task_shown(&e, id), "die Erinnerung bleibt");
    assert_eq!(sounds(&mut e), 0, "noch kein Ton");
    run(&mut e, 101.0, 21.0);
    assert!(matches!(e.peek, Some(PeekKind::Agent(_))), "{:?}", e.mode());
}

#[test]
fn a_helper_notice_waits_for_the_end_of_a_hud() {
    let sb = Sandbox::new("notice-hud");
    let mut e = sb.engine();
    run(&mut e, 100.0, 0.5);
    e.command(&json!({ "cmd": "volume", "level": 0.2 }));
    e.command(&json!({ "cmd": "volume", "level": 0.6 }));
    assert!(e.hud.is_some());
    hook(&mut e, "a", r#""hook_event_name":"Notification","notification_type":"permission_prompt""#);
    assert!(e.peek.is_none() && e.hud.is_some(), "der HUD bleibt");
    run(&mut e, 101.0, 2.0);
    assert!(matches!(e.peek, Some(PeekKind::Agent(_))), "{:?}", e.mode());
}

fn dnd_by_settings(e: &mut Engine, on: bool) {
    e.command(&json!({ "cmd": "set", "settings": { "dnd": on } }));
}

fn dnd_by_shortcut(e: &mut Engine, on: bool) {
    assert_ne!(e.st.settings.dnd, on);
    e.command(&json!({ "cmd": "action", "name": "dnd" }));
}

fn dnd_by_page(e: &mut Engine, on: bool) {
    e.st.cmd(crate::commands::Command::SetDnd(on));
    e.run_commands();
}

#[test]
fn the_end_of_do_not_disturb_brings_what_waited_on_every_way() {
    let ways: [fn(&mut Engine, bool); 3] = [dnd_by_settings, dnd_by_shortcut, dnd_by_page];
    for (i, way) in ways.into_iter().enumerate() {
        let sb = Sandbox::new(&format!("dnd-off-{i}"));
        let mut e = sb.engine();
        way(&mut e, true);
        run(&mut e, 100.0, 3.0);
        let id = due_task(&mut e);
        e.check_tasks();
        assert!(e.peek.is_none(), "Weg {i}");
        way(&mut e, false);
        run(&mut e, 104.0, 3.0);
        assert!(task_shown(&e, id), "Weg {i}: {:?}", e.mode());
    }
}

#[test]
fn do_not_disturb_takes_a_visible_reminder_back_on_every_way() {
    let ways: [fn(&mut Engine, bool); 3] = [dnd_by_settings, dnd_by_shortcut, dnd_by_page];
    for (i, way) in ways.into_iter().enumerate() {
        let sb = Sandbox::new(&format!("dnd-on-{i}"));
        let mut e = sb.engine();
        let id = due_task(&mut e);
        e.check_tasks();
        requests(&mut e);
        way(&mut e, true);
        assert!(!task_shown(&e, id), "Weg {i}");
        run(&mut e, 100.0, 3.0);
        way(&mut e, false);
        run(&mut e, 104.0, 3.0);
        assert!(task_shown(&e, id), "Weg {i}: {:?}", e.mode());
        assert_eq!(sounds(&mut e), 0, "Weg {i}: ohne zweiten Ton");
    }
}

#[test]
fn a_pomodoro_under_do_not_disturb_rings_when_it_ends_by_any_way() {
    let ways: [fn(&mut Engine, bool); 3] = [dnd_by_settings, dnd_by_shortcut, dnd_by_page];
    for (i, way) in ways.into_iter().enumerate() {
        let sb = Sandbox::new(&format!("dnd-pomo-{i}"));
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "sound": true, "open_on_end": true } } }));
        way(&mut e, true);
        clock::set(100.0, 1_800_000_000.0);
        e.st.pomodoro.toggle(clock::wall());
        e.frame(161.0, 1_800_000_061.0, 0.0);
        requests(&mut e);
        way(&mut e, false);
        assert_eq!(alarm(&e), Some(PeekKind::PhaseOver), "Weg {i}");
        assert_eq!(sounds(&mut e), 1, "Weg {i}");
    }
}

// ---- Doppelklick ----

/// Ein Klick auf den Knopf `id`; `double`: der zweite eines Doppelklicks.
fn press_on(e: &mut Engine, at: f64, id: &str, double: bool) {
    let r = e.hits.iter().find(|h| h.id == crate::ui::wid(id)).unwrap_or_else(|| panic!("kein Knopf {id}")).rect;
    let p = Point::new(r.x + r.w / 2.0, r.y + r.h / 2.0);
    e.pointer_move(Some(p));
    if double {
        e.double_down(p);
    } else {
        e.pointer_down(p);
    }
    e.frame(at, 0.0, 0.0);
    e.pointer_up(p);
    e.frame(at + 0.02, 0.0, 0.0);
}

#[test]
fn a_double_click_presses_a_button_once_except_for_skipping() {
    let sb = Sandbox::new("double");
    let mut e = sb.engine();
    open_on(&mut e, "pomodoro");
    press_on(&mut e, 202.0, "pomodoro.play", false);
    assert!(e.st.pomodoro.is_running());
    press_on(&mut e, 202.1, "pomodoro.play", true);
    assert!(e.st.pomodoro.is_running(), "der zweite Klick zählt nicht noch einmal");
    press_on(&mut e, 202.2, "pomodoro.play", false);
    assert!(!e.st.pomodoro.is_running(), "der dritte wieder");

    e.command(&json!({ "cmd": "media", "session": { "app_id": "com.apple.Music", "app_name": "Music",
        "title": "Song", "artist": "Band", "duration": 200.0, "position": 50.0, "playing": true, "video": true } }));
    open_on(&mut e, "music");
    requests(&mut e);
    press_on(&mut e, 203.0, "music.forward", false);
    press_on(&mut e, 203.1, "music.forward", true);
    assert_eq!(requests(&mut e).iter().filter(|r| r["cmd"] == "seek").count(), 2);
}

// ---- Hinausgezogene Dateien ----

#[test]
fn a_file_moved_long_after_the_drag_still_leaves_the_shelf() {
    let sb = Sandbox::new("recheck");
    let file = sb.dir.join("a.txt");
    std::fs::write(&file, "x").unwrap();
    let path = file.to_string_lossy().into_owned();
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "drop", "paths": [path] }));
    let id = e.st.store.shelf.items[0].id;
    run(&mut e, 100.0, 0.5);
    requests(&mut e);
    let start = clock::mono();
    e.command(&json!({ "cmd": "drag_done", "ids": [id], "dropped": true }));
    let stats = |e: &mut Engine| requests(e).iter().filter(|r| r["do"] == "stat").count();
    assert_eq!(stats(&mut e), 1, "gleich");
    let answer = |e: &mut Engine, missing: bool| {
        e.command(&json!({ "cmd": "shelf_stat", "items": [{ "path": path, "missing": missing, "size": 1 }] }))
    };
    answer(&mut e, false);
    for after in [1.0, 5.0] {
        let f = e.frame(start + after - 0.5, 0.0, 0.0);
        assert!((f.next_wake - (start + after)).abs() < 0.3, "Weckzeit {after}: {}", f.next_wake - start);
        e.frame(start + after + 0.1, 0.0, 0.0);
        assert_eq!(stats(&mut e), 1, "nach {after} s");
        answer(&mut e, false);
    }
    e.frame(start + 20.1, 0.0, 0.0);
    assert_eq!(stats(&mut e), 1, "nach 20 s");
    answer(&mut e, true);
    assert!(e.st.store.shelf.items.is_empty(), "verschoben");
    e.frame(start + 60.1, 0.0, 0.0);
    e.frame(start + 300.0, 0.0, 0.0);
    assert_eq!(stats(&mut e), 0, "danach Ruhe");
}

// ---- Ruhender Zeiger unter der Form ----

#[test]
fn a_pointer_resting_just_below_the_notch_does_not_open_when_a_hud_grows() {
    for below in [0.0, 1.0, 1.9] {
        let sb = Sandbox::new("below");
        let (mut e, f) = glancing(&sb);
        e.command(&json!({ "cmd": "volume", "level": 0.2 }));
        // Zuletzt anderswo gesehen, dann ohne Meldung hierher.
        let far = Point::new(400.0, 500.0);
        e.screen_pointer(far);
        e.pointer_check(Point::new(far.x, far.y));
        let rest = Point::new(700.0, CLOSED_H + below);
        e.screen_pointer(rest);
        e.pointer_check(Point::new(f.w / 2.0, CLOSED_H + below));
        e.command(&json!({ "cmd": "volume", "level": 0.6 }));
        let g = e.frame(101.1, 0.0, 0.0);
        e.screen_pointer(rest);
        e.pointer_move(Some(Point::new(g.w / 2.0, CLOSED_H + below)));
        stays_closed(&mut e, 101.12, 5.0);
        // Erst eine echte Bewegung öffnet.
        e.screen_pointer(Point::new(rest.x + 3.0, rest.y - 8.0));
        e.pointer_move(Some(Point::new(g.w / 2.0, 10.0)));
        assert_eq!(run(&mut e, 108.0, 1.0).open, 1);
    }
}

// ---- Seiten gleiten, alter Inhalt blendet aus ----

/// Die x-Verschiebung und die Deckkraft, mit der `text` gezeichnet ist.
fn placed(e: &Engine, text: &str) -> Vec<(f32, f32)> {
    let c = &e.canvas[0];
    let mut x = 0.0;
    let mut out = Vec::new();
    for cmd in &c.cmds {
        if cmd.op == crate::gfx::op::TRANSFORM {
            x = cmd.a[4];
        } else if cmd.op == crate::gfx::op::TEXT {
            let at = cmd.off as usize..(cmd.off + cmd.len) as usize;
            if &c.text[at] == text.as_bytes() {
                out.push((x, cmd.color[3]));
            }
        }
    }
    out
}

#[test]
fn pages_slide_past_each_other_and_then_rest() {
    let sb = Sandbox::new("slide");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "lyrics_mode": false } }));
    open_on(&mut e, "pomodoro");
    run(&mut e, 200.0, 2.0);
    let still = e.canvas[0].cmds.len();
    e.swipe(true);
    let f = e.frame(202.02, 0.0, 0.0);
    assert!(f.fps > 0.0);
    // Die gehende steht noch fast am Platz, die neue kommt von rechts.
    assert!(e.canvas[0].cmds.len() > still, "beide Seiten");
    let offsets = |e: &Engine| -> Vec<f32> {
        e.canvas[0].cmds.iter().filter(|c| c.op == crate::gfx::op::TRANSFORM).map(|c| c.a[4]).collect()
    };
    assert!(offsets(&e).iter().any(|x| *x > 100.0), "{:?}", offsets(&e));
    e.frame(202.15, 0.0, 0.0);
    assert!(offsets(&e).iter().any(|x| *x < -100.0), "die alte geht nach links: {:?}", offsets(&e));
    // Die Klickflächen liegen schon am Ziel.
    assert!(e.hits.iter().all(|h| h.rect.x >= 0.0 && h.rect.right() <= e.surface_w));
    let f = run(&mut e, 202.4, 1.5);
    assert!(offsets(&e).iter().all(|x| x.abs() < 100.0), "{:?}", offsets(&e));
    assert_eq!(f.fps, 0.0, "danach keine Bilder mehr");
}

#[test]
fn the_old_content_fades_out_when_the_notch_opens() {
    let sb = Sandbox::new("ghost");
    let mut e = sb.engine();
    run(&mut e, 100.0, 1.0);
    let clock_text = crate::winfmt::time_short(&e.st.local, e.st.settings.time_format);
    let before = placed(&e, &clock_text);
    assert_eq!(before.len(), 1, "{clock_text}");
    e.command(&json!({ "cmd": "open", "on": true }));
    e.frame(101.02, 0.0, 0.0);
    let ghost = placed(&e, &clock_text);
    assert!(ghost.iter().any(|(_, a)| *a > 0.5 && *a < 1.0), "blendet aus: {ghost:?}");
    run(&mut e, 101.2, 2.0);
    assert!(placed(&e, &clock_text).len() <= 1, "kein Geist mehr: {:?}", placed(&e, &clock_text));
    let f = run(&mut e, 103.2, 0.5);
    assert_eq!(f.fps, 0.0);
}

// ---- Bildschirmfoto ----

/// Offen durch den Zeiger, dann legt sich die Auswahl darüber; `on` schaltet sie.
fn snipped(sb: &Sandbox) -> (Engine, std::rc::Rc<std::cell::Cell<bool>>, std::rc::Rc<std::cell::Cell<u32>>) {
    let mut e = sb.engine();
    let (on, asked) = (std::rc::Rc::new(std::cell::Cell::new(false)), std::rc::Rc::new(std::cell::Cell::new(0)));
    let (o, a) = (on.clone(), asked.clone());
    e.snipping = Some(Box::new(move || {
        a.set(a.get() + 1);
        o.get()
    }));
    run(&mut e, 100.0, 0.5);
    e.pointer_move(Some(Point::new(e.surface_w / 2.0, 5.0)));
    run(&mut e, 100.5, 2.0);
    assert!(e.expanded);
    (e, on, asked)
}

/// Wie `run`, mit dem Nachsehen nach dem Zeiger vor jedem Bild, wie in Swift.
fn run_outside(e: &mut Engine, from: f64, secs: f64) {
    for i in 0..(secs * 60.0) as u32 {
        e.pointer_check(Point::new(2000.0, 900.0));
        e.frame(from + f64::from(i) / 60.0, 0.0, 0.0);
    }
}

#[test]
fn a_screenshot_keeps_the_open_notch_until_it_is_over() {
    let sb = Sandbox::new("snip");
    let (mut e, on, asked) = snipped(&sb);
    assert_eq!(asked.get(), 0, "gefragt wird nur, wenn sie schließen will");
    on.set(true);
    e.pointer_move(None);
    e.command(&json!({ "cmd": "outside" }));
    run_outside(&mut e, 103.0, 10.0);
    assert!(e.expanded, "bleibt für die Aufnahme");
    assert!(asked.get() > 1 && asked.get() < 60, "in Abständen: {}", asked.get());
    on.set(false);
    run_outside(&mut e, 113.0, 3.0);
    assert!(!e.expanded, "danach schließt sie");
    let count = asked.get();
    run(&mut e, 116.0, 5.0);
    assert_eq!(asked.get(), count, "zugeklappt wird nicht gefragt");
}

#[test]
fn a_close_already_pending_waits_for_the_screenshot() {
    let sb = Sandbox::new("snip-pending");
    let (mut e, on, _) = snipped(&sb);
    e.pointer_move(None);
    // Die Auswahl beginnt erst, während das Schließen schon läuft.
    on.set(true);
    run(&mut e, 103.0, 5.0);
    assert!(e.expanded);
    on.set(false);
    let f = run(&mut e, 108.0, 3.0);
    assert!(!e.expanded && f.open == 0);
}

#[test]
fn kept_out_of_captures_the_notch_closes_as_usual() {
    let sb = Sandbox::new("snip-hidden");
    let (mut e, on, asked) = snipped(&sb);
    e.command(&json!({ "cmd": "set", "settings": { "hide_in_capture": true } }));
    on.set(true);
    e.pointer_move(None);
    run(&mut e, 103.0, 5.0);
    assert!(!e.expanded);
    assert_eq!(asked.get(), 0);
}

#[test]
fn an_agents_page_asked_for_while_away_leaves_hovering_alone() {
    for cmd in ["fullscreen", "aside_input"] {
        let sb = Sandbox::new(&format!("away-agents-{cmd}"));
        let mut e = sb.engine();
        let away = |e: &mut Engine, on: bool| e.command(&json!({ "cmd": cmd, "on": on, "key": on, "near": on }));
        run(&mut e, 100.0, 0.5);
        away(&mut e, true);
        e.command(&json!({ "cmd": "agents_page" }));
        run(&mut e, 100.5, 1.0);
        assert!(!e.expanded);
        away(&mut e, false);
        run(&mut e, 101.5, 1.0);
        e.pointer_move(Some(Point::new(e.surface_w / 2.0, 5.0)));
        run(&mut e, 102.5, 2.0);
        assert!(e.expanded, "{cmd}: das erste Überfahren öffnet");
    }
}

#[test]
fn a_notch_held_open_for_another_reason_never_asks_for_a_screenshot() {
    type Hold = fn(&mut Engine);
    let holds: [(&str, Hold); 3] = [
        ("planner", |e| e.command(&json!({ "cmd": "planner" }))),
        ("text", |e| {
            e.set_page(PageKind::Todo);
            e.input.focus_field(crate::ui::wid("todo.add"), "", notchi_core::todo::MAX_TITLE);
            e.text_focus = true;
        }),
        ("drag", |e| e.st.drop_zone = Some(notchi_core::shelf::DropVerdict::Keep(1))),
    ];
    for (name, hold) in holds {
        let sb = Sandbox::new(&format!("snip-held-{name}"));
        let (mut e, on, asked) = snipped(&sb);
        hold(&mut e);
        e.pointer_move(None);
        run_outside(&mut e, 103.0, 5.0);
        on.set(true);
        run_outside(&mut e, 108.0, 5.0);
        assert!(e.expanded, "{name}");
        assert_eq!(asked.get(), 0, "{name}: sie schlösse ohnehin nicht");
    }
}

#[test]
fn a_reason_to_stay_arriving_during_a_screenshot_ends_the_asking() {
    let sb = Sandbox::new("snip-then-held");
    let (mut e, on, asked) = snipped(&sb);
    on.set(true);
    e.pointer_move(None);
    run_outside(&mut e, 103.0, 3.0);
    assert!(asked.get() > 0);
    e.command(&json!({ "cmd": "planner" }));
    run_outside(&mut e, 106.0, 2.0);
    let count = asked.get();
    run_outside(&mut e, 108.0, 5.0);
    assert_eq!(asked.get(), count);
    assert!(e.expanded);
}

#[test]
fn after_a_screenshot_every_leaving_closes_the_notch() {
    use notchi_core::settings::HoverOpen;
    // Zurück für lange (nur Klick) oder kürzer, als das Öffnen wartet.
    for (name, open, rest) in [("click", HoverOpen::ClickOnly, 5.0), ("short", HoverOpen::Normal, 0.05)] {
        let sb = Sandbox::new(&format!("snip-back-{name}"));
        let (mut e, on, _) = snipped(&sb);
        e.st.settings.hover = open;
        e.apply_hover();
        let inside = Point::new(e.surface_w / 2.0, 5.0);
        e.pointer_move(None);
        // Die Aufnahme beginnt in der Schließfrist.
        on.set(true);
        run_outside(&mut e, 103.0, 2.0);
        assert!(e.expanded, "{name}: während der Aufnahme offen");
        e.pointer_move(Some(inside));
        e.pointer_check(inside);
        on.set(false);
        let f = run(&mut e, 105.0, rest);
        assert_eq!(f.open, 1, "{name}: unter dem Zeiger offen");
        e.pointer_move(None);
        run_outside(&mut e, 105.0 + rest, 10.0);
        assert!(!e.expanded, "{name}: danach schließt sie");
    }
}

/// Offen über den Zeiger, dann hält `hold` sie fest und der Zeiger geht.
fn held_open(e: &mut Engine, hold: impl FnOnce(&mut Engine)) {
    e.pointer_move(Some(Point::new(50.0, 10.0)));
    run(e, 100.0, 1.5);
    assert!(e.expanded);
    hold(e);
    run(e, 102.0, 0.5);
    e.pointer_move(None);
    run(e, 103.0, 3.0);
    assert!(e.expanded, "sie ist festgehalten");
}

#[test]
fn a_held_notch_does_not_wake_the_engine_and_closes_when_let_go() {
    type Hold = (&'static str, fn(&mut Engine), fn(&mut Engine));
    let holds: [Hold; 4] = [
        ("planner", |e| e.open_planner(None), |e| e.st.cmds.push(crate::commands::Command::ClosePlanner)),
        (
            "field",
            |e| {
                e.command(&json!({ "cmd": "action", "name": "new_task" }));
                assert!(e.text_focus);
            },
            |e| (e.text_focus, e.input.focused) = (false, None),
        ),
        (
            "press",
            |e| (e.input.down, e.input.pressed_id) = (true, Some(crate::ui::wid("x"))),
            |e| e.pointer_up(Point::new(-40.0, 300.0)),
        ),
        (
            "drag",
            |e| e.st.drop_zone = Some(notchi_core::shelf::DropVerdict::Keep(1)),
            |e| e.st.drop_zone = None,
        ),
    ];
    for (name, hold, let_go) in holds {
        let sb = Sandbox::new(&format!("held-{name}"));
        let mut e = sb.engine();
        held_open(&mut e, hold);
        assert_eq!(e.hover.next_deadline(), None, "{name}: nichts läuft ab, solange sie gehalten wird");
        let_go(&mut e);
        run(&mut e, 107.0, 2.0);
        assert!(!e.expanded, "{name}: losgelassen schließt sie wie gewohnt");
    }
}

#[test]
fn a_returning_pointer_keeps_the_released_notch_open() {
    let sb = Sandbox::new("held-back");
    let mut e = sb.engine();
    held_open(&mut e, |e| e.st.drop_zone = Some(notchi_core::shelf::DropVerdict::Keep(1)));
    let middle = Point::new(e.surface_w / 2.0, 50.0);
    e.pointer_move(Some(middle));
    e.st.drop_zone = None;
    run(&mut e, 107.0, 2.0);
    assert!(e.expanded);
}

/// Die Figurenseite eines Helfers setzt nur seine Figur zurück.
#[test]
fn resetting_one_helpers_mascot_keeps_the_others_and_the_general_one() {
    let sb = Sandbox::new("reset-mascot");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "mascot_kind": "Michi", "mascot_name": "Mia" } }));
    for h in ["claude", "codex"] {
        e.command(&json!({ "cmd": "agent_mascot", "helper": h, "on": true, "kind": "Buh" }));
    }
    let mut from = serde_json::to_value(&e.st.settings).unwrap();
    from["agent_mascots"].as_object_mut().unwrap().remove("claude");
    e.command(&json!({ "cmd": "reset", "keys": ["agent_mascots"], "from": from }));
    let s = &e.st.settings;
    assert_eq!(s.agent_mascots.get(Helper::Claude), None);
    assert!(s.agent_mascots.get(Helper::Codex).is_some());
    assert_eq!((s.mascot_kind, s.mascot_name.as_str()), (notchi_core::settings::MascotKind::Michi, "Mia"));
}

/// Jeder Schalter von "Character" wirkt; zusammen ergeben sie wieder einen
/// Charakter.
#[test]
fn each_antic_is_switched_alone_and_reset_brings_the_character_back() {
    use notchi_core::antics::Antics;
    use notchi_core::settings::MascotMood;
    let sb = Sandbox::new("antics");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "mood", "mood": "Normal" }));
    e.command(&json!({ "cmd": "antic", "key": "petted", "on": false }));
    let s = &e.st.settings;
    assert_eq!((s.antics().petted, s.antics().celebrates, s.mascot_own.is_some()), (false, true, true));
    let state: Value = serde_json::from_str(&e.state_json()).unwrap();
    assert_eq!((&state["antics_count"], &state["antics_own"]), (&json!([21, 34]), &json!(true)));
    e.command(&json!({ "cmd": "antic", "key": "petted", "on": true }));
    assert_eq!((e.st.settings.mascot_own, e.st.settings.mascot_mood), (None, MascotMood::Normal));
    e.command(&json!({ "cmd": "antic", "key": "keys", "on": true }));
    e.command(&json!({ "cmd": "reset", "keys": ["mascot_mood", "mascot_own"] }));
    assert_eq!(e.st.settings.antics(), Antics::from(e.st.settings.mascot_mood));
    assert_eq!(e.st.settings.mascot_own, None);
}

/// Jede der 32 Animationen des Macs geht einzeln aus; der Zähler stimmt, und ohne die
/// letzte geht die Gruppe aus und kommt ganz zurück.
#[test]
fn single_animations_are_switched_and_counted() {
    use notchi_core::antics::Bit;
    let sb = Sandbox::new("antic-bits");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "mood", "mood": "Playful" }));
    let state = |e: &Engine| serde_json::from_str::<Value>(&e.state_json()).unwrap();
    let bits = state(&e)["antic_bits"].as_array().unwrap().clone();
    assert_eq!(bits.len(), 32);
    assert!(!bits.iter().any(|b| b["key"] == "NumLock" || b["key"] == "Airplane"));
    assert!(bits.iter().all(|b| b["on"] == json!(true) && b["group"].is_string()), "{bits:?}");
    for (i, b) in bits.iter().enumerate() {
        e.command(&json!({ "cmd": "antic_bit", "key": b["key"], "on": false }));
        assert_eq!(state(&e)["antic_bits"][i]["on"], json!(false), "{b}");
        e.command(&json!({ "cmd": "mood", "mood": "Playful" }));
    }
    e.command(&json!({ "cmd": "antic_bit", "key": "Loud", "on": false }));
    assert_eq!((&state(&e)["antics_count"], &state(&e)["antics_own"]), (&json!([33, 34]), &json!(true)));
    e.command(&json!({ "cmd": "antic_bit", "key": "Camera", "on": false }));
    e.command(&json!({ "cmd": "antic_bit", "key": "Microphone", "on": false }));
    assert_eq!(state(&e)["antics"]["calls"], json!(false));
    e.command(&json!({ "cmd": "antic", "key": "calls", "on": true }));
    assert!(e.st.settings.antics().does(Bit::Camera) && e.st.settings.antics().does(Bit::Microphone));
    // Eine ausgeschaltete Gruppe vergisst, was einzeln fehlte.
    e.command(&json!({ "cmd": "antic", "key": "keys", "on": false }));
    e.command(&json!({ "cmd": "antic", "key": "keys", "on": true }));
    assert!(e.st.settings.antics().does(Bit::Loud));
    assert_eq!(e.st.settings.mascot_own, None, "wieder ein Charakter");
}

/// Streicheln, Gruß und Bleiben hängen an ihrem Schalter, nicht an der Laune.
#[test]
fn petting_and_staying_follow_their_switches() {
    let sb = Sandbox::new("antics-rest");
    let mut e = sb.engine();
    let greet = |e: &mut Engine, lingers: bool| {
        e.command(&json!({ "cmd": "mood", "mood": "Quiet" }));
        e.command(&json!({ "cmd": "antic", "key": "lingers", "on": lingers }));
        e.st.visits.clear();
        let now = clock::mono();
        e.st.mascot = Some(notchi_core::mascot::Mascot::new(now, 1, 1000.0));
        e.input_activity();
        e.rest(now + 30.0);
        e.st.visits.showing().map(|v| v.moment)
    };
    assert_eq!(greet(&mut e, false), None);
    assert_eq!(greet(&mut e, true), Some(notchi_core::visit::Moment::Curious));
    assert!(e.st.mascot.is_none());
    e.st.visits.clear();
    e.st.visits.offer(notchi_core::visit::Moment::Sip, notchi_core::settings::MascotMood::Normal, true, clock::mono());
    assert!(!e.pettable());
    e.command(&json!({ "cmd": "antic", "key": "petted", "on": true }));
    e.st.visits.offer(notchi_core::visit::Moment::Sip, notchi_core::settings::MascotMood::Normal, true, clock::mono());
    assert!(e.pettable());
}

/// Bleibt die Figur nach dem Gruß, sieht sie zum Zeiger, auch neben der Notch.
#[test]
fn the_staying_mascot_watches_the_pointer() {
    let sb = Sandbox::new("watches");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "antic", "key": "lingers", "on": true }));
    e.st.visits.clear();
    let now = clock::mono();
    e.st.mascot = Some(notchi_core::mascot::Mascot::new(now, 1, 1000.0));
    e.input_activity();
    e.rest(now + 30.0);
    let from = clock::mono();
    let look = |e: &mut Engine, x: f32, y: f32| {
        e.pointer_check(Point::new(x, y));
        e.frame(from, 0.0, 0.0);
        e.st.visits.look
    };
    assert_eq!(look(&mut e, -5000.0, 15.0), (-1.0, 0.0));
    let mid = e.surface_w / 2.0;
    assert_eq!(look(&mut e, mid + 80.0, 75.0), (0.5, 0.5));
}

/// Der Fortschritt eines eigenen Werkzeugs: auf der Karte, als Strich, in der
/// Schlussmeldung; ein verspäteter Schritt macht es nicht wieder beschäftigt.
#[test]
fn a_tools_progress_shows_and_a_late_step_does_not_bring_it_back() {
    let sb = Sandbox::new("progress");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "add_custom", "name": "Backup" }));
    let id = e.st.settings.custom_helpers[0].id.clone();
    e.command(&json!({ "cmd": "set", "settings": { "agents": { "done_after_s": 0 } } }));
    let step = |e: &mut Engine, event: &str, progress: Option<&str>, detail: Option<&str>, at: u64| {
        let s = notchi_core::agent::Signal::from_event(&id, event, None, "/x/demo").unwrap().with_progress(progress, detail);
        e.on_agent(&notchi_core::agent::Signal { at, ..s }, &Default::default());
    };
    step(&mut e, "working", Some("40"), Some("Copying"), 100_000);
    assert_eq!(e.all_cards()[0].progress, Some(40));
    let brief = |e: &Engine| super::seats::brief(&e.all_cards()[0]);
    assert_eq!(brief(&e), "Copying", "seine Worte statt \"Arbeitet\"");
    let mut asking = e.all_cards().remove(0);
    asking.act = Some(Act::Wait);
    assert_eq!(super::seats::brief(&asking), super::seats::doing(&asking), "eine Frage geht vor");
    let drawn = |e: &mut Engine| {
        let from = clock::mono();
        e.frame(from, 0.0, 0.0);
        e.frame(from + 0.5, 0.0, 0.0);
        e.st.work_lines.step(&[], from + 0.6, false).0.len()
    };
    assert_eq!(drawn(&mut e), 1, "die Linie unter der Figur");
    step(&mut e, "done", None, Some("812 photos"), 101_000);
    assert!(matches!(&e.peek, Some(PeekKind::Agent(n)) if n.detail == "812 photos"));
    step(&mut e, "working", Some("99"), None, 100_990);
    let card = &e.all_cards()[0];
    assert_eq!((card.act, card.done, card.progress), (None, true, None));
    assert_eq!(super::seats::brief(card), super::seats::doing(card), "fertig: die Worte sind verbraucht, wie in der Vorlage");
}

/// Jeder eigene Text der Brücke hat auch Spanisch, Niederländisch,
/// Französisch und Chinesisch, und kein Eintrag bleibt ungenutzt.
#[test]
fn every_own_text_has_all_six_languages() {
    let engine = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("src/engine");
    let mut used = std::collections::BTreeSet::new();
    for file in std::fs::read_dir(engine).unwrap().flatten().map(|f| f.path()) {
        if file.extension().is_none_or(|e| e != "rs") || file.ends_with("tests.rs") {
            continue;
        }
        let text = std::fs::read_to_string(file).unwrap();
        for call in text.split("own(\"").skip(1) {
            let (_, rest) = call.split_once("\", \"").unwrap();
            used.insert(rest.split_once('"').unwrap().0.to_string());
        }
    }
    let table: std::collections::BTreeSet<String> = super::draw::OWN.iter().map(|(en, _)| en.to_string()).collect();
    assert_eq!(table, used);
    for (en, row) in super::draw::OWN {
        assert!(row.iter().all(|w| !w.trim().is_empty()), "{en}");
    }
}

#[test]
fn several_players_show_one_and_the_click_goes_on() {
    let sb = Sandbox::new("players");
    let mut e = sb.engine();
    let one = |pid: i64, app: &str, title: &str, playing: bool| {
        json!({ "pid": pid, "session": { "app_id": app, "app_name": app.to_uppercase(), "title": title, "artist": "Band",
            "duration": 200.0, "position": 10.0, "playing": playing } })
    };
    let players = |e: &mut Engine, elected: i64, list: Vec<Value>| e.command(&json!({ "cmd": "players", "elected": elected, "players": list }));
    let shown = |e: &Engine| e.st.media.as_ref().unwrap().title.clone();
    let media = |e: &mut Engine, cmd| {
        requests(e);
        e.st.cmd(crate::commands::Command::Media(cmd));
        run(e, 100.0, 0.1);
        requests(e)
    };
    use crate::commands::MediaCmd::{NextPlayer, PlayPause};

    players(&mut e, 2, vec![one(1, "a", "One", true), one(2, "b", "Two", true)]);
    open_on(&mut e, "music");
    assert_eq!(shown(&e), "Two", "beim Start entscheidet das System");
    assert_eq!(e.st.players.next(), Some(("a", "A")));

    // Der echte Knopf der Musikseite.
    requests(&mut e);
    run(&mut e, 101.0, 1.0);
    press_on(&mut e, 102.5, "music.player", false);
    let out = requests(&mut e);
    assert_eq!(shown(&e), "One");
    assert!(out.iter().any(|r| r["do"] == "media_art" && r["pid"] == 1), "{out:?}");
    assert!(!out.iter().any(|r| r["do"] == "media"), "der Klick ist kein Befehl an einen Player");
    let out = media(&mut e, PlayPause);
    assert!(out.iter().any(|r| r["do"] == "media" && r["pid"] == 1), "{out:?}");

    // Die Wahl hält, auch wenn der Gewählte pausiert und das System ihn verliert.
    players(&mut e, 2, vec![one(1, "a", "One", false), one(2, "b", "Two", true)]);
    assert_eq!(shown(&e), "One");
    // Ein neuer Player startet: jetzt gilt er.
    players(&mut e, 3, vec![one(1, "a", "One", false), one(2, "b", "Two", true), one(3, "c", "Three", true)]);
    assert_eq!(shown(&e), "Three");
    media(&mut e, NextPlayer);
    assert_eq!(shown(&e), "One", "reihum nach Eintreffen");

    // Nur noch einer: kein Knopf, Befehle ohne Ziel, wie bisher.
    players(&mut e, 2, vec![one(2, "b", "Two", true)]);
    assert_eq!(e.st.players, Default::default());
    let out = media(&mut e, PlayPause);
    assert!(out.iter().any(|r| r["do"] == "media" && r.get("pid").is_none()), "{out:?}");
}

#[test]
fn a_hidden_notch_draws_nothing_and_comes_out_at_the_top_edge() {
    let sb = Sandbox::new("closed-hidden");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "minimal": true, "closed_hidden": true, "mascot": false } }));
    let f = run(&mut e, 101.0, 2.0);
    assert_eq!((f.body_h, f.fps), (0.0, 0.0), "nichts zu sehen, keine Bilder");
    let mid = f.w / 2.0;
    e.pointer_move(Some(Point::new(mid, 12.0)));
    assert!(!e.hovering, "tiefer als der Rand holt sie nicht");
    e.pointer_move(Some(Point::new(mid + 60.0, 1.0)));
    assert!(e.hovering);
    let f = run(&mut e, 103.0, 1.5);
    assert!(e.expanded && f.body_h > 100.0, "{}", f.body_h);
    e.pointer_move(None);
    let f = run(&mut e, 104.5, 3.0);
    assert_eq!((f.body_h, f.fps), (0.0, 0.0));

    // Eine Meldung zeigt sich, danach ist sie wieder weg.
    e.command(&json!({ "cmd": "locked", "on": false }));
    e.st.settings.minimal = false;
    assert!(run(&mut e, 108.0, 2.0).body_h >= 30.0, "ohne Minimal wieder da");
}

#[test]
fn a_hidden_notch_beside_a_real_one_is_reached_by_pointing_at_it() {
    let sb = Sandbox::new("closed-hidden-cutout");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "cutout", "w": 185, "h": 32 }));
    e.command(&json!({ "cmd": "set", "settings": { "minimal": true, "closed_hidden": true, "mascot": false } }));
    let f = run(&mut e, 101.0, 2.0);
    assert_eq!(f.body_h, 0.0);
    assert!(f.body_w >= 185.0);
    e.pointer_move(Some(Point::new(f.w / 2.0, 20.0)));
    assert!(e.hovering);
}

fn follow_requests(e: &mut Engine) -> Vec<Value> {
    serde_json::from_str::<Vec<Value>>(&e.take_requests())
        .unwrap()
        .into_iter()
        .filter(|r| r["do"].as_str().is_some_and(|d| d.starts_with("follow")))
        .collect()
}

/// Zwei nachgestellte Bildschirme: links und höher der zweite.
const MAIN: [i32; 4] = [0, 0, 1920, 1080];
const LEFT: [i32; 4] = [-2560, -360, 0, 1080];

#[test]
fn the_notch_leaves_at_the_top_and_comes_in_on_the_other_screen() {
    let sb = Sandbox::new("follow");
    let mut e = sb.engine();
    run(&mut e, 101.0, 2.0);
    follow_requests(&mut e);
    e.command(&json!({ "cmd": "follow_see", "on": LEFT, "here": MAIN }));
    assert_eq!(follow_requests(&mut e), [json!({ "do": "follow_wait", "s": 0.4 })]);
    clock::set(104.0, 0.0);
    e.command(&json!({ "cmd": "follow_step" }));
    let full = e.resting_geom().h;
    assert!(full >= 30.0);
    let (mut t, mut moved) = (104.0, Vec::new());
    while moved.is_empty() && t < 107.0 {
        e.frame(t, 0.0, 0.0);
        moved = follow_requests(&mut e);
        t += 1.0 / 60.0;
    }
    assert_eq!(moved, [json!({ "do": "follow_move", "screen": LEFT })]);
    assert_eq!(e.island.current().h, 0.0, "beim Umzug ist nichts zu sehen");
    e.command(&json!({ "cmd": "follow_moved" }));
    let f = e.frame(t, 0.0, 0.0);
    assert!(f.body_h < full && f.fps > 0.0, "sie kommt erst herein");
    let f = run(&mut e, t, 2.0);
    assert_eq!((f.body_h, f.fps), (full, 0.0));
}

#[test]
fn a_busy_notch_follows_afterwards_and_never_under_a_full_screen() {
    let sb = Sandbox::new("follow-busy");
    let mut e = sb.engine();
    run(&mut e, 101.0, 2.0);
    e.expand();
    run(&mut e, 103.0, 2.0);
    follow_requests(&mut e);
    e.command(&json!({ "cmd": "follow_see", "on": LEFT, "here": MAIN }));
    clock::set(106.0, 0.0);
    e.command(&json!({ "cmd": "follow_step" }));
    assert!(!e.gliding(), "geöffnet bleibt sie");
    e.collapse();
    let mut seen = Vec::new();
    for i in 0..180 {
        e.frame(106.0 + f64::from(i) / 60.0, 0.0, 0.0);
        seen.extend(follow_requests(&mut e).into_iter().filter(|r| r["do"] == "follow_step"));
    }
    assert_eq!(seen.len(), 1, "einmal, sobald sie frei ist: {seen:?}");
    e.command(&json!({ "cmd": "follow_step", "held": true }));
    assert_eq!(follow_requests(&mut e)[0]["do"], "follow_wait", "Maustaste gedrückt: später");
    clock::set(120.0, 0.0);
    e.command(&json!({ "cmd": "follow_step", "covered": true }));
    assert!(!e.gliding() && follow_requests(&mut e).is_empty());
}

/// Ein Foto, wie die App es meldet: Kopie im Cache, die Datei bleibt, wo sie ist.
fn photo(sb: &Sandbox, e: &mut Engine, name: &str, hash: u64) -> (PathBuf, PathBuf) {
    let dir = sb.dir.join("cache/clips");
    std::fs::create_dir_all(&dir).unwrap();
    std::fs::write(dir.join(name), b"x").unwrap();
    let original = sb.dir.join(format!("Bildschirmfoto {name}"));
    std::fs::write(&original, b"x").unwrap();
    e.command(&json!({ "cmd": "snip", "name": name, "w": 40, "h": 20, "hash": hash, "path": original }));
    (original, dir.join(name))
}

fn snips_on(sb: &Sandbox) -> Engine {
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "clip_enabled", "on": true }));
    requests(&mut e);
    e
}

#[test]
fn a_screenshot_is_photographed_and_its_buttons_work() {
    let sb = Sandbox::new("photo");
    let mut e = snips_on(&sb);
    let (original, copy) = photo(&sb, &mut e, "a.png", 1);
    assert_eq!(e.peek, Some(PeekKind::Snip));
    assert_eq!(e.st.clips.images.len(), 1);
    assert_eq!(e.st.snip.saved, crate::snip_peek::Kept::Done, "es ist schon eine Datei");
    assert!(requests(&mut e).iter().any(|r| r["do"] == "thumbs"));
    let id = e.st.snip.clip.unwrap();

    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Read));
    e.run_commands();
    let asked = requests(&mut e);
    let ocr = asked.iter().find(|r| r["do"] == "ocr").expect("Auftrag");
    assert_eq!(ocr["path"], copy.to_string_lossy().as_ref());
    e.command(&json!({ "cmd": "text_read", "id": id, "lines": ["Hallo"] }));
    assert_eq!(e.st.snip.read, Some(crate::image_text::Reading::Done));
    assert!(requests(&mut e).iter().any(|r| r["do"] == "copy_text" && r["text"] == "Hallo"));

    // Entretanto selbst kopiert: das Gelesene überschreibt nichts und ist kein Fehler.
    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Read));
    e.run_commands();
    requests(&mut e);
    e.command(&json!({ "cmd": "text_read", "id": id, "lines": ["Hallo"], "copied": true }));
    assert_eq!(e.st.snip.read, None);
    assert!(requests(&mut e).is_empty());

    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Shelve));
    e.run_commands();
    assert_eq!(e.st.snip.shelved, crate::snip_peek::Kept::Done);
    assert_eq!(e.st.store.shelf.items[0].path, original.to_string_lossy());

    requests(&mut e);
    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Edit));
    e.run_commands();
    let asked = requests(&mut e);
    let open = asked.iter().find(|r| r["do"] == "open").expect("Auftrag");
    assert_eq!(open["path"], original.to_string_lossy().as_ref());
    assert!(e.peek.is_none() && original.exists());
}

#[test]
fn a_screenshot_that_was_moved_away_is_not_shelved() {
    let sb = Sandbox::new("photo-gone");
    let mut e = snips_on(&sb);
    let (original, _) = photo(&sb, &mut e, "a.png", 1);
    std::fs::remove_file(original).unwrap();
    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Shelve));
    e.run_commands();
    assert_eq!(e.st.snip.shelved, crate::snip_peek::Kept::Failed);
}

#[test]
fn the_photo_follows_its_switches_and_leaves_no_copy_behind() {
    let sb = Sandbox::new("photo-off");
    for off in [json!({ "snip_notice": false })] {
        let mut e = snips_on(&sb);
        e.command(&json!({ "cmd": "set", "settings": { "snip_notice": true, "clip_images": true, "pages": { "clipboard": true } } }));
        e.command(&json!({ "cmd": "set", "settings": off }));
        let (original, copy) = photo(&sb, &mut e, "a.png", 1);
        assert!(e.peek.is_none() && !copy.exists() && original.exists(), "{off}");
    }
}

#[test]
fn the_photo_does_not_need_reading_what_you_copy() {
    let sb = Sandbox::new("photo-unwatched");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "snip_notice": true, "clip_images": true, "pages": { "clipboard": true } } }));
    requests(&mut e);
    let (original, copy) = photo(&sb, &mut e, "a.png", 1);
    assert_eq!(e.peek, Some(PeekKind::Snip));
    assert_eq!(e.st.clips.images.len(), 1);
    assert!(copy.exists() && original.exists());
    let id = e.st.snip.clip.unwrap();
    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Read));
    e.run_commands();
    e.command(&json!({ "cmd": "text_read", "id": id, "lines": ["Hallo"] }));
    assert!(requests(&mut e).iter().any(|r| r["do"] == "copy_text" && r["text"] == "Hallo"));
    // Aufgeräumt wird wie sonst.
    e.command(&json!({ "cmd": "set", "settings": { "keep_clipboard": false } }));
    e.clean_clips();
    assert!(!copy.exists() && original.exists());
}

#[test]
fn the_photo_names_the_folder_it_really_lies_in() {
    let sb = Sandbox::new("photo-folder");
    let mut e = snips_on(&sb);
    let (original, copy) = photo(&sb, &mut e, "a.png", 1);
    e.st.snip.at -= 10.0;
    e.command(&json!({ "cmd": "snip", "name": "a.png", "w": 40, "h": 20, "hash": 1, "path": original, "folder": "Schreibtisch" }));
    e.put_image("thumb", &copy.to_string_lossy(), 4, 4, vec![255; 64]);
    run(&mut e, 100.0, 4.0);
    let shown = texts(&e);
    assert!(shown.contains("Schreibtisch") && !shown.contains("Capturas"), "{shown}");
    // Wie im Original steht an der abgelegten Datei die Größe.
    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Shelve));
    e.run_commands();
    run(&mut e, 104.0, 0.2);
    let shown = texts(&e);
    assert!(shown.contains("40 × 20") && !shown.contains("Schreibtisch"), "{shown}");
}

#[test]
fn editing_a_photo_that_is_gone_never_opens_the_copy() {
    let sb = Sandbox::new("photo-edit-gone");
    let mut e = snips_on(&sb);
    let (original, copy) = photo(&sb, &mut e, "a.png", 1);
    std::fs::remove_file(original).unwrap();
    requests(&mut e);
    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Edit));
    e.run_commands();
    assert!(!requests(&mut e).iter().any(|r| r["do"] == "open"));
    assert_eq!(e.peek, Some(PeekKind::Snip), "die Meldung sagt es");
    e.put_image("thumb", &copy.to_string_lossy(), 4, 4, vec![255; 64]);
    run(&mut e, 100.0, 4.0);
    assert!(texts(&e).contains("El archivo ya no está"), "{}", texts(&e));
}

#[test]
fn an_open_notch_takes_the_photo_quietly_and_a_click_leads_to_the_pictures() {
    let sb = Sandbox::new("photo-click");
    let mut e = snips_on(&sb);
    photo(&sb, &mut e, "a.png", 1);
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0);
    click(&mut e, at);
    assert!(e.expanded && e.st.page == PageKind::Clipboard && e.st.ui.clipboard.images);
    photo(&sb, &mut e, "b.png", 2);
    assert!(e.peek.is_none());
    assert_eq!(e.st.clips.images.len(), 2);
}

#[test]
fn the_buttons_of_the_photo_answer_a_click() {
    let sb = Sandbox::new("photo-buttons");
    let mut e = snips_on(&sb);
    let (_, copy) = photo(&sb, &mut e, "a.png", 1);
    // Ohne Vorschaubild zielt die Figur noch, und es gibt keine Knöpfe.
    e.put_image("thumb", &copy.to_string_lossy(), 4, 4, vec![255; 64]);
    run(&mut e, 100.0, 4.0);
    requests(&mut e);
    // Von rechts: Ablage, Sichern, Bearbeiten, Text kopieren.
    let at = |e: &Engine, i: u8| notchi_core::geom::Point::new(e.surface_w / 2.0 + 171.0 - 27.0 - 32.0 * f32::from(i), 30.0);
    let p = at(&e, 3);
    click(&mut e, p);
    run(&mut e, 104.0, 0.1);
    assert!(requests(&mut e).iter().any(|r| r["do"] == "ocr"));
}

#[test]
fn after_coming_in_on_the_other_screen_the_notch_looks_again() {
    let sb = Sandbox::new("follow-arrived");
    let mut e = sb.engine();
    run(&mut e, 101.0, 2.0);
    follow_requests(&mut e);
    e.command(&json!({ "cmd": "follow_moved" }));
    let after = follow_requests(&mut e);
    assert!(after.iter().any(|r| r["do"] == "follow_look"), "{after:?}");
}

#[test]
fn a_minimal_notch_beside_a_real_one_shows_a_visitor_and_nothing_else() {
    let sb = Sandbox::new("minimal-visit");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "cutout", "w": 185, "h": 32 }));
    e.command(&json!({ "cmd": "set", "settings": { "minimal": true, "closed_hidden": true, "mascot": true } }));
    e.command(&json!({ "cmd": "power", "percent": 8, "has_battery": true, "ac_online": false }));
    run(&mut e, 101.0, 2.0);
    e.command(&json!({ "cmd": "in_use", "camera": false, "mic": true, "first": false }));
    hook(&mut e, "a", r#""hook_event_name":"UserPromptSubmit","prompt":"hallo""#);
    let f = run(&mut e, 103.0, 1.5);
    assert_eq!(e.mode(), Mode::Rest, "eine Figur zu Besuch");
    let edge = f.w / 2.0 + 185.0 / 2.0;
    let right: Vec<_> = e.canvas[0].cmds.iter().filter(|c| c.a[0] > edge).map(|c| (c.op, c.a)).collect();
    assert!(right.is_empty(), "rechts der Aussparung: {right:?}");
}

#[test]
fn notices_stay_as_long_as_chosen_and_presets_fill_the_timer() {
    use notchi_core::panels::NoteTime;
    let sb = Sandbox::new("note-time");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "note_time": "Longer" } }));
    assert_eq!(e.st.settings.note_time, NoteTime::Longer);
    let download = |e: &mut Engine| {
        let now = clock::mono();
        e.show_peek(PeekKind::Download { name: "a.zip".into(), more: 0, kept: false }, false);
        e.peek_until - now
    };
    let longer = download(&mut e);
    e.command(&json!({ "cmd": "set", "settings": { "note_time": "Brief" } }));
    let brief = download(&mut e);
    assert!((longer - brief - 9.5).abs() < 0.2, "{longer} {brief}");

    e.command(&json!({ "cmd": "pomodoro_preset", "index": 1 }));
    assert_eq!((e.st.settings.pomodoro.focus_min, e.st.settings.pomodoro.long_every), (50, 0));
    assert_eq!(state(&mut e)["pomodoro_preset"], 1);
    e.command(&json!({ "cmd": "pomodoro_preset", "index": 9 }));
    assert_eq!(e.st.settings.pomodoro.focus_min, 50);
}

#[test]
fn reduce_motion_survives_closing_and_tunes_play_in_the_chosen_sound() {
    let sb = Sandbox::new("calm");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "calm", "on": true }));
    e.command(&json!({ "cmd": "open" }));
    e.command(&json!({ "cmd": "close" }));
    assert!(e.input.calm);
    e.command(&json!({ "cmd": "calm", "on": false }));
    assert!(!e.input.calm);
    e.command(&json!({ "cmd": "tune", "index": 2 }));
    let dir = e.data_dir.join("sounds");
    assert!(std::fs::read_dir(dir).is_ok_and(|mut d| d.next().is_some()));
}

#[test]
fn a_photo_in_the_history_keeps_the_offer_to_read_what_you_copy() {
    let sb = Sandbox::new("photo-offer");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "snip_notice": true, "clip_images": true, "pages": { "clipboard": true } } }));
    photo(&sb, &mut e, "a.png", 1);
    open_on(&mut e, "clipboard");
    let shown = texts(&e);
    assert!(shown.contains("Activar") || shown.contains("Turn on") || shown.contains("Einschalten"), "{shown}");
}

#[test]
fn saving_a_photo_that_is_gone_writes_the_kept_copy_back() {
    let sb = Sandbox::new("photo-save-gone");
    let mut e = snips_on(&sb);
    let (original, copy) = photo(&sb, &mut e, "a.png", 1);
    std::fs::remove_file(&original).unwrap();
    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Edit));
    e.run_commands();
    assert_eq!(e.st.snip.saved, crate::snip_peek::Kept::Failed);
    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Save));
    e.run_commands();
    assert_eq!(e.st.snip.saved, crate::snip_peek::Kept::Done);
    assert_eq!(std::fs::read(&original).unwrap(), std::fs::read(copy).unwrap());
    assert!(!e.snip_labels().iter().any(|(_, t)| t.contains("ya no está") || t.contains("gone") || t.contains("nicht mehr da")));
}

/// Kopf einer PNG-Datei mit diesen Maßen.
fn png_head(w: u32, h: u32) -> Vec<u8> {
    let mut out = b"\x89PNG\r\n\x1a\n\0\0\0\x0dIHDR".to_vec();
    out.extend(w.to_be_bytes());
    out.extend(h.to_be_bytes());
    out
}

#[test]
fn a_scaled_down_copy_written_back_says_so() {
    let sb = Sandbox::new("photo-small");
    let mut e = snips_on(&sb);
    let (original, copy) = photo(&sb, &mut e, "a.png", 1);
    std::fs::write(&copy, png_head(20, 10)).unwrap();
    std::fs::remove_file(&original).unwrap();
    for cmd in [crate::commands::SnipCmd::Edit, crate::commands::SnipCmd::Save] {
        e.st.cmds.push(crate::commands::Command::Snip(cmd));
        e.run_commands();
    }
    let said: Vec<String> = e.snip_labels().into_iter().map(|(_, t)| t).collect();
    let small = |t: &String| ["Verkleinert", "Scaled down", "Reducida"].contains(&t.as_str());
    assert!(said.iter().any(small), "{said:?}");
    assert!(said.iter().any(|t| t == "20 × 10"), "{said:?}");
    // Auch abgelegt steht dort, was die Datei wirklich hat.
    e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Shelve));
    e.run_commands();
    let said: Vec<String> = e.snip_labels().into_iter().map(|(_, t)| t).collect();
    assert!(said.iter().any(small) && said.iter().any(|t| t == "20 × 10") && !said.iter().any(|t| t == "40 × 20"), "{said:?}");
}

#[test]
fn a_write_back_that_breaks_off_leaves_nothing_behind() {
    struct Full(bool);
    impl std::io::Read for Full {
        fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
            if std::mem::replace(&mut self.0, true) {
                return Err(std::io::Error::other("Platte voll"));
            }
            buf[0] = 1;
            Ok(1)
        }
    }
    let sb = Sandbox::new("photo-full");
    let dir = sb.dir.join("shots");
    std::fs::create_dir_all(&dir).unwrap();
    let to = dir.join("a.png");
    assert!(super::snip::write_back(&mut Full(false), &to).is_err());
    assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 0, "keine halbe Datei");
    super::snip::write_back(&mut &b"ganz"[..], &to).unwrap();
    assert_eq!(std::fs::read(&to).unwrap(), b"ganz");
    // Vorhandenes bleibt, wie es ist.
    assert!(super::snip::write_back(&mut &b"neu"[..], &to).is_err());
    assert_eq!(std::fs::read(&to).unwrap(), b"ganz");
    assert_eq!(std::fs::read_dir(&dir).unwrap().count(), 1);
}

#[test]
fn deleting_the_last_picture_brings_the_offer_back_on_the_pictures_tab() {
    let sb = Sandbox::new("photo-last");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "clip_images": true, "pages": { "clipboard": true } } }));
    e.st.ui.clipboard.images = true;
    open_on(&mut e, "clipboard");
    let shown = texts(&e);
    assert!(shown.contains("Activar") || shown.contains("Turn on") || shown.contains("Einschalten"), "{shown}");
}

#[test]
fn a_move_break_and_the_login_question_come_back_after_the_notch_was_opened() {
    for kind in [PeekKind::Move, PeekKind::AskAutostart] {
        let sb = Sandbox::new("waiting-peek");
        let mut e = sb.engine();
        e.st.settings.moves.on = true;
        e.show_peek(kind.clone(), false);
        requests(&mut e);
        e.command(&json!({ "cmd": "open", "on": true }));
        assert!(e.expanded && e.peek.is_none());
        e.command(&json!({ "cmd": "open", "on": false }));
        assert_eq!(e.peek, Some(kind));
        assert_eq!(sounds(&mut e), 0);
        // Weggeklickt ist sie beantwortet.
        e.command(&json!({ "cmd": "dismiss" }));
        e.command(&json!({ "cmd": "open", "on": true }));
        e.command(&json!({ "cmd": "open", "on": false }));
        assert!(e.peek.is_none());
    }
}

/// Der lose Timer endet, während eine Aufgabe gemeldet steht.
fn timer_behind_a_task(e: &mut Engine) -> u64 {
    e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "open_on_end": true, "auto_breaks": false } } }));
    clock::set(100.0, 1_800_000_000.0);
    e.st.clocks.timer.set_minutes(1);
    e.st.clocks.timer.toggle(clock::wall());
    let id = due_task(e);
    clock::set(159.0, 1_800_000_059.0);
    e.check_tasks();
    assert_eq!(e.frame(161.0, 1_800_000_061.0, 0.0).open, 0);
    assert!(task_shown(e, id) && e.st.clocks.timer.rang());
    id
}

#[test]
fn what_waits_behind_a_reminder_stays_shut_under_do_not_disturb() {
    let sb = Sandbox::new("later-dnd");
    let mut e = sb.engine();
    let id = timer_behind_a_task(&mut e);
    dnd_by_settings(&mut e, true);
    assert_eq!(e.frame(175.0, 1_800_000_075.0, 0.0).open, 0);
    dnd_by_settings(&mut e, false);
    assert!(task_shown(&e, id), "erst die Erinnerung");
    assert_eq!(e.frame(176.0, 1_800_000_076.0, 0.0).open, 0);
    e.frame(200.0, 1_800_000_100.0, 0.0);
    assert_eq!(alarm(&e), Some(PeekKind::TimerOver));
}

#[test]
fn what_waits_behind_a_reminder_outlasts_full_screen() {
    let sb = Sandbox::new("later-full");
    let mut e = sb.engine();
    let id = timer_behind_a_task(&mut e);
    fullscreen(&mut e, true);
    assert_eq!(e.frame(175.0, 1_800_000_075.0, 0.0).open, 0);
    fullscreen(&mut e, false);
    assert!(task_shown(&e, id));
    assert_eq!(e.frame(176.0, 1_800_000_076.0, 0.0).open, 0);
    e.frame(200.0, 1_800_000_100.0, 0.0);
    assert_eq!(alarm(&e), Some(PeekKind::TimerOver));
}

#[test]
fn a_timer_restarted_behind_a_reminder_opens_nothing() {
    let sb = Sandbox::new("later-restart");
    let mut e = sb.engine();
    timer_behind_a_task(&mut e);
    e.st.clocks.timer.reset();
    e.frame(182.0, 1_800_000_082.0, 0.0);
    assert!(alarm(&e).is_none());
}

#[test]
fn a_pomodoro_restarted_behind_a_reminder_opens_nothing() {
    use crate::commands::{Command, PomodoroCmd};
    for (name, cmd) in [("reset", Some(PomodoroCmd::Reset)), ("restart", Some(PomodoroCmd::Toggle)), ("shortcut", None)] {
        let sb = Sandbox::new(&format!("later-pomo-{name}"));
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "auto_breaks": false, "open_on_end": true } } }));
        clock::set(100.0, 1_800_000_000.0);
        e.st.pomodoro.toggle(clock::wall());
        let id = due_task(&mut e);
        clock::set(159.0, 1_800_000_059.0);
        e.check_tasks();
        assert_eq!(e.frame(161.0, 1_800_000_061.0, 0.0).open, 0);
        assert!(task_shown(&e, id) && !e.st.pomodoro.is_running(), "{name}");
        match cmd {
            Some(c) => {
                e.st.cmds.push(Command::Pomodoro(c));
                e.run_commands();
            }
            None => e.toggle_chosen_clock(),
        }
        e.frame(185.0, 1_800_000_085.0, 0.0);
        assert!(alarm(&e).is_none(), "{name}");
        assert_eq!(e.frame(200.0, 1_800_000_100.0, 0.0).open, 0, "{name}");
    }
}

#[test]
fn a_second_photo_right_away_leaves_the_notice_its_copy() {
    let sb = Sandbox::new("photo-twice");
    for (off, later) in [(json!({ "clip_images": false }), false), (json!({ "pages": { "clipboard": false } }), false), (json!({ "clip_images": false }), true)] {
        let on = json!({ "snip_notice": true, "clip_images": true, "pages": { "clipboard": true } });
        let mut e = snips_on(&sb);
        e.command(&json!({ "cmd": "set", "settings": on }));
        e.command(&json!({ "cmd": "set", "settings": off }));
        let (_, first) = photo(&sb, &mut e, "a.png", 1);
        let id = e.st.snip.clip.unwrap();
        // Mit `later` wird der Verlauf dazwischen wieder eingeschaltet.
        if later {
            e.command(&json!({ "cmd": "set", "settings": on }));
        }
        requests(&mut e);
        let (_, second) = photo(&sb, &mut e, "b.png", 1);
        assert_eq!((e.peek.clone(), e.st.snip.clip), (Some(PeekKind::Snip), Some(id)), "{off}");
        assert!(first.exists() && e.st.clips.image(id).is_some(), "{off}");
        assert_eq!(second.exists(), later, "nur der Verlauf behält das zweite: {off}");
        assert_eq!(e.st.clips.images.iter().any(|c| c.name == "b.png"), later, "{off}");
        e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Read));
        e.run_commands();
        assert!(requests(&mut e).iter().any(|r| r["do"] == "ocr"), "{off}");
        e.command(&json!({ "cmd": "text_read", "id": id, "lines": ["Hallo"] }));
        e.end_peek();
        run(&mut e, 101.0, 0.2);
        assert!(!first.exists() && e.st.clips.image(id).is_none(), "{off}");
    }
}

#[test]
fn the_photo_needs_neither_the_clipboard_page_nor_its_pictures() {
    let sb = Sandbox::new("photo-alone");
    for off in [json!({ "clip_images": false }), json!({ "pages": { "clipboard": false } })] {
        let mut e = snips_on(&sb);
        e.command(&json!({ "cmd": "set", "settings": { "snip_notice": true, "clip_images": true, "pages": { "clipboard": true } } }));
        e.command(&json!({ "cmd": "set", "settings": off }));
        requests(&mut e);
        let (original, copy) = photo(&sb, &mut e, "a.png", 1);
        assert_eq!(e.peek, Some(PeekKind::Snip), "{off}");
        run(&mut e, 101.0, 0.2);
        assert!(copy.exists(), "für Vorschau und Text, solange die Meldung steht: {off}");
        let saved = std::fs::read_to_string(sb.dir.join("clipboard.json")).unwrap_or_default();
        assert!(!saved.contains("a.png"), "nicht im Verlauf: {off}");
        let id = e.st.snip.clip.unwrap();
        e.st.cmds.push(crate::commands::Command::Snip(crate::commands::SnipCmd::Read));
        e.run_commands();
        assert!(requests(&mut e).iter().any(|r| r["do"] == "ocr"));
        // Die Meldung geht: solange gelesen wird, bleibt die Kopie.
        e.end_peek();
        run(&mut e, 102.0, 0.2);
        assert!(copy.exists(), "{off}");
        e.command(&json!({ "cmd": "text_read", "id": id, "lines": ["Hallo"] }));
        assert!(requests(&mut e).iter().any(|r| r["do"] == "copy_text" && r["text"] == "Hallo"), "{off}");
        run(&mut e, 103.0, 0.2);
        assert!(!copy.exists() && original.exists() && e.st.clips.images.is_empty(), "{off}");
    }
}

/// Zwei Player auf der Musikseite, die Musik zeigt den zweiten.
fn two_players(e: &mut Engine, first: &str) {
    let one = |pid: i64, app: &str, name: &str, title: &str| {
        json!({ "pid": pid, "session": { "app_id": app, "app_name": name, "title": title, "artist": "Band",
            "duration": 200.0, "position": 10.0, "playing": true } })
    };
    e.command(&json!({ "cmd": "players", "elected": 2, "players": [one(1, "com.a", first, "One"), one(2, "com.b", "Music", "Two")] }));
    open_on(e, "music");
}

/// Der Tipp im Bild: die dunkle Fläche und der Text darauf.
fn tip_of(e: &Engine) -> Option<([f32; 8], [f32; 4], String)> {
    let cmds = &e.canvas[0].cmds;
    let i = cmds.iter().rposition(|c| c.op == crate::gfx::op::FILL_RRECT && (c.color[0] - 0.17).abs() < 0.001 && (c.color[2] - 0.18).abs() < 0.001)?;
    let t = cmds[i..].iter().find(|c| c.op == crate::gfx::op::TEXT)?;
    let text = String::from_utf8_lossy(&e.canvas[0].text[t.off as usize..(t.off + t.len) as usize]).into_owned();
    Some((cmds[i].a, t.color, text))
}

#[test]
fn every_tooltip_has_words_that_can_be_read_in_every_style() {
    use notchi_core::i18n::{set_lang, Lang};
    let sb = Sandbox::new("tips");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "devices": true, "clipboard": true, "shelf": true } } }));
    // Etwas für die Knöpfe an Ablage und Zwischenablage.
    let file = sb.dir.join("a.txt");
    std::fs::write(&file, "a").unwrap();
    e.command(&json!({ "cmd": "clip_enabled", "on": true }));
    e.command(&json!({ "cmd": "clip_text", "text": "Hallo" }));
    e.command(&json!({ "cmd": "drop", "paths": [file] }));
    let mut seen = 0;
    let mut bad = Vec::new();
    let mut read = std::collections::BTreeSet::new();
    let mut at = 200.0;
    for style in ["Classic", "Light", "Smoke", "Frost", "Liquid"] {
        e.command(&json!({ "cmd": "set", "settings": { "style": style } }));
        e.command(&json!({ "cmd": "appearance", "dark": false }));
        two_players(&mut e, "");
        for lang in Lang::ALL {
            for page in ["music", "shelf", "clipboard", "agents", "devices", "todo", "pomodoro", "water"] {
                let show = |e: &mut Engine, clock: &mut f64| {
                    *clock += 10.0;
                    e.pointer_move(None);
                    e.command(&json!({ "cmd": "open", "on": true }));
                    e.command(&json!({ "cmd": "page", "page": page }));
                    set_lang(lang);
                    run(e, *clock, 0.5)
                };
                show(&mut e, &mut at);
                // Auch, was erst unter dem Zeiger erscheint (Knöpfe einer Zeile).
                let mut spots: Vec<(Point, Option<Point>)> = e.hits.iter().map(|h| (h.rect.center(), None)).collect();
                let mut n = 0;
                while let Some(&(p, over)) = spots.get(n) {
                    n += 1;
                    show(&mut e, &mut at);
                    if let Some(row) = over {
                        e.pointer_move(Some(row));
                        run(&mut e, at + 0.6, 0.2);
                    }
                    e.pointer_move(Some(p));
                    let f = run(&mut e, at + 1.0, 0.8);
                    if over.is_none() {
                        for h in &e.hits {
                            let q = h.rect.center();
                            if spots.iter().all(|s| (s.0.x - q.x).abs() + (s.0.y - q.y).abs() > 1.0) {
                                spots.push((q, Some(p)));
                            }
                        }
                    }
                    if let Some((a, color, text)) = tip_of(&e) {
                        seen += 1;
                        let light = (color[0] + color[1] + color[2]) / 3.0 * color[3];
                        let inside = a[0] >= 0.0 && a[1] >= 0.0 && a[0] + a[2] <= f.w && a[1] + a[3] <= f.h;
                        if text.trim().is_empty() || text.ends_with(' ') || light < 0.6 || !inside {
                            bad.push(format!("{style} {lang:?} {page}: „{text}“ {color:?} {a:?} in {}×{}", f.w, f.h));
                        }
                        read.insert((style, page));
                    }
                }
            }
        }
    }
    set_lang(Lang::Es);
    // Der Knopf am Player und die der Zwischenablage, in jedem der fünf Stile.
    for page in ["music", "clipboard"] {
        assert_eq!(read.iter().filter(|r| r.1 == page).count(), 5, "{page}: {read:?}");
    }
    assert!(seen >= 50, "{seen}");
    bad.truncate(8);
    assert!(bad.is_empty(), "{bad:#?}");
}

/// Die zugeklappte Notch zeigt das Lied und behält es durch eine kurze Pause;
/// mit "immer, weniger bei Musik" machen bleibende Helfer ihm Platz.
#[test]
fn a_short_pause_keeps_the_song_in_the_closed_notch() {
    let sb = Sandbox::new("song-hold");
    let mut e = sb.engine();
    let play = |e: &mut Engine, playing: bool| {
        e.command(&json!({ "cmd": "media", "session": {
            "app_id": "a", "app_name": "A", "title": "Canción", "artist": "Artista",
            "duration": 200.0, "position": 10.0, "playing": playing } }));
    };
    run(&mut e, 10.0, 0.1);
    play(&mut e, true);
    run(&mut e, 10.1, 0.2);
    assert_eq!(crate::activities::closed_label(&e.st), "Canción");
    play(&mut e, false);
    run(&mut e, 10.3, 1.0);
    assert_eq!(crate::activities::closed_label(&e.st), "Canción");
    run(&mut e, 11.3, 3.0);
    assert_ne!(crate::activities::closed_label(&e.st), "Canción");
    assert_eq!(e.st.closed_play_until, 0.0);
}

/// Der Ersatzname eines Players ohne App-Namen folgt der Sprache.
#[test]
fn a_nameless_player_is_renamed_with_the_language() {
    let sb = Sandbox::new("player-language");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "language": "De", "language_chosen": true } }));
    let one = |pid: i64| json!({ "pid": pid, "session": { "app_id": "", "app_name": "", "title": "Canción", "playing": true } });
    e.command(&json!({ "cmd": "players", "elected": 1, "players": [one(1), one(2)] }));
    assert_eq!(e.st.players.names, ["anderem Player"; 2]);
    e.command(&json!({ "cmd": "set", "settings": { "language": "En", "language_chosen": true } }));
    assert_eq!(e.st.players.names, ["another player"; 2]);
}

/// Volle Bilderliste, der Verlauf geht zwischen zwei schnellen Fotos an und die
/// erste Meldung steht noch: deren Kopie und die alten Dateien bleiben.
#[test]
fn a_standing_photo_copy_survives_a_full_history() {
    for first_is_oldest in [false, true] {
        let sb = Sandbox::new(&format!("photo-full-{first_is_oldest}"));
        let dir = sb.dir.join("cache/clips");
        std::fs::create_dir_all(&dir).unwrap();
        let mut e = snips_on(&sb);
        e.command(&json!({ "cmd": "set", "settings": { "snip_notice": true, "clip_images": true, "pages": { "clipboard": true } } }));
        let copy_picture = |e: &mut Engine, i: u64| {
            std::fs::write(dir.join(format!("{i}.png")), b"x").unwrap();
            e.command(&json!({ "cmd": "clip_image", "name": format!("{i}.png"), "w": 4, "h": 4, "hash": 100 + i }));
        };
        for i in 0..30 {
            copy_picture(&mut e, i);
        }
        e.command(&json!({ "cmd": "set", "settings": { "clip_images": false } }));
        assert_eq!(e.st.clips.images.len(), 30);
        let (name, hash) = if first_is_oldest { ("0.png", 100) } else { ("a.png", 1) };
        photo(&sb, &mut e, name, hash);
        let temp = e.st.snip.clip.unwrap();
        e.command(&json!({ "cmd": "set", "settings": { "clip_images": true } }));
        photo(&sb, &mut e, "b.png", 2);
        assert_eq!((e.peek.clone(), e.st.snip.clip), (Some(PeekKind::Snip), Some(temp)));
        assert!(dir.join(name).exists(), "{first_is_oldest}");
        copy_picture(&mut e, 40);
        assert!(e.st.clips.image(temp).is_some() && dir.join(name).exists(), "{first_is_oldest}");
    }
}

/// Endet eine Phase hinter "Nicht stören" und wird sie dort neu gestartet, ist
/// ihr Ende gesehen: danach meldet sie sich nicht mehr. Unangefasst schon.
#[test]
fn a_pomodoro_restarted_behind_do_not_disturb_says_nothing_afterwards() {
    for restarted in [false, true] {
        let sb = Sandbox::new(&format!("pomodoro-dnd-{restarted}"));
        let mut e = sb.engine();
        let dnd = |e: &mut Engine, on: bool| e.command(&json!({ "cmd": "set", "settings": { "dnd": on } }));
        e.command(&json!({ "cmd": "set", "settings": { "pages": { "pomodoro": true }, "pomodoro": { "open_on_end": true, "auto_breaks": false } } }));
        dnd(&mut e, true);
        run(&mut e, 10.0, 0.1);
        e.st.pomodoro.toggle(crate::clock::wall() - 25.0 * 60.0 - 1.0);
        run(&mut e, 10.1, 0.5);
        assert!(!e.st.pomodoro.is_running() && !e.expanded);
        if restarted {
            e.st.cmds.push(crate::commands::Command::Pomodoro(crate::commands::PomodoroCmd::Toggle));
            e.run_commands();
        }
        dnd(&mut e, false);
        run(&mut e, 11.0, 0.5);
        assert_eq!(alarm(&e).is_some(), !restarted, "{restarted}");
    }
}

/// So hat 0.2.0 (Vorlage 0.11.0) seine Daten geschrieben: nichts davon geht
/// verloren, das Neue bekommt seine Vorgabe.
#[test]
fn settings_and_data_of_0_2_0_still_load() {
    let sb = Sandbox::new("from-0-2-0");
    std::fs::write(
        sb.dir.join("settings.json"),
        json!({
            "scale": 1.2, "clock_date": true, "equalizer": false, "video_thumb": false,
            "mascot": true, "mascot_mood": "Playful", "mascot_name": "Mia",
            "mascot_own": { "celebrates": true, "worries": false, "notices": true, "lingers": true,
                "petted": false, "music": true, "keys": true, "calls": false },
            "agents": { "show": "Always" },
            "pages": { "music": false, "pomodoro": true },
        })
        .to_string(),
    )
    .unwrap();
    std::fs::write(
        sb.dir.join("data.json"),
        json!({ "version": 1, "todo": { "tasks": [{ "id": 1, "title": "Milch" }] } }).to_string(),
    )
    .unwrap();
    let e = sb.engine();
    let s = &e.st.settings;
    assert_eq!((s.scale, s.clock_date, s.equalizer, s.video_thumb), (1.2, true, false, false));
    assert_eq!((s.mascot_name.as_str(), s.agents.show), ("Mia", notchi_core::settings::AgentShow::Always));
    assert_eq!((s.pages.music, s.pages.pomodoro), (false, true));
    assert_eq!((s.closed_cover, s.closed_music), (true, true));
    let a = s.antics();
    assert_eq!((a.celebrates, a.worries, a.petted, a.calls, a.music), (true, false, false, false, true));
    assert_eq!(e.st.store.todo.tasks[0].title, "Milch");
}

#[test]
fn an_app_icon_is_asked_at_its_pixels_and_loses_its_empty_edge() {
    let sb = Sandbox::new("app-icon");
    let mut e = sb.engine();
    assert!(e.st.app_icon(&notchi_core::shell_app::key("com.a"), 36).is_none());
    e.run_commands();
    let asked = requests(&mut e).into_iter().find(|r| r["do"] == "app_icon").expect("gefragt");
    assert_eq!((asked["app"].as_str(), asked["px"].as_u64()), (Some("com.a"), Some(36)));
    // 100 × 100, darin 80 × 80 deckend.
    let mut pixels = vec![0u8; 100 * 100 * 4];
    for y in 10..90 {
        for x in 10..90 {
            pixels[(y * 100 + x) * 4..][..4].copy_from_slice(&[10, 20, 30, 255]);
        }
    }
    e.put_image("app_icon@36", asked["key"].as_str().unwrap(), 100, 100, pixels);
    let icon = e.st.app_icon(&notchi_core::shell_app::key("com.a"), 36).expect("da");
    assert_eq!((icon.width, icon.height), (36, 36));
}

#[test]
fn letting_go_outside_after_holding_a_bar_does_not_leave_the_notch_open() {
    let sb = Sandbox::new("held-outside");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "media", "session": { "app_id": "a", "app_name": "A", "title": "T", "artist": "I",
        "duration": 200.0, "position": 10.0, "playing": true } }));
    let w = e.surface_w;
    e.pointer_move(Some(Point::new(w / 2.0, 10.0)));
    assert_eq!(run(&mut e, 100.0, 1.0).open, 1);
    let bar = e.hits.iter().find(|h| h.id == crate::ui::wid("music.bar")).expect("die Leiste").rect.center();
    e.pointer_down(bar);
    // Nach außen gezogen; AppKit meldet dabei das Verlassen und weiter das Ziehen.
    let away = Point::new(4.0, 300.0);
    e.pointer_move(Some(away));
    e.pointer_move(None);
    e.pointer_move(Some(away));
    assert_eq!(run(&mut e, 101.0, 3.0).open, 1, "gehalten bleibt sie offen");
    e.pointer_up(away);
    assert_eq!(run(&mut e, 104.0, 5.0).open, 0);
}

// ---- Wecker-Meldung ----

/// Ein Pomodoro oder Timer von einer Minute ist abgelaufen, der Wecker steht.
fn rung(name: &str, timer: bool, auto_breaks: bool) -> (Sandbox, Engine) {
    let sb = Sandbox::new(name);
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "pomodoro": true },
        "pomodoro": { "focus_min": 1, "sound": true, "open_on_end": true, "auto_breaks": auto_breaks } } }));
    clock::set(100.0, 1_800_000_000.0);
    if timer {
        e.st.clocks.timer.set_minutes(1);
        e.st.clocks.timer.toggle(clock::wall());
    } else {
        e.st.pomodoro.toggle(clock::wall());
    }
    e.frame(161.0, 1_800_000_061.0, 0.0);
    assert!(alarm(&e).is_some());
    run(&mut e, 162.0, 3.0);
    (sb, e)
}

#[test]
fn the_alarm_buttons_go_on_without_opening_the_notch() {
    use notchi_core::pomodoro::Phase;
    // Wartend: "Pause starten" startet sie.
    let (_sb, mut e) = rung("alarm-start", false, false);
    assert!(!e.st.pomodoro.is_running());
    press_on(&mut e, 166.0, "peek.phase", false);
    assert!(e.st.pomodoro.is_running() && e.st.pomodoro.phase.is_break());
    assert!(!e.expanded && alarm(&e).is_none());
    // Nur eine Sandbox zur Zeit.
    drop((e, _sb));
    // Läuft die Pause schon, überspringt derselbe Knopf sie.
    let (_sb, mut e) = rung("alarm-skip", false, true);
    assert!(e.st.pomodoro.is_running());
    press_on(&mut e, 166.0, "peek.phase", false);
    assert_eq!(e.st.pomodoro.phase, Phase::Focus);
    assert!(alarm(&e).is_none());
}

#[test]
fn the_timer_alarm_gives_one_more_minute_or_is_done() {
    let (_sb, mut e) = rung("alarm-more", true, false);
    press_on(&mut e, 166.0, "peek.timer_more", false);
    assert!(e.st.clocks.timer.is_running() && alarm(&e).is_none() && !e.expanded);
    // Nur eine Sandbox zur Zeit.
    drop((e, _sb));
    let (_sb, mut e) = rung("alarm-ok", true, false);
    press_on(&mut e, 166.0, "peek.timer_ok", false);
    assert!(!e.st.clocks.timer.is_running() && !e.st.clocks.timer.rang() && alarm(&e).is_none());
}

#[test]
fn a_click_on_the_alarm_opens_its_clock_and_counts_as_seen() {
    let (_sb, mut e) = rung("alarm-click", true, false);
    e.st.clocks.chosen = notchi_core::stopclock::Choice::Stopwatch;
    let p = Point::new(e.surface_w / 2.0 - 60.0, 30.0);
    e.pointer_move(Some(p));
    click(&mut e, p);
    assert!(e.expanded && e.st.page == PageKind::Pomodoro);
    assert_eq!(e.st.clocks.chosen, notchi_core::stopclock::Choice::Timer);
    e.command(&json!({ "cmd": "open", "on": false }));
    assert!(alarm(&e).is_none());
}

#[test]
fn the_shortcut_answers_the_alarm() {
    let (_sb, mut e) = rung("alarm-key", false, false);
    e.command(&json!({ "cmd": "action", "name": "timer" }));
    assert!(alarm(&e).is_none() && e.st.pomodoro.is_running());
}

#[test]
fn both_clocks_at_once_tell_only_the_timer() {
    let sb = Sandbox::new("alarm-both");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "sound": true, "open_on_end": true } } }));
    clock::set(100.0, 1_800_000_000.0);
    e.st.clocks.timer.set_minutes(1);
    e.st.clocks.timer.toggle(clock::wall());
    e.st.pomodoro.toggle(clock::wall());
    requests(&mut e);
    e.frame(161.0, 1_800_000_061.0, 0.0);
    assert_eq!(alarm(&e), Some(PeekKind::TimerOver));
    assert_eq!(sounds(&mut e), 1);
}

#[test]
fn the_other_clock_comes_after_without_a_second_sound() {
    let (_sb, mut e) = rung("alarm-two", false, false);
    e.st.clocks.timer.set_minutes(1);
    e.st.clocks.timer.toggle(1_800_000_004.0);
    requests(&mut e);
    e.frame(166.0, 1_800_000_065.0, 0.0);
    assert_eq!(alarm(&e), Some(PeekKind::TimerOver));
    assert_eq!(sounds(&mut e), 1);
    e.command(&json!({ "cmd": "wheel", "delta": 0.0, "down": false }));
    e.frame(187.0, 1_800_000_086.0, 0.0);
    assert_eq!(alarm(&e), Some(PeekKind::PhaseOver));
    assert_eq!(sounds(&mut e), 0);
}

#[test]
fn no_alarm_without_its_switch_only_the_sound() {
    let sb = Sandbox::new("alarm-off");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "sound": true, "open_on_end": false } } }));
    clock::set(100.0, 1_800_000_000.0);
    e.st.pomodoro.toggle(clock::wall());
    requests(&mut e);
    e.frame(161.0, 1_800_000_061.0, 0.0);
    assert!(e.peek.is_none() && !e.expanded);
    assert_eq!(sounds(&mut e), 1);
}

/// Notch offen, dann `news`, dann zu: was danach gemeldet wird.
fn after_busy(name: &str, wait: f64, news: impl FnOnce(&mut Engine)) -> (Sandbox, Engine) {
    let sb = Sandbox::new(name);
    let mut e = sb.engine();
    clock::set(100.0, 1_800_000_000.0);
    e.command(&json!({ "cmd": "set", "settings": { "shelf_downloads": true } }));
    run(&mut e, 100.0, 1.0);
    e.command(&json!({ "cmd": "open", "on": true }));
    run(&mut e, 101.0, 1.0);
    news(&mut e);
    assert!(!matches!(e.peek, Some(PeekKind::Network { .. } | PeekKind::Download { .. })));
    e.frame(102.0 + wait, 0.0, 0.0);
    e.command(&json!({ "cmd": "open", "on": false }));
    run(&mut e, 102.1 + wait, 1.0);
    (sb, e)
}

fn download(name: &str) -> PeekKind {
    PeekKind::Download { name: name.into(), more: 0, kept: true }
}

#[test]
fn network_news_waits_while_the_notch_is_busy() {
    use notchi_core::sysnews::NetNews;
    let (sb, e) = after_busy("late-net", 0.0, |e| e.net_news(Some(NetNews::Lost)));
    assert!(matches!(e.peek, Some(PeekKind::Network { online: false, .. })), "{:?}", e.peek);
    drop((e, sb));
    // Wieder da, bevor jemand den Ausfall sah: nichts zu melden.
    let (sb, e) = after_busy("late-net-back", 0.0, |e| {
        e.net_news(Some(NetNews::Lost));
        e.net_news(Some(NetNews::Back));
    });
    assert!(!matches!(e.peek, Some(PeekKind::Network { .. })), "{:?}", e.peek);
    drop((e, sb));
    let (_sb, e) = after_busy("late-net-old", 700.0, |e| e.net_news(Some(NetNews::Lost)));
    assert!(!matches!(e.peek, Some(PeekKind::Network { .. })), "nach zehn Minuten überholt: {:?}", e.peek);
}

#[test]
fn downloads_waiting_for_the_notch_become_one_notice() {
    let (sb, e) = after_busy("late-download", 0.0, |e| {
        e.command(&json!({ "cmd": "page", "page": "todo" }));
        run(e, 101.5, 0.2);
        e.tell_download(download("a.zip"));
        e.tell_download(download("b.zip"));
    });
    assert_eq!(e.peek, Some(PeekKind::Download { name: "b.zip".into(), more: 1, kept: true }));
    drop((e, sb));
    // Auf der Seite Ablage sieht man ihn schon.
    let (_sb, e) = after_busy("late-download-seen", 0.0, |e| {
        e.command(&json!({ "cmd": "page", "page": "shelf" }));
        e.tell_download(download("a.zip"));
    });
    assert!(!matches!(e.peek, Some(PeekKind::Download { .. })), "{:?}", e.peek);
}

#[test]
fn a_short_system_notice_is_only_as_wide_as_its_text() {
    for cutout in [0.0, 185.0] {
        let sb = Sandbox::new("peek-fit");
        let mut e = sb.engine();
        e.command(&json!({ "cmd": "cutout", "w": cutout, "h": if cutout > 0.0 { 32.0 } else { 0.0 } }));
        clock::set(100.0, 1_800_000_000.0);
        run(&mut e, 100.0, 1.0);
        e.show_peek(PeekKind::Updated, false);
        run(&mut e, 101.0, 2.0);
        let (kind, fit) = e.st.peek_fit.clone().expect("gemessen");
        assert!(kind == PeekKind::Updated && fit >= 150.0, "{fit}");
        let w = e.resting_geom().w;
        assert_eq!(w, fit.max(e.shut_w()).max(cutout as f32));
        assert!(w < crate::acting::PEEK_W || w == e.shut_w(), "{w}");
        // Was Programme und Helfer schreiben, bleibt gleich breit.
        e.show_peek(PeekKind::Water, false);
        run(&mut e, 103.0, 1.0);
        assert_eq!(e.resting_geom().w, crate::acting::peek_width(&PeekKind::Water, &e.st.settings).max(cutout as f32));
    }
}

#[test]
fn a_file_in_the_air_brings_the_notch_out_and_it_takes_the_drop() {
    let sb = Sandbox::new("carry");
    let file = sb.dir.join("a.txt");
    std::fs::write(&file, "x").unwrap();
    let path = file.to_string_lossy().into_owned();
    let mut e = sb.engine();
    // „Nicht stören“ hält das Ziehen nicht auf.
    e.command(&json!({ "cmd": "set", "settings": { "dnd": true } }));
    e.command(&json!({ "cmd": "carry", "on": true, "x": 0.0, "y": 300.0 }));
    assert!(e.st.carry && e.mode() == Mode::Carry);
    e.command(&json!({ "cmd": "carry", "on": false }));
    assert!(!e.st.carry && e.mode() == Mode::Closed);
    e.command(&json!({ "cmd": "carry", "on": true }));
    e.command(&json!({ "cmd": "drag_enter", "paths": [path] }));
    assert!(e.mode() == Mode::Carry, "der Platz bleibt, bis abgelegt ist");
    e.command(&json!({ "cmd": "drop", "paths": [path] }));
    assert!(!e.st.carry && e.mode() == Mode::Open(PageKind::Shelf));
    assert_eq!(e.st.store.shelf.items.len(), 1);
}

#[test]
fn nothing_comes_out_for_a_drag_when_switched_off_or_in_full_screen() {
    let sb = Sandbox::new("carry-off");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "shelf_hint": false } }));
    e.command(&json!({ "cmd": "carry", "on": true }));
    assert!(!e.st.carry);
    e.command(&json!({ "cmd": "set", "settings": { "shelf_hint": true } }));
    e.command(&json!({ "cmd": "fullscreen", "on": true }));
    e.command(&json!({ "cmd": "carry", "on": true }));
    assert!(!e.st.carry);
}

#[test]
fn the_shelf_glides_with_part_of_a_notch_other_pages_wait_for_a_whole_one() {
    let sb = Sandbox::new("fine-wheel");
    let mut e = sb.engine();
    let part = json!({ "cmd": "wheel", "delta": 0.0, "fine": -0.25, "down": false });
    e.command(&part);
    assert_eq!(e.input.wheel, 0.0);
    e.command(&json!({ "cmd": "drag_enter", "paths": ["/tmp/x"] }));
    assert!(e.mode() == Mode::Open(PageKind::Shelf));
    e.command(&part);
    assert_eq!(e.input.wheel, -0.25);
}

/// Erinnerung steht, der Pomodoro endet, dann kommt `news`: was nacheinander
/// zu sehen ist.
fn notices_after_reminder_and_alarm(name: &str, news: impl FnOnce(&mut Engine)) -> Vec<PeekKind> {
    let sb = Sandbox::new(name);
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "shelf_downloads": true, "pomodoro": { "focus_min": 1, "auto_breaks": false, "open_on_end": true } } }));
    clock::set(100.0, 1_800_000_000.0);
    e.st.pomodoro.toggle(clock::wall());
    due_task(&mut e);
    e.frame(150.0, 1_800_000_050.0, 0.0);
    e.check_tasks();
    e.frame(161.0, 1_800_000_061.0, 0.0);
    news(&mut e);
    let mut seen: Vec<PeekKind> = Vec::new();
    for i in 0..240 {
        let t = 161.0 + f64::from(i) * 0.5;
        e.frame(t, 1_799_999_900.0 + t, 0.0);
        if let Some(k) = e.peek.clone() {
            if seen.last() != Some(&k) {
                seen.push(k);
            }
        }
    }
    assert!(e.peek.is_none(), "{name}: {:?}", e.peek);
    seen
}

#[test]
fn what_waited_behind_a_reminder_comes_once_after_the_alarm() {
    use notchi_core::sysnews::NetNews;
    let seen = notices_after_reminder_and_alarm("queue-net", |e| e.net_news(Some(NetNews::Lost)));
    assert!(matches!(&seen[..], [PeekKind::Task(_), PeekKind::PhaseOver, PeekKind::Network { online: false, .. }]), "{seen:?}");
    let seen = notices_after_reminder_and_alarm("queue-download", |e| e.tell_download(download("a.zip")));
    assert!(matches!(&seen[..], [PeekKind::Task(_), PeekKind::PhaseOver, PeekKind::Download { .. }]), "{seen:?}");
    let seen = notices_after_reminder_and_alarm("queue-helper", |e| {
        hook(e, "a", r#""hook_event_name":"Notification","notification_type":"permission_prompt""#)
    });
    assert!(matches!(&seen[..], [PeekKind::Task(_), PeekKind::PhaseOver, PeekKind::Agent(_)]), "{seen:?}");
}

fn carry(e: &mut Engine, on: bool) {
    e.command(&json!({ "cmd": "carry", "on": on }));
}

#[test]
fn a_reminder_behind_the_drop_place_comes_back_after_the_drag() {
    let sb = Sandbox::new("carry-reminder");
    let mut e = sb.engine();
    clock::set(100.0, 1_800_000_000.0);
    let id = due_task(&mut e);
    e.check_tasks();
    requests(&mut e);
    carry(&mut e, true);
    run(&mut e, 101.0, 40.0);
    assert!(e.mode() == Mode::Carry);
    carry(&mut e, false);
    assert!(task_shown(&e, id), "{:?}", e.mode());
    assert_eq!(sounds(&mut e), 0, "ohne zweiten Ton");
}

#[test]
fn an_alarm_during_a_drag_or_covered_by_it_comes_after() {
    // Der Wecker stand schon, oder die Zeit endet erst beim Ziehen.
    for (name, ring_first) in [("carry-alarm-stands", true), ("carry-alarm-rings", false)] {
        for timer in [false, true] {
            let sb = Sandbox::new(&format!("{name}-{timer}"));
            let mut e = sb.engine();
            e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "auto_breaks": false, "sound": true, "open_on_end": true } } }));
            clock::set(100.0, 1_800_000_000.0);
            if timer {
                e.st.clocks.timer.set_minutes(1);
                e.st.clocks.timer.toggle(clock::wall());
            } else {
                e.st.pomodoro.toggle(clock::wall());
            }
            let kind = if timer { PeekKind::TimerOver } else { PeekKind::PhaseOver };
            requests(&mut e);
            if ring_first {
                e.frame(161.0, 1_800_000_061.0, 0.0);
                assert_eq!(alarm(&e), Some(kind.clone()), "{name}");
                carry(&mut e, true);
            } else {
                carry(&mut e, true);
                e.frame(161.0, 1_800_000_061.0, 0.0);
            }
            assert_eq!(sounds(&mut e), 1, "{name}: pünktlich");
            e.frame(200.0, 1_800_000_100.0, 0.0);
            assert!(e.mode() == Mode::Carry, "{name}");
            carry(&mut e, false);
            assert_eq!(alarm(&e), Some(kind), "{name}");
            assert_eq!(sounds(&mut e), 0, "{name}: nur einmal");
            e.frame(230.0, 1_800_000_130.0, 0.0);
            e.frame(260.0, 1_800_000_160.0, 0.0);
            assert!(e.peek.is_none(), "{name}");
        }
    }
}
