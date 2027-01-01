//! „Fast voll“, der Weg zum Fenster einer Sitzung und wer bei mehreren vorangeht.

use super::tests::{always, requests, run, Sandbox};
use super::*;
use crate::state::PeekKind;
use crate::ui::{wid_n, WidgetId};
use notchi_core::agent::{Filling, NoticeKind, Who};
use notchi_core::usage::{Context, Limit, Usage};
use serde_json::{json, Value};

const EDIT: &str = r#""hook_event_name":"PreToolUse","tool_name":"Edit""#;
const STOP: &str = r#""hook_event_name":"Stop""#;

/// Ein Schritt einer Sitzung mit eigener Kette von Prozessen.
fn step(e: &mut Engine, session: &str, rest: &str, more: Value) {
    let json = format!(r#"{{"session_id":"{session}","cwd":"/w/{session}",{rest}}}"#);
    let mut cmd = json!({ "cmd": "hook", "helper": "claude", "json": json });
    cmd.as_object_mut().unwrap().extend(more.as_object().unwrap().clone());
    e.command(&cmd);
}

fn chain(pid: i32) -> Value {
    json!({ "chain": [{ "pid": pid, "start": 5 }] })
}

fn id(session: &str) -> u64 {
    notchi_core::agent::Signal::from_hook("claude", format!(r#"{{"session_id":"{session}",{EDIT}}}"#).as_bytes())
        .unwrap()
        .session
}

fn linked(sb: &Sandbox) -> Engine {
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "link", "helper": "claude", "on": true }));
    e
}

fn full_of(e: &Engine) -> Option<Filling> {
    match &e.peek {
        Some(PeekKind::Agent(n)) => match n.kind {
            NoticeKind::Full(what) => Some(what),
            _ => None,
        },
        _ => None,
    }
}

fn context(e: &mut Engine, session: &str, percent: u64) {
    let context = Context { used: percent, size: 100 };
    let usage = Usage { sessions: vec![(id(session), context, clock::unix_now())], ..Usage::default() };
    e.on_app_event(AppEvent::AgentTurn(Helper::Claude, usage));
}

#[test]
fn nearly_full_is_told_once_also_after_a_restart() {
    let sb = Sandbox::new("full-once");
    let mut e = linked(&sb);
    step(&mut e, "a", EDIT, json!({}));
    context(&mut e, "a", 84);
    assert_eq!(full_of(&e), None);
    context(&mut e, "a", 90);
    assert_eq!(full_of(&e), Some(Filling::Context(90)));
    e.end_peek();
    context(&mut e, "a", 95);
    assert_eq!(full_of(&e), None, "einmal");
    drop(e);
    let mut e = sb.engine();
    step(&mut e, "a", EDIT, json!({}));
    step(&mut e, "b", EDIT, json!({}));
    e.end_peek();
    context(&mut e, "a", 96);
    assert_eq!(full_of(&e), None, "steht in data.json");
    context(&mut e, "b", 91);
    assert_eq!(full_of(&e), Some(Filling::Context(91)));
}

#[test]
fn with_the_switch_off_nothing_is_told_or_remembered() {
    let sb = Sandbox::new("full-off");
    let mut e = linked(&sb);
    step(&mut e, "a", EDIT, json!({}));
    e.command(&json!({ "cmd": "set", "settings": { "agents": { "full": false } } }));
    context(&mut e, "a", 90);
    assert_eq!(full_of(&e), None);
    assert_eq!(e.st.store.nearly, Default::default());
    e.command(&json!({ "cmd": "set", "settings": { "agents": { "full": true } } }));
    context(&mut e, "a", 90);
    assert_eq!(full_of(&e), Some(Filling::Context(90)));
}

