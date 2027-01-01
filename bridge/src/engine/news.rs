//! Prüfungen zum Stand 0.10.0 der Vorlage.

use super::tests::{alarm, open_on, requests, run, Sandbox};
use super::*;
use crate::state::PeekKind;
use crate::commands::{ClipCmd, ClockCmd, Command, ShelfCmd};
use notchi_core::stopclock::Choice;
use serde_json::json;

fn power_off(e: &mut Engine) {
    e.command(&json!({ "cmd": "power", "percent": 90, "has_battery": true, "ac_online": true }));
    e.command(&json!({ "cmd": "power", "percent": 90, "has_battery": true, "ac_online": false }));
}

#[test]
fn do_not_disturb_keeps_away_only_what_is_chosen() {
    let sb = Sandbox::new("hush-pc");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "dnd": true } }));
    run(&mut e, 100.0, 3.0);
    power_off(&mut e);
    assert!(e.peek.is_none());
    // Tasten antworten trotzdem.
    e.command(&json!({ "cmd": "volume", "level": 0.5 }));
    e.command(&json!({ "cmd": "volume", "level": 0.7 }));
    assert!(e.hud.is_some());
    e.command(&json!({ "cmd": "dismiss" }));
    e.command(&json!({ "cmd": "set", "settings": { "dnd_holds": { "pc": false } } }));
    assert!(e.st.settings.dnd_holds.reminders, "die übrigen bleiben");
    power_off(&mut e);
    assert!(matches!(e.peek, Some(PeekKind::Charger { .. })));
}

#[test]
fn a_shown_notice_leaves_when_its_group_is_switched_to_be_kept_away() {
    let sb = Sandbox::new("hush-later");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "dnd": true, "dnd_holds": { "pc": false } } }));
    run(&mut e, 100.0, 3.0);
    power_off(&mut e);
    assert!(e.peek.is_some());
    e.command(&json!({ "cmd": "set", "settings": { "dnd_holds": { "pc": true } } }));
    assert!(e.peek.is_none());
}

#[test]
fn a_loose_timer_counts_in_the_closed_notch_and_rings_once() {
    let sb = Sandbox::new("timer");
    let mut e = sb.engine();
    e.frame(99.0, 1_800_000_000.0, 0.0);
    e.st.cmds.push(Command::Clock(ClockCmd::SetMinutes(1)));
    e.st.cmds.push(Command::Clock(ClockCmd::ToggleTimer));
    e.run_commands();
    let f = e.frame(100.0, 1_800_000_000.0, 0.0);
    assert!(f.next_wake > 100.0 && f.next_wake <= 101.1, "jede Sekunde: {}", f.next_wake);
    assert!(super::tests::texts(&e).contains("1:00") || super::tests::texts(&e).contains("0:59"), "{}", super::tests::texts(&e));
    requests(&mut e);
    e.frame(161.0, 1_800_000_061.0, 0.0);
    assert!(!e.expanded && alarm(&e) == Some(PeekKind::TimerOver));
    assert!(requests(&mut e).iter().any(|r| r["do"] == "sound"));
}

#[test]
fn a_hushed_timer_waits_for_the_end_of_do_not_disturb() {
    let sb = Sandbox::new("timer-dnd");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "dnd": true } }));
    e.frame(99.0, 1_800_000_000.0, 0.0);
    e.st.cmds.push(Command::Clock(ClockCmd::SetMinutes(1)));
    e.st.cmds.push(Command::Clock(ClockCmd::ToggleTimer));
    e.run_commands();
    e.frame(100.0, 1_800_000_000.0, 0.0);
    e.frame(161.0, 1_800_000_061.0, 0.0);
    assert!(!e.expanded);
    e.command(&json!({ "cmd": "set", "settings": { "dnd": false } }));
    assert!(!e.expanded && alarm(&e) == Some(PeekKind::TimerOver));
}

#[test]
fn the_timer_shortcut_moves_the_chosen_clock() {
    let sb = Sandbox::new("timer-key");
    let mut e = sb.engine();
    e.st.clocks.chosen = Choice::Stopwatch;
    e.command(&json!({ "cmd": "action", "name": "timer" }));
    assert!(e.st.clocks.watch.is_running() && !e.st.pomodoro.is_running());
}

