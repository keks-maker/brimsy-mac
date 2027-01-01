//! Prüfungen zum Stand 0.11.0 der Vorlage: die Szenen der Figur, soweit die
//! Steuerung sie auslöst.

use super::tests::{run, Sandbox};
use super::*;
use crate::commands::{Command, TodoCmd};
use crate::state::PeekKind;
use notchi_core::acting::Play;
use notchi_core::pomodoro::Phase;
use notchi_core::visit::Moment;
use serde_json::json;

/// Eine verspielte Figur, zur Ruhe gekommen.
fn playful(sb: &Sandbox) -> Engine {
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "set", "settings": { "mascot": true } }));
    e.command(&json!({ "cmd": "mood", "mood": "Playful" }));
    run(&mut e, 100.0, 5.0);
    e.st.visits = Default::default();
    e.peek = None;
    e.hud = None;
    e
}

fn visit(e: &Engine) -> Option<Moment> {
    e.st.visits.showing().map(|v| v.moment)
}

fn scene(e: &Engine) -> Option<Play> {
    e.st.scene.map(|s| s.0)
}

fn volume(e: &mut Engine, level: f64, muted: bool) {
    e.command(&json!({ "cmd": "volume", "level": level, "muted": muted }));
}

#[test]
fn loud_and_silent_bring_the_figure_only_when_the_hud_may_show() {
    let sb = Sandbox::new("sound");
    let mut e = playful(&sb);
    volume(&mut e, 0.5, false);
    volume(&mut e, 0.95, false);
    assert_eq!(scene(&e), Some(Play::Blast));
    let wide = crate::acting::hud_width(e.hud.as_ref().unwrap(), e.st.scene);
    assert!(wide > 220.0, "{wide}");
    let until = e.hud_until;
    assert!(until - crate::clock::mono() > 1.5, "ihre Szene ganz");
    volume(&mut e, 0.95, true);
    assert_eq!(scene(&e), Some(Play::Mute));

    e.st.scene = None;
    e.command(&json!({ "cmd": "set", "settings": { "huds": { "volume": false } } }));
    volume(&mut e, 0.5, false);
    volume(&mut e, 0.95, false);
    assert_eq!(scene(&e), None);
}

#[test]
fn a_done_task_is_answered_and_leaves_although_the_pointer_stays() {
    let sb = Sandbox::new("told");
    let mut e = playful(&sb);
    let now = crate::clock::local_now();
    let today = Some(notchi_core::datetime::Date::of(&now));
    let a = e.st.store.todo.add("a", today, now).unwrap();
    let b = e.st.store.todo.add("b", today, now).unwrap();
    let check = |e: &mut Engine, c: TodoCmd| {
        e.st.cmds.push(Command::Todo(c));
        e.run_commands();
    };
    e.show_peek(PeekKind::Task(a), false);
    check(&mut e, TodoCmd::Check(a));
    assert_eq!(e.peek, Some(PeekKind::TaskTold { title: "a".into(), done: true }));
    assert_eq!(scene(&e), Some(Play::Ticked));
    assert_ne!(visit(&e), Some(Moment::AllDone), "eine ist noch offen");
    e.hovering = true;
    let t = crate::clock::mono();
    run(&mut e, t, 4.0);
    assert!(e.peek.is_none(), "{:?}", e.peek);

    e.hovering = false;
    e.show_peek(PeekKind::Task(b), false);
    check(&mut e, TodoCmd::Snooze(b));
    assert_eq!(e.peek, Some(PeekKind::TaskTold { title: "b".into(), done: false }));
    assert_eq!(scene(&e), Some(Play::Later));
}

#[test]
fn without_a_figure_the_answered_notice_goes_at_once_and_the_last_task_is_cheered() {
    let sb = Sandbox::new("told-none");
    let mut e = playful(&sb);
    let now = crate::clock::local_now();
    let id = e.st.store.todo.add("a", Some(notchi_core::datetime::Date::of(&now)), now).unwrap();
    e.st.cmds.push(Command::Todo(TodoCmd::Check(id)));
    e.run_commands();
    assert_eq!(visit(&e), Some(Moment::AllDone));

    e.command(&json!({ "cmd": "mood", "mood": "Quiet" }));
    let id = e.st.store.todo.add("b", None, now).unwrap();
    e.show_peek(PeekKind::Task(id), false);
    e.st.cmds.push(Command::Todo(TodoCmd::Check(id)));
    e.run_commands();
    assert!(e.peek.is_none(), "{:?}", e.peek);
}