#[test]
fn a_plan_limit_is_told_with_its_reset_and_opens_the_page() {
    let sb = Sandbox::new("full-limit");
    let mut e = linked(&sb);
    step(&mut e, "a", EDIT, chain(4711));
    let now = clock::unix_now();
    let limit = Limit { minutes: 300, used: 92.0, resets_at: now + 3600 };
    let usage = Usage { limits: vec![limit], limits_at: now, ..Usage::default() };
    e.on_app_event(AppEvent::AgentTurn(Helper::Claude, usage));
    assert_eq!(full_of(&e), Some(Filling::Limit));
    requests(&mut e);
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 20.0);
    run(&mut e, 101.0, 1.0);
    e.pointer_down(at);
    e.pointer_up(at);
    assert!(e.expanded && e.st.page == PageKind::Agents);
    assert!(!requests(&mut e).iter().any(|r| r["do"] == "agent_window"));
}

#[test]
fn an_answer_looks_at_the_end_of_its_transcript() {
    let sb = Sandbox::new("full-file");
    let dir = sb.dir.join("claude/projects/p");
    std::fs::create_dir_all(&dir).unwrap();
    let session = "c0ffee00-0000-4000-8000-000000000001";
    let mut e = linked(&sb);
    let t = notchi_core::usage::iso_secs("2026-01-01T00:00:00Z").unwrap();
    // Jetzt, in der Schreibweise der Protokolle.
    clock::set(100.0, (t + 60) as f64);
    let line = r#"{"type":"assistant","timestamp":"2026-01-01T00:00:30Z","message":{"id":"m","model":"claude-opus-5-6","usage":{"input_tokens":0,"cache_read_input_tokens":360000,"output_tokens":9}}}"#;
    std::fs::write(dir.join(format!("{session}.jsonl")), format!("{line}\n")).unwrap();
    step(&mut e, session, EDIT, json!({}));
    step(&mut e, session, STOP, json!({}));
    for _ in 0..100 {
        std::thread::sleep(std::time::Duration::from_millis(30));
        e.frame(101.0, (t + 61) as f64, 0.0);
        if full_of(&e).is_some() {
            break;
        }
    }
    assert_eq!(full_of(&e), Some(Filling::Context(90)));
}

/// Antwortet wie die App: von allen gefragten Sitzungen gibt es ein Ziel.
pub(super) fn open_doors(e: &mut Engine) -> Vec<Value> {
    let asked = requests(e);
    let ways = asked.iter().rev().find(|r| r["do"] == "agent_doors").expect("gefragt")["sessions"].clone();
    let all: Vec<&Value> = ways.as_array().unwrap().iter().map(|w| &w["session"]).collect();
    e.command(&json!({ "cmd": "doors", "sessions": all }));
    ways.as_array().unwrap().clone()
}

fn click(e: &mut Engine, at: notchi_core::geom::Point) {
    e.pointer_move(Some(at));
    e.pointer_down(at);
    e.pointer_up(at);
}

fn centre(e: &Engine, widget: WidgetId) -> Option<notchi_core::geom::Point> {
    e.hits.iter().find(|h| h.id == widget).map(|h| h.rect.center())
}

fn asked_window(e: &mut Engine) -> Option<Value> {
    requests(e).into_iter().find(|r| r["do"] == "agent_window")
}

#[test]
fn the_button_of_a_card_goes_to_that_session_of_two() {
    let sb = Sandbox::new("door-card");
    let mut e = always(&sb);
    e.command(&json!({ "cmd": "set", "settings": { "pages": { "agents": true } } }));
    step(&mut e, "a", EDIT, chain(4711));
    step(&mut e, "b", EDIT, chain(4712));
    e.command(&json!({ "cmd": "agents_page" }));
    run(&mut e, 101.0, 2.0);
    assert!(centre(&e, wid_n("agent.door", id("b"))).is_none(), "ohne Antwort kein Knopf");
    open_doors(&mut e);
    requests(&mut e);
    step(&mut e, "b", EDIT, chain(4712));
    assert!(!requests(&mut e).iter().any(|r| r["do"] == "agent_doors"), "derselbe Weg: nicht neu gefragt");
    run(&mut e, 103.0, 1.0);
    let at = centre(&e, wid_n("agent.door", id("b"))).expect("Knopf");
    requests(&mut e);
    click(&mut e, at);
    e.frame(104.1, 0.0, 0.0);
    let r = asked_window(&mut e).expect("Auftrag");
    assert_eq!((&r["chain"], &r["folder"], &r["fallback"]), (&chain(4712)["chain"], &json!("b"), &json!(false)));
    assert!(!e.expanded);
    // Auch in der Einzelansicht der Vorlage, hinter der Karte.
    e.command(&json!({ "cmd": "agents_page" }));
    e.seats.detail = Some(id("a"));
    run(&mut e, 106.0, 2.0);
    let at = centre(&e, wid_n("agent.door", Helper::Claude as u64)).expect("Knopf der Einzelansicht");
    requests(&mut e);
    click(&mut e, at);
    e.frame(108.1, 0.0, 0.0);
    assert_eq!(asked_window(&mut e).expect("Auftrag")["chain"], chain(4711)["chain"]);
}