fn shelf_with(e: &mut Engine, sb: &Sandbox, names: &[&str]) -> Vec<String> {
    let paths: Vec<String> = names
        .iter()
        .map(|n| {
            let path = sb.dir.join(n);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(&path, n).unwrap();
            path.to_string_lossy().into_owned()
        })
        .collect();
    e.command(&json!({ "cmd": "drop", "paths": paths }));
    requests(e);
    paths
}

#[test]
fn a_double_click_opens_a_shelf_card_and_one_click_only_selects() {
    let sb = Sandbox::new("double");
    let mut e = sb.engine();
    let paths = shelf_with(&mut e, &sb, &["a.txt"]);
    open_on(&mut e, "shelf");
    let id = crate::ui::wid_n("shelf.card", e.st.store.shelf.items[0].id);
    let at = e.hits.iter().find(|h| h.id == id).expect("Karte").rect.center();
    e.pointer_down(at);
    e.pointer_up(at);
    run(&mut e, 210.0, 0.2);
    assert!(!requests(&mut e).iter().any(|r| r["do"] == "open"));
    e.double_down(at);
    e.pointer_up(at);
    run(&mut e, 211.0, 0.2);
    assert!(requests(&mut e).iter().any(|r| r["do"] == "open" && r["path"] == paths[0].as_str()));
}

#[test]
fn shelf_files_are_shown_copied_and_zipped_without_touching_them() {
    let sb = Sandbox::new("zip");
    let mut e = sb.engine();
    let paths = shelf_with(&mut e, &sb, &["eins/a.txt", "zwei/a.txt"]);
    let ids: Vec<u64> = e.st.store.shelf.items.iter().map(|i| i.id).collect();
    e.st.cmds.push(Command::Shelf(ShelfCmd::CopyPaths(ids.clone())));
    e.st.cmds.push(Command::Shelf(ShelfCmd::ShowInFolder(ids.clone())));
    e.run_commands();
    let asked = requests(&mut e);
    assert!(asked.iter().any(|r| r["do"] == "copy_text" && r["text"].as_str().unwrap().lines().count() == 2), "{asked:?}");
    assert!(asked.iter().any(|r| r["do"] == "reveal"));
    let work = sb.dir.join("work");
    let first = super::zip::make(&paths, "Archiv", &work).expect("Zip");
    let second = super::zip::make(&paths, "Archiv", &work).expect("Zip");
    assert!(first.ends_with("eins/Archiv.zip") && second.ends_with("eins/Archiv (2).zip"), "{first:?} {second:?}");
    let list = std::process::Command::new("/usr/bin/zipinfo").arg("-1").arg(&first).output().unwrap();
    assert_eq!(String::from_utf8_lossy(&list.stdout), "a.txt\na (2).txt\n");
    assert_eq!(std::fs::read_to_string(&paths[1]).unwrap(), "zwei/a.txt");
    assert_eq!(std::fs::read_dir(sb.dir.join("eins")).unwrap().count(), 3, "keine Reste");
    e.on_zip("Archiv.zip".into(), Some(first));
    assert_eq!(e.st.store.shelf.items.len(), 3);
    assert!(matches!(e.peek, Some(PeekKind::Zip { .. })));
}

#[test]
fn text_read_from_a_picture_is_copied() {
    let sb = Sandbox::new("ocr");
    let mut e = sb.engine();
    e.st.cmds.push(Command::Clip(ClipCmd::ReadImage(7)));
    e.run_commands();
    e.st.ui.clipboard.read_started(7);
    requests(&mut e);
    e.command(&json!({ "cmd": "text_read", "id": 7, "lines": [" Hallo ", "Welt"] }));
    assert!(requests(&mut e).iter().any(|r| r["do"] == "copy_text" && r["text"] == "Hallo\nWelt"));
    e.command(&json!({ "cmd": "text_read", "id": 7, "lines": [] }));
    assert!(requests(&mut e).is_empty());
}

