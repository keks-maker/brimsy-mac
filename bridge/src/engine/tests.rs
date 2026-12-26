//! Die Brücke von außen: Befehle rein, Zustand und Zeichnung raus.

use super::*;
use crate::state::PeekKind;
use notchi_core::agent::Act;
use serde_json::json;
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
    assert_eq!(e.st.crowd.seats(103.0).count(), 3);
    hook(&mut e, "b", r#""hook_event_name":"Notification","notification_type":"permission_prompt""#);
    let f = run(&mut e, 104.0, 1.0);
    assert!(e.peek.is_some() && f.h > CLOSED_H, "Meldung: wartet");
    assert!(e.st.agents.all(105.0).any(|a| a.2 == Act::Wait));
    for s in ["a", "b", "c"] {
        hook(&mut e, s, r#""hook_event_name":"SessionEnd""#);
    }
    run(&mut e, 120.0, 4.0);
    assert!(e.st.crowd.is_empty());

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
    // Drei Helfer in ±133 Punkten: enger, aber alle da.
    e.set_max_width(266.0);
    e.command(&json!({ "cmd": "set", "settings": { "agents": { "show": "Always" } } }));
    for id in ["a", "b", "c", "d"] {
        e.command(&json!({ "cmd": "hook", "helper": "claude",
            "json": format!(r#"{{"session_id":"{id}","cwd":"/w/{id}","hook_event_name":"PreToolUse","tool_name":"Edit"}}"#) }));
    }
    let f = run(&mut e, 101.0, 3.0);
    assert!(e.st.crowd.seats(104.0).count() == 3 && e.st.crowd.width() > 246.0);
    assert!(f.w <= 266.0, "{}", f.w);
    assert!(draw::squeeze(&e.st, 246.0) >= 0.6 && texts(&e).contains("+1"));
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
    assert!(matches!(e.peek, Some(PeekKind::Headphones { .. })));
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