#[test]
fn a_session_in_rex_goes_to_its_own_block() {
    let sb = Sandbox::new("door-rex");
    let mut e = always(&sb);
    let pane = |b: &str, pid: i32| json!({ "rex": { "block": b, "server": "unix:///tmp/rex.sock", "pids": [pid] } });
    step(&mut e, "a", EDIT, pane("block:0a", 11));
    step(&mut e, "b", EDIT, pane("block:0b", 12));
    open_doors(&mut e);
    for (session, block) in [("b", "block:0b"), ("a", "block:0a")] {
        requests(&mut e);
        e.go_to_session(id(session));
        assert_eq!(asked_window(&mut e).expect("Auftrag")["rex"]["block"], block);
    }
}

#[test]
fn a_working_figure_in_rex_opens_its_terminal_like_a_notice_does() {
    let sb = Sandbox::new("door-figure-rex");
    let mut e = always(&sb);
    e.command(&json!({ "cmd": "rex", "on": true }));
    step(&mut e, "a", EDIT, json!({ "rex": { "block": "block:0a", "server": "unix:///tmp/rex.sock", "pids": [11] } }));
    open_doors(&mut e);
    run(&mut e, 101.0, 2.0);
    requests(&mut e);
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 15.0);
    click(&mut e, at);
    let asked = requests(&mut e);
    assert!(e.expanded && asked.iter().any(|r| r["do"] == "terminal_open"));
    assert!(!asked.iter().any(|r| r["do"] == "agent_window"));
}

#[test]
fn without_a_known_way_there_is_no_door() {
    let sb = Sandbox::new("door-none");
    let mut e = always(&sb);
    step(&mut e, "a", EDIT, json!({}));
    assert!(!requests(&mut e).iter().any(|r| r["do"] == "agent_doors"));
    assert!(!e.has_door(id("a")));
    e.go_to_session(id("a"));
    assert!(asked_window(&mut e).is_none());
}