#[test]
fn the_clipboard_key_lets_typing_search() {
    let sb = Sandbox::new("find");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "clip_enabled", "on": true }));
    e.command(&json!({ "cmd": "clip_text", "text": "Apfelkuchen" }));
    e.command(&json!({ "cmd": "clip_text", "text": "Birne" }));
    e.command(&json!({ "cmd": "action", "name": "page.clipboard" }));
    let f = run(&mut e, 100.0, 1.5);
    assert_eq!(f.wants_keys, 1);
    for c in "apf".chars() {
        e.key(KeyInput::Char(c));
        run(&mut e, 102.0, 0.3);
    }
    run(&mut e, 104.0, 1.0);
    let shown = super::tests::texts(&e);
    assert!(shown.contains("Apfelkuchen"), "{shown}");
    assert!(e.text_focus && e.input.focused.is_some_and(crate::pages::clipboard::is_finding));
}

/// Einstellungen und Daten, wie 0.9.2 auf dem Mac sie schrieb.
#[test]
fn what_the_previous_mac_version_saved_loads_without_loss() {
    let sb = Sandbox::new("migrate");
    std::fs::write(sb.dir.join("settings.json"), include_str!("fixtures/settings-0.9.2.json")).unwrap();
    std::fs::write(sb.dir.join("data.json"), include_str!("fixtures/data-0.9.2.json")).unwrap();
    std::fs::write(sb.dir.join("bridge.json"), r#"{"per_session":true,"rex":true,"rex_zoom":2,"keep_done":true,"classic_line":true}"#).unwrap();
    let mut e = sb.engine();
    let s = &e.st.settings;
    assert!(!s.shelf_downloads, "wer es nicht gewählt hat, bleibt dabei");
    assert!(s.dnd && s.dnd_holds == Default::default());
    assert!(s.mascot && s.mascot_kind == notchi_core::settings::MascotKind::Michi);
    assert!(e.st.settings.agent_sessions.figures && e.keep_done);
    assert_eq!(e.st.store.shelf.items.len(), 1);
    assert_eq!(e.st.store.todo.tasks.len(), 1);
    e.command(&json!({ "cmd": "set", "settings": { "dnd": false } }));
    drop(e);
    let written: serde_json::Value = serde_json::from_slice(&std::fs::read(sb.dir.join("settings.json")).unwrap()).unwrap();
    let before: serde_json::Value = serde_json::from_str(include_str!("fixtures/settings-0.9.2.json")).unwrap();
    for (key, value) in before.as_object().unwrap().iter().filter(|(k, _)| *k != "dnd") {
        keeps(value, &written[key], key);
    }
}

/// Alles Alte steht noch da; Neues darf dazukommen.
fn keeps(old: &serde_json::Value, new: &serde_json::Value, at: &str) {
    match (old, new) {
        (serde_json::Value::Object(o), serde_json::Value::Object(n)) => {
            for (k, v) in o {
                keeps(v, n.get(k).unwrap_or(&serde_json::Value::Null), &format!("{at}.{k}"));
            }
        }
        (serde_json::Value::Number(o), serde_json::Value::Number(n)) => {
            assert!((o.as_f64().unwrap() - n.as_f64().unwrap()).abs() < 1e-5, "{at}: {o} -> {n}");
        }
        _ => assert_eq!(old, new, "{at}"),
    }
}

/// Eine Figur, die mitspielt, bringt Bilder nur, solange ihre Szene läuft.
#[test]
fn a_figure_acting_along_with_a_notice_comes_to_rest() {
    let sb = Sandbox::new("acting");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "mascot_mood": "Normal" } }));
    run(&mut e, 100.0, 3.0);
    e.command(&json!({ "cmd": "headphones", "name": "Buds" }));
    assert!(matches!(e.st.scene, Some((notchi_core::acting::Play::Listen, _))));
    let f = run(&mut e, 103.0, 1.0);
    assert!(f.fps > 0.0);
    let f = run(&mut e, 104.0, 4.0);
    assert!(e.peek.is_none() || f.fps == 0.0, "{}", f.fps);
}