#[test]
fn camera_and_microphone_count_from_their_start_only() {
    let sb = Sandbox::new("calls");
    let mut e = playful(&sb);
    let report = |e: &mut Engine, camera: bool, mic: bool, first: bool| {
        e.st.visits = Default::default();
        e.command(&json!({ "cmd": "in_use", "camera": camera, "mic": mic, "first": first }));
    };
    report(&mut e, true, true, true);
    assert_eq!(visit(&e), None, "lief schon beim Start");
    report(&mut e, false, false, false);
    assert_eq!(visit(&e), None);
    report(&mut e, false, true, false);
    assert_eq!(visit(&e), Some(Moment::OnMic));
    report(&mut e, true, true, false);
    assert_eq!(visit(&e), Some(Moment::OnCamera));
    assert!(e.st.in_use.camera.is_empty(), "für die Kamera bleibt der Punkt weg");

    e.command(&json!({ "cmd": "antic", "key": "calls", "on": false }));
    report(&mut e, false, false, false);
    report(&mut e, true, false, false);
    assert_eq!(visit(&e), None);
}

#[test]
fn after_a_long_sleep_it_stretches_once_the_screen_is_unlocked() {
    let sb = Sandbox::new("wake");
    let mut e = playful(&sb);
    let sleep = |e: &mut Engine, secs: f64| {
        e.st.visits = Default::default();
        e.command(&json!({ "cmd": "sleep" }));
        e.slept_at = Some(super::events::real_time() - secs);
        e.command(&json!({ "cmd": "resumed" }));
    };
    sleep(&mut e, 600.0);
    assert_eq!(visit(&e), None, "kurz geschlafen");
    e.command(&json!({ "cmd": "locked", "on": true }));
    sleep(&mut e, 3600.0);
    assert_eq!(visit(&e), None, "noch gesperrt");
    e.command(&json!({ "cmd": "locked", "on": false }));
    assert_eq!(visit(&e), Some(Moment::WakeUp));
    e.st.visits = Default::default();
    e.command(&json!({ "cmd": "locked", "on": false }));
    assert_eq!(visit(&e), None, "nur einmal");

    // Das Entsperren kommt vor der Meldung des Aufwachens an.
    e.command(&json!({ "cmd": "locked", "on": true }));
    e.command(&json!({ "cmd": "sleep" }));
    e.slept_at = Some(super::events::real_time() - 3600.0);
    e.command(&json!({ "cmd": "locked", "on": false }));
    assert_eq!(visit(&e), None, "noch nicht aufgewacht");
    e.command(&json!({ "cmd": "resumed" }));
    assert_eq!(visit(&e), Some(Moment::WakeUp));
}

#[test]
fn a_controller_stays_longer_because_the_figure_is_in_the_middle() {
    let sb = Sandbox::new("pad");
    let mut e = playful(&sb);
    e.command(&json!({ "cmd": "gear", "id": "aa", "name": "Pad", "kind": "gamepad", "connected": true }));
    assert_eq!(scene(&e), Some(Play::Pad));
    assert!(e.peek_until - crate::clock::mono() > 3.5);
}

#[test]
fn dropped_files_fall_into_its_mouth() {
    let sb = Sandbox::new("gulp");
    let mut e = playful(&sb);
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "shelf": true } } }));
    let file = sb.dir.join("a.txt");
    std::fs::write(&file, "a").unwrap();
    let paths = json!([file.to_string_lossy()]);
    e.command(&json!({ "cmd": "drag_enter", "paths": paths }));
    assert!(e.st.drop_since > 0.0);
    e.command(&json!({ "cmd": "drop", "paths": paths }));
    assert!(e.st.gulp_at.is_some());
    // Schon da: nichts Neues, nichts zu schlucken.
    e.command(&json!({ "cmd": "drop", "paths": paths }));
    assert!(e.st.gulp_at.is_none());
}

#[test]
fn the_pomodoro_brings_coffee_for_the_break() {
    let sb = Sandbox::new("break");
    let mut e = playful(&sb);
    e.command(&json!({ "cmd": "set", "settings": { "pomodoro": { "open_on_end": false } } }));
    e.st.visits = Default::default();
    e.st.pomodoro.toggle(crate::clock::wall() - 25.0 * 60.0 - 1.0);
    assert_eq!(e.st.pomodoro.phase, Phase::Focus);
    e.pomodoro_tick(false);
    assert_eq!(visit(&e), Some(Moment::Break));
}

#[test]
fn settings_of_an_earlier_version_load_without_the_new_switch() {
    let sb = Sandbox::new("antics-old");
    let own = r#"{"mascot":true,"mascot_mood":"Normal","mascot_own":{"celebrates":true,"worries":true,"notices":true,"lingers":true,"petted":false,"music":false,"keys":false}}"#;
    std::fs::write(sb.dir.join("settings.json"), own).unwrap();
    let e = sb.engine();
    let a = e.st.settings.antics();
    assert!(a.celebrates && !a.petted && !a.calls);
}