#[test]
fn the_conversation_of_the_app_is_named_beside_the_window() {
    let sb = Sandbox::new("door-talk");
    let mut e = always(&sb);
    let talk = "local_0a1b2c3d-0000-4000-8000-000000000001";
    step(&mut e, "a", EDIT, json!({ "talk": talk }));
    let ways = open_doors(&mut e);
    assert_eq!(ways[0]["link"], format!("claude://claude.ai/epitaxy/{talk}"));
    assert!(ways[0]["link_app"].is_null());
    let thread = "0199a213-81c0-7800-8aa1-bbab2a035a53";
    let json = format!(r#"{{"session_id":"{thread}",{EDIT}}}"#);
    e.command(&json!({ "cmd": "hook", "helper": "codex", "json": json, "chain": chain(9)["chain"] }));
    let ways = open_doors(&mut e);
    let codex = ways.iter().find(|w| w["link"].as_str().is_some_and(|l| l.starts_with("codex:"))).expect("Codex");
    assert_eq!(codex["link_app"], "com.openai.codex");
}

#[test]
fn a_click_on_a_working_figure_goes_to_its_session_and_elsewhere_stays_as_before() {
    let sb = Sandbox::new("door-figure");
    let mut e = always(&sb);
    step(&mut e, "a", EDIT, chain(4711));
    open_doors(&mut e);
    run(&mut e, 101.0, 2.0);
    let mid = e.surface_w / 2.0;
    requests(&mut e);
    // Neben der Figur: wie bisher, die Notch geht auf.
    click(&mut e, notchi_core::geom::Point::new(mid + 55.0, 15.0));
    assert!(asked_window(&mut e).is_none());
    assert!(e.expanded);
    e.close();
    e.pointer_move(None);
    run(&mut e, 103.0, 3.0);
    step(&mut e, "a", EDIT, chain(4711));
    run(&mut e, 106.0, 2.0);
    requests(&mut e);
    // Gehalten, länger als die Verzögerung beim Zeigen: sie bleibt zu.
    let held = notchi_core::geom::Point::new(mid, 15.0);
    e.pointer_move(Some(held));
    e.pointer_down(held);
    run(&mut e, 108.0, 2.0);
    assert!(!e.expanded);
    e.pointer_up(held);
    assert_eq!(asked_window(&mut e).expect("Auftrag")["chain"], chain(4711)["chain"]);
    assert!(!e.expanded);
}

#[test]
fn each_of_two_figures_leads_to_its_own_session() {
    let sb = Sandbox::new("door-crowd");
    let mut e = always(&sb);
    step(&mut e, "a", EDIT, chain(4711));
    step(&mut e, "b", EDIT, chain(4712));
    open_doors(&mut e);
    let mut t = 101.0;
    for (session, pid) in [("b", 4712), ("a", 4711)] {
        run(&mut e, t, 3.0);
        t += 3.0;
        let x = e.workers.iter().find(|w| w.2 == id(session)).expect("Figur").0;
        requests(&mut e);
        let at = notchi_core::geom::Point::new(e.surface_w / 2.0 + x, 15.0);
        click(&mut e, at);
        assert_eq!(asked_window(&mut e).expect("Auftrag")["chain"], chain(pid)["chain"]);
    }
}

#[test]
fn the_chosen_helper_goes_first_and_the_choice_can_change() {
    let sb = Sandbox::new("several");
    let mut e = always(&sb);
    e.command(&json!({ "cmd": "link", "helper": "claude", "on": true }));
    e.command(&json!({ "cmd": "several", "value": { "First": "Codex" } }));
    let codex = |e: &mut Engine, rest: &str| {
        let json = format!(r#"{{"session_id":"x","cwd":"/w/x",{rest}}}"#);
        e.command(&json!({ "cmd": "hook", "helper": "codex", "json": json }));
    };
    codex(&mut e, EDIT);
    step(&mut e, "a", EDIT, json!({}));
    let who = |e: &Engine| e.seats.of(e.leading.expect("einer")).unwrap().who;
    assert_eq!(who(&e), Who::Built(Helper::Codex));
    assert!(e.crowd.is_empty(), "nur eine Figur");
    codex(&mut e, STOP);
    assert_eq!(who(&e), Who::Built(Helper::Claude), "die anderen, wenn er nicht arbeitet");
    let choices: Value = serde_json::from_str::<Value>(&e.state_json()).unwrap()["several"].clone();
    let names: Vec<&str> = choices.as_array().unwrap().iter().filter_map(|c| c["name"].as_str()).collect();
    assert_eq!(names, ["Claude Code", "Codex"]);
    assert_eq!(choices.as_array().unwrap().iter().filter(|c| c["chosen"] == true).count(), 1);
    for value in [json!({ "FirstOwn": 7 }), json!({ "First": "Claude" }), json!("Together")] {
        e.command(&json!({ "cmd": "several", "value": value }));
        assert_eq!(serde_json::to_value(e.st.settings.agents.several).unwrap(), value);
    }
}

#[test]
fn a_calm_working_figure_waits_for_the_click_instead_of_opening() {
    let sb = Sandbox::new("door-calm");
    let mut e = always(&sb);
    assert!(!e.st.settings.antics().petted, "Ruhig ist die Vorgabe");
    step(&mut e, "a", EDIT, chain(4711));
    open_doors(&mut e);
    run(&mut e, 101.0, 2.0);
    requests(&mut e);
    // Von der Mitte aus: die Fläche wird beim Zeigen breiter.
    let off = |e: &Engine, dx: f32| notchi_core::geom::Point::new(e.surface_w / 2.0 + dx, 15.0);
    let mut t = 103.0;
    // Von unten auf die Figur, und von daneben auf sie.
    for beside in [false, true] {
        if beside {
            let first = off(&e, 70.0);
            assert!(e.worker_at(first).is_none(), "daneben ist nicht die Figur");
            e.pointer_move(Some(first));
            run(&mut e, t, 0.05);
            t += 0.05;
        }
        let at = off(&e, 0.0);
        e.pointer_move(Some(at));
        run(&mut e, t, 0.5);
        t += 0.5;
        assert!(!e.expanded, "sie ist vor dem Klick aufgeklappt (daneben: {beside})");
        let at = off(&e, 0.0);
        e.pointer_down(at);
        e.pointer_up(at);
        assert_eq!(asked_window(&mut e).expect("Auftrag")["chain"], chain(4711)["chain"]);
        e.pointer_move(None);
        run(&mut e, t, 3.0);
        t += 3.0;
    }
    // Wer nur zeigt: sie geht trotzdem auf.
    let at = off(&e, 0.0);
    e.pointer_move(Some(at));
    run(&mut e, t, 2.0);
    assert!(e.expanded);
}

#[test]
fn without_a_door_pointing_at_the_figure_opens_as_fast_as_before() {
    let sb = Sandbox::new("door-calm-none");
    let mut e = always(&sb);
    step(&mut e, "a", EDIT, json!({}));
    run(&mut e, 101.0, 2.0);
    e.pointer_move(Some(notchi_core::geom::Point::new(e.surface_w / 2.0, 15.0)));
    run(&mut e, 103.0, 0.5);
    assert!(e.expanded);
}

#[test]
fn an_own_tool_with_its_own_figure_that_goes_first_leads_to_its_window() {
    let sb = Sandbox::new("door-own");
    let mut e = always(&sb);
    e.command(&json!({ "cmd": "add_custom", "name": "Backup" }));
    let tool = e.st.settings.custom_helpers[0].id.clone();
    e.st.settings.custom_helpers[0].mascot = Some(notchi_core::settings::AgentMascot { on: true, ..Default::default() });
    let Who::Own(key) = Who::of(&tool) else { panic!("eigenes Werkzeug") };
    e.command(&json!({ "cmd": "several", "value": { "FirstOwn": key } }));
    let signal = notchi_core::agent::Signal::from_event(&tool, "working", None, "/x/demo").unwrap();
    let from = crate::helper::Origin { chain: vec![crate::proc::Proc { pid: 4711, start: 5 }], ..Default::default() };
    e.on_agent(&signal, &from);
    open_doors(&mut e);
    run(&mut e, 101.0, 2.0);
    requests(&mut e);
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 15.0);
    click(&mut e, at);
    assert_eq!(asked_window(&mut e).expect("Auftrag")["chain"], chain(4711)["chain"]);
}

#[test]
fn a_chosen_tool_that_was_deleted_shows_the_first_choice() {
    let sb = Sandbox::new("several-gone");
    let mut e = sb.engine();
    e.command(&json!({ "cmd": "several", "value": { "FirstOwn": 7 } }));
    let state: Value = serde_json::from_str(&e.state_json()).unwrap();
    let chosen: Vec<&Value> = state["several"].as_array().unwrap().iter().filter(|c| c["chosen"] == true).collect();
    assert_eq!(chosen.len(), 1);
    assert_eq!(chosen[0]["value"], "Together");
}

#[test]
fn the_shell_of_a_hook_is_not_saved_so_the_next_step_writes_nothing() {
    let sb = Sandbox::new("door-saved");
    let mut e = always(&sb);
    // Ein laufendes Programm, damit die Sitzung gespeichert wird.
    let me = crate::proc::Proc::of(std::process::id() as i32).unwrap();
    let hooked = |shell: i32| json!({ "proc": me, "chain": [{ "pid": shell, "start": 7 }, me, { "pid": 4000, "start": 5 }] });
    let path = sb.dir.join("sessions.json");
    step(&mut e, "a", EDIT, hooked(9001));
    let first = std::fs::read_to_string(&path).unwrap();
    step(&mut e, "a", EDIT, hooked(9002));
    assert_eq!(std::fs::read_to_string(&path).unwrap(), first);
    drop(e);
    let e = sb.engine();
    assert_eq!(e.seats.of(id("a")).unwrap().chain, [me, crate::proc::Proc { pid: 4000, start: 5 }]);
}

/// Der Zeiger kommt auf die arbeitende Figur mit Ziel; während die Notch noch
/// wartet, geschieht `then`, und er bleibt liegen.
fn lying_on_the_figure(name: &str, then: impl FnOnce(&mut Engine, &mut super::tests::Program)) -> bool {
    let sb = Sandbox::new(name);
    let mut program = super::tests::Program::new();
    let mut e = always(&sb);
    e.command(&json!({ "cmd": "set", "settings": { "agents": { "done": false } } }));
    step(&mut e, "a", EDIT, json!({ "proc": program.proc(), "chain": chain(4711)["chain"] }));
    open_doors(&mut e);
    run(&mut e, 101.0, 2.0);
    let at = notchi_core::geom::Point::new(e.surface_w / 2.0, 15.0);
    e.pointer_move(Some(at));
    assert!(e.worker_at(at).is_some(), "auf der Figur mit Ziel");
    run(&mut e, 103.0, 0.3);
    assert!(!e.expanded, "sie wartet");
    then(&mut e, &mut program);
    run(&mut e, 103.3, 4.0);
    e.expanded
}

#[test]
fn it_still_opens_when_the_work_stops_under_the_lying_pointer() {
    assert!(lying_on_the_figure("wait-stop", |e, _| step(e, "a", STOP, json!({}))));
}

#[test]
fn it_still_opens_when_the_session_ends_under_the_lying_pointer() {
    let end = r#""hook_event_name":"SessionEnd","reason":"prompt_input_exit""#;
    assert!(lying_on_the_figure("wait-end", |e, _| step(e, "a", end, json!({}))));
}

#[test]
fn it_still_opens_when_the_program_is_gone_under_the_lying_pointer() {
    assert!(lying_on_the_figure("wait-gone", |e, p| {
        let pid = p.proc().pid;
        p.quit();
        e.program_ended(pid);
    }));
}

#[test]
fn it_still_opens_when_another_session_takes_over_under_the_lying_pointer() {
    assert!(lying_on_the_figure("wait-other", |e, _| {
        e.command(&json!({ "cmd": "several", "value": "Latest" }));
        step(e, "b", EDIT, chain(4712));
        step(e, "a", STOP, json!({}));
    }));
}

#[test]
fn it_still_opens_when_the_figures_are_switched_off_under_the_lying_pointer() {
    for (name, off) in [("wait-off", json!({ "mascot": false })), ("wait-never", json!({ "agents": { "show": "Never" } }))] {
        assert!(lying_on_the_figure(name, |e, _| e.command(&json!({ "cmd": "set", "settings": off }))), "{name}");
    }
}

/// Nach einer Meldung zählt der Zeiger wie in der Vorlage erst wieder, wenn er
/// sich bewegt.
#[test]
fn after_a_notice_came_and_went_it_opens_with_the_next_move() {
    assert!(lying_on_the_figure("wait-peek", |e, _| {
        e.command(&json!({ "cmd": "set", "settings": { "agents": { "done": true } } }));
        step(e, "a", STOP, json!({}));
        assert!(e.peek.is_some(), "Meldung");
        e.end_peek();
        e.pointer_move(Some(notchi_core::geom::Point::new(e.surface_w / 2.0 + 3.0, 15.0)));
    }));
}