#[test]
fn scrolling_down_on_a_notice_opens_the_notch_instead() {
    let sb = Sandbox::new("scroll-notice");
    let mut e = sb.engine();
    run(&mut e, 100.0, 3.0);
    power_off(&mut e);
    e.command(&json!({ "cmd": "wheel", "delta": 1.0, "down": false }));
    assert!(e.peek.is_some() && !e.expanded);
    e.command(&json!({ "cmd": "wheel", "delta": 1.0, "down": true }));
    assert!(e.peek.is_none() && e.expanded);
}

/// Folgt `next_wake` 300 s lang; wie oft dafür geweckt wurde.
fn wakes_in_300s(e: &mut Engine, idle: f64) -> usize {
    let (mut t, mut n) = (100.0, 0);
    while t < 400.0 {
        let f = e.frame(t, 1_800_000_000.0 + t - 100.0, idle);
        assert!(f.next_wake > t);
        (t, n) = (f.next_wake, n + 1);
    }
    n
}

#[test]
fn a_running_watch_wakes_only_where_its_count_is_seen() {
    use notchi_core::stopclock::Seen;
    let sb = Sandbox::new("clock-seen");
    let mut e = sb.engine();
    e.frame(99.0, 1_800_000_000.0, 0.0);
    // Was die ruhende Figur ohne Stoppuhr selbst braucht.
    e.frame(99.2, 1_800_000_000.0, 200.0);
    let without = wakes_in_300s(&mut e, 200.0);
    e.st.mascot = None;
    e.frame(99.3, 1_800_000_000.0, 0.0);
    e.st.clocks.watch.toggle(1_800_000_000.0);
    assert_eq!(e.clocks_seen(), Seen::Closed);
    e.frame(99.5, 1_800_000_000.0, 200.0);
    assert!(e.st.mascot.is_some(), "die Figur ruht");
    assert_eq!(e.clocks_seen(), Seen::Nowhere, "Figur");
    let n = wakes_in_300s(&mut e, 200.0);
    assert!(n <= without + 1, "{n} statt {without} Bilder");
    e.st.mascot = None;
    e.cutout = (200.0, 32.0);
    assert_eq!(e.clocks_seen(), Seen::Closed, "neben der Aussparung");
    e.cutout = (0.0, 0.0);
    power_off(&mut e);
    assert!(e.peek.is_some());
    assert_eq!(e.clocks_seen(), Seen::Nowhere, "Meldung");
    e.command(&json!({ "cmd": "dismiss" }));
    e.command(&json!({ "cmd": "volume", "level": 0.5 }));
    e.command(&json!({ "cmd": "volume", "level": 0.7 }));
    assert!(e.hud.is_some());
    assert_eq!(e.clocks_seen(), Seen::Nowhere, "HUD");
    e.hud = None;
    e.command(&json!({ "cmd": "set", "settings": { "agents": { "show": "Always" } } }));
    e.command(&json!({ "cmd": "hook", "helper": "claude", "json": r#"{"session_id":"a","cwd":"/w/a","hook_event_name":"UserPromptSubmit"}"# }));
    run(&mut e, 500.0, 1.0);
    assert!(!e.crowd.is_empty());
    assert_eq!(e.clocks_seen(), Seen::Nowhere, "Figuren der Helfer");
    e.crowd.clear();
    e.command(&json!({ "cmd": "set", "settings": { "mascot": true } }));
    e.set_max_width(70.0);
    assert_eq!(e.clocks_seen(), Seen::Nowhere, "schmal: die Figur statt der Uhr");
}

#[test]
fn a_timer_behind_a_resting_figure_still_rings_on_time() {
    let sb = Sandbox::new("timer-rest");
    let mut e = sb.engine();
    e.frame(99.0, 1_800_000_000.0, 0.0);
    e.st.clocks.timer.set_minutes(2);
    e.st.clocks.timer.toggle(1_800_000_000.0);
    let mut t = 100.0;
    while t < 400.0 {
        let f = e.frame(t, 1_800_000_000.0 + t - 100.0, 200.0);
        if alarm(&e).is_some() {
            break;
        }
        t = f.next_wake;
    }
    assert!(alarm(&e).is_some() && (220.0..220.2).contains(&t), "{t}");
}

#[test]
fn downloads_give_way_to_newer_ones_and_own_files_stay() {
    let sb = Sandbox::new("download-full");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "shelf_downloads": true, "pages": { "shelf": true } } }));
    let own = shelf_with(&mut e, &sb, &["mine.txt"]).remove(0);
    for n in 0..120 {
        e.add_downloads(vec![format!("{}/d{n}.bin", sb.dir.display())]);
    }
    let items = &e.st.store.shelf.items;
    assert_eq!(items.len(), notchi_core::shelf::MAX_ITEMS);
    assert!(items.iter().any(|i| i.path == own && !i.auto));
    assert!(items[0].auto && items[0].path.ends_with("d119.bin"), "{}", items[0].path);
}

