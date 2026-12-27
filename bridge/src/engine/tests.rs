//! Die Brücke von außen: Befehle rein, Zustand und Zeichnung raus.

use super::*;
use crate::state::PeekKind;
use notchi_core::agent::Act;
use serde_json::{json, Value};
use std::sync::MutexGuard;

/// Umgebungsvariablen und Uhr gelten für den ganzen Prozess.
static ENV: Mutex<()> = Mutex::new(());

struct Sandbox {
    dir: PathBuf,
    _lock: MutexGuard<'static, ()>,
}

impl Sandbox {
    fn new(name: &str) -> Self {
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

    fn engine(&self) -> Engine {
        clock::set(100.0, 0.0);
        // Die Sprache gilt für den ganzen Prozess, und die Tests der Vorlage
        // erwarten ihre eigene.
        Engine::new("/x/Brimsy".into(), "es", Arc::new(|| {}))
    }
}

impl Drop for Sandbox {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}

fn hook(e: &mut Engine, session: &str, rest: &str) {
    let json = format!(r#"{{"session_id":"{session}","cwd":"/w/{session}",{rest}}}"#);
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": json }));
}

fn run(e: &mut Engine, from: f64, secs: f64) -> Frame {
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

fn requests(e: &mut Engine) -> Vec<serde_json::Value> {
    serde_json::from_str(&e.take_requests()).unwrap()
}

/// Mit allen Seiten, offen auf `page`.
fn open_on(e: &mut Engine, page: &str) -> Frame {
    e.command(&json!({ "cmd": "open", "on": true }));
    e.command(&json!({ "cmd": "page", "page": page }));
    run(e, 200.0, 1.5)
}

fn texts(e: &Engine) -> String {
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
fn a_finished_pomodoro_opens_and_closes_again() {
    let sb = Sandbox::new("pomo");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "focus_min": 1, "sound": true, "open_on_end": true } } }));
    clock::set(100.0, 1_800_000_000.0);
    e.st.pomodoro.toggle(clock::wall());
    let f = e.frame(100.5, 1_800_000_000.0, 0.0);
    assert!(f.next_wake > 0.0);
    let f = e.frame(161.0, 1_800_000_061.0, 0.0);
    assert!(f.open == 1 && e.st.page == PageKind::Pomodoro);
    assert!(requests(&mut e).iter().any(|r| r["do"] == "sound"));
    let f = e.frame(170.0, 1_800_000_070.0, 0.0);
    assert_eq!(f.open, 0);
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
    assert!(e.net.due().is_none(), "nach dem Aufwachen keine Meldung");
}

fn unix(y: i32, mo: i32, d: i32, h: i32, mi: i32) -> f64 {
    // SAFETY: `tm` ist nur Zahlen und ein Zeiger, den niemand liest.
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    (tm.tm_year, tm.tm_mon, tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_isdst) = (y - 1900, mo - 1, d, h, mi, -1);
    unsafe { libc::mktime(&mut tm) as f64 }
}

#[test]
fn midnight_and_daylight_saving_keep_the_day_and_the_clock() {
    let sb = Sandbox::new("time");
    std::env::set_var("TZ", "Europe/Berlin");
    // SAFETY: die Tests mit Umgebung laufen nacheinander.
    unsafe { tzset() };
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
    std::env::remove_var("TZ");
    unsafe { tzset() };
}

extern "C" {
    fn tzset();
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
            let l = super::seats::look_of(base, seat.slot);
            (l.kind, l.tint)
        })
        .collect()
}

use notchi_core::settings::{MascotKind, MascotTint};

#[test]
fn every_session_keeps_its_own_mascot_until_it_ends() {
    use MascotKind::{Bolitas, Buh, Michi, Pixel};
    let sb = Sandbox::new("seats");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "agent_mascot", "helper": "claude", "on": true, "kind": "Michi", "tint": "Own" }));
    for s in ["a", "b", "c", "d", "e"] {
        claude(&mut e, s, "PreToolUse");
    }
    let own = MascotTint::Own;
    assert_eq!(
        seat_looks(&mut e, &["a", "b", "c", "d", "e"]),
        [(Michi, own), (Pixel, own), (Buh, own), (Bolitas, own), (Michi, MascotTint::Blue)]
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
        (s["per_session"] == false, s["keep_done"] == false, s["rex"] == false)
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
        assert_eq!((&s["per_session"], &s["keep_done"]), (&json!(true), &json!(true)));
    }
}

#[test]
fn the_switch_is_on_without_its_key_and_off_gives_one_mascot() {
    let sb = Sandbox::new("seatpref");
    let mut e = sb.engine();
    assert_eq!(state(&mut e)["per_session"], true);
    claude(&mut e, "a", "PreToolUse");
    claude(&mut e, "b", "PreToolUse");
    run(&mut e, 100.0, 0.5);
    assert_eq!(e.figures().len(), 1, "die zweite hat ihre eigene");
    e.command(&json!({ "cmd": "per_session", "on": false }));
    assert!(e.figures().is_empty());
    assert_eq!(state(&mut sb.engine())["per_session"], false, "gespeichert");
    std::fs::write(sb.dir.join("bridge.json"), "{}").unwrap();
    assert_eq!(state(&mut sb.engine())["per_session"], true, "fehlt der Schlüssel, gilt an");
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
    assert_eq!(e.seat_look(second).map(|(_, l)| l.kind), Some(MascotKind::Michi), "die zweite nach Bolitas");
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
fn next_to_a_running_session_a_newcomer_also_avoids_silent_ones() {
    let sb = Sandbox::new("beside");
    let mut e = sb.engine();
    say(&mut e, 100.0, "a");
    say(&mut e, 101.0, "b");
    say(&mut e, 1000.0, "b");
    // "a" ist verstummt, "b" läuft.
    say(&mut e, 1400.0, "c");
    assert_eq!((slot(&e, "c"), e.seats.live().count()), (2, 2));
}

fn say(e: &mut Engine, at: f64, name: &str) {
    clock::set(at, 0.0);
    claude(e, name, "PreToolUse");
}

fn slot(e: &Engine, name: &str) -> usize {
    e.seats.of(notchi_core::agent::hash(name)).unwrap().slot
}

#[test]
fn every_figure_looks_different_from_the_first() {
    use notchi_core::settings::{MascotKind, MascotLook, MascotTint};
    for tint in [MascotTint::Own, MascotTint::White, MascotTint::Blue] {
        let base = MascotLook { kind: MascotKind::Michi, tint, name: String::new() };
        let looks: Vec<_> =
            (0..16).map(|n| super::seats::look_of(base.clone(), n)).map(|l| (format!("{:?}", l.kind), format!("{:?}", l.tint))).collect();
        let unique: std::collections::HashSet<_> = looks.iter().collect();
        assert_eq!(unique.len(), 16, "{looks:?}");
        assert!(looks[4..].iter().all(|(_, t)| *t != format!("{tint:?}") && t != "White" && t != "Own"));
    }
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
struct Program(std::process::Child);

impl Program {
    fn new() -> Self {
        Self(std::process::Command::new("/bin/sleep").arg("120").spawn().unwrap())
    }

    fn proc(&self) -> crate::proc::Proc {
        crate::proc::Proc::of(self.0.id() as i32).unwrap()
    }

    fn quit(&mut self) {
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

fn always(sb: &Sandbox) -> Engine {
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
    assert_eq!(cards(&e), [("a".to_string(), super::draw::own("Fertig", "Done").to_string())]);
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