/// Was Python aus dem Zip liest: je Eintrag Name, Kennzeichen, Rechte und Inhalt.
fn python_reads(zip: &std::path::Path) -> Vec<(String, u64, u32, String)> {
    let script = "import json,sys,zipfile\nz=zipfile.ZipFile(sys.argv[1])\nassert z.testzip() is None\n\
        print(json.dumps([[i.filename,i.flag_bits,i.external_attr>>16,z.read(i).decode('utf-8','replace')] for i in z.infolist()]))";
    let out = std::process::Command::new("/usr/bin/python3").args(["-I", "-c", script]).arg(zip).output().unwrap();
    assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
    serde_json::from_slice(&out.stdout).unwrap()
}

#[test]
fn a_zip_never_follows_a_link() {
    let sb = Sandbox::new("zip-links");
    let secret = sb.dir.join("fremd/geheim.txt");
    std::fs::create_dir_all(secret.parent().unwrap()).unwrap();
    std::fs::write(&secret, "GEHEIM").unwrap();
    let mut paths = Vec::new();
    for dir in ["eins/d", "zwei/d"] {
        let dir = sb.dir.join(dir);
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("x.txt"), "x").unwrap();
        std::os::unix::fs::symlink(&secret, dir.join("datei")).unwrap();
        std::os::unix::fs::symlink(secret.parent().unwrap(), dir.join("ordner")).unwrap();
        paths.push(dir.to_string_lossy().into_owned());
    }
    for (link, to) in [("eins/direkt.txt", secret.clone()), ("zwei/direkt", secret.parent().unwrap().into())] {
        let link = sb.dir.join(link);
        std::os::unix::fs::symlink(to, &link).unwrap();
        paths.push(link.to_string_lossy().into_owned());
    }
    let zip = super::zip::make(&paths, "Archiv", &sb.dir.join("work")).expect("Zip");
    let got = python_reads(&zip);
    assert!(got.iter().all(|e| !e.3.contains("GEHEIM") && !e.0.contains("geheim")), "{got:?}");
    let links: Vec<&str> = got.iter().filter(|e| e.2 & 0o170000 == 0o120000).map(|e| e.0.as_str()).collect();
    assert_eq!(links, ["d/datei", "d/ordner", "d (2)/datei", "d (2)/ordner", "direkt.txt", "direkt"], "{got:?}");
}

#[test]
fn names_in_a_zip_are_marked_as_utf8() {
    use std::os::unix::fs::PermissionsExt;
    let sb = Sandbox::new("zip-utf8");
    let nfd = "A\u{308}pfel 😀.txt";
    let folder = sb.dir.join(format!("O\u{308}rdner {}", "u\u{308}".repeat(40)));
    std::fs::create_dir_all(folder.join("leer")).unwrap();
    std::fs::write(folder.join("läuft.sh"), "#!/bin/sh\n").unwrap();
    std::fs::set_permissions(folder.join("läuft.sh"), std::fs::Permissions::from_mode(0o755)).unwrap();
    std::os::unix::fs::symlink("läuft.sh", folder.join("zeigt")).unwrap();
    std::fs::write(sb.dir.join(nfd), "apfel").unwrap();
    let paths = [sb.dir.join(nfd), folder].map(|p| p.to_string_lossy().into_owned());
    let zip = super::zip::make(&paths, "Archiv", &sb.dir.join("work")).expect("Zip");
    let got = python_reads(&zip);
    let dir = format!("Ördner {}", "ü".repeat(40));
    let entry = |name: &str| got.iter().find(|e| e.0 == name).unwrap_or_else(|| panic!("{name}: {got:?}"));
    let apple = entry("Äpfel 😀.txt");
    assert_eq!((apple.1 & 0x800, apple.3.as_str()), (0x800, "apfel"));
    entry(&format!("{dir}/leer/"));
    assert_eq!(entry(&format!("{dir}/läuft.sh")).2 & 0o777, 0o755);
    assert_eq!(entry(&format!("{dir}/zeigt")).3, "läuft.sh");
    assert!(got.iter().all(|e| e.1 & 0x800 != 0), "{got:?}");
}

#[test]
fn a_long_link_target_survives() {
    let sb = Sandbox::new("zip-long");
    let folder = sb.dir.join("d");
    std::fs::create_dir_all(&folder).unwrap();
    let to = format!("../{}/ziel-ä", "x".repeat(180));
    std::os::unix::fs::symlink(&to, folder.join("l".repeat(120))).unwrap();
    let zip = super::zip::make(&[folder.to_string_lossy().into_owned()], "Archiv", &sb.dir).expect("Zip");
    let got = python_reads(&zip);
    assert_eq!((got[1].0.len(), got[1].3.as_str()), (122, to.as_str()), "{got:?}");
}

#[test]
fn an_unfinished_zip_from_last_time_is_swept_away() {
    let sb = Sandbox::new("zip-sweep");
    let part = sb.dir.join(".brimsy-1-0.zip");
    std::fs::write(&part, "half").unwrap();
    std::fs::write(sb.dir.join("zip-1-0.part"), part.to_string_lossy().as_bytes()).unwrap();
    std::fs::write(sb.dir.join("keep.zip"), "keep").unwrap();
    std::fs::write(sb.dir.join("zip-1-1.part"), sb.dir.join("keep.zip").to_string_lossy().as_bytes()).unwrap();
    super::zip::sweep(&sb.dir);
    assert!(!part.exists() && !sb.dir.join("zip-1-0.part").exists());
    assert!(sb.dir.join("keep.zip").exists(), "nur eigene Zwischendateien");
}

#[test]
fn a_click_on_a_notice_opens_the_page_the_original_opens() {
    use crate::pages::shelf::ZipEnd;
    let sb = Sandbox::new("peek-page");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "shelf": true } } }));
    run(&mut e, 100.0, 1.0);
    e.st.page = PageKind::Music;
    e.on_zip_end("a.zip".into(), ZipEnd::Ready);
    let f = run(&mut e, 101.0, 2.0);
    let p = Point::new(f.w / 2.0, f.h / 2.0);
    e.pointer_move(Some(p));
    e.pointer_down(p);
    e.pointer_up(p);
    assert!(e.expanded && e.st.page == PageKind::Shelf, "{:?}", e.st.page);
    assert_eq!(peek_page(&PeekKind::Snip), Some(PageKind::Clipboard));
}

#[test]
fn an_unreadable_settings_file_gives_mac_defaults_and_stays() {
    use std::os::unix::fs::PermissionsExt;
    let sb = Sandbox::new("unreadable");
    let path = sb.dir.join("settings.json");
    std::fs::write(&path, r#"{"scale":1.3}"#).unwrap();
    let mode = |m| std::fs::set_permissions(&path, std::fs::Permissions::from_mode(m)).unwrap();
    mode(0o000);
    let mut e = sb.engine();
    assert!(!e.st.settings.shelf_downloads);
    e.command(&json!({ "cmd": "set", "settings": { "scale": 1.1 } }));
    drop(e);
    mode(0o644);
    assert_eq!(std::fs::read_to_string(&path).unwrap(), r#"{"scale":1.3}"#);
}

#[test]
fn a_damaged_settings_file_gives_mac_defaults_and_keeps_a_copy() {
    let sb = Sandbox::new("damaged-mac");
    std::fs::write(sb.dir.join("settings.json"), "{ kaputt").unwrap();
    let e = sb.engine();
    assert!(!e.st.settings.shelf_downloads);
    let kept = std::fs::read_dir(&sb.dir).unwrap().flatten().any(|f| f.file_name().to_string_lossy().contains("corrupt"));
    assert!(kept);
}
