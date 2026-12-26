//! Die Hooks der KI-Helfer in ihren Dateien, für macOS. Was geschrieben wird,
//! entscheidet `notchi_core::agent_hooks`; hier stehen nur die Pfade, die
//! Befehlsformen für `sh` und das sichere Schreiben. Vorlage:
//! `upstream/app/src/agent_link.rs`.

use notchi_core::agent::NoticeKind;
use notchi_core::agent_hooks::{is_blank, linked_exe, outdated, rewrite, Helper, Links};
use serde_json::Value;
use std::path::{Path, PathBuf};

fn env_path(var: &str) -> Option<PathBuf> {
    std::env::var_os(var).filter(|d| !d.is_empty()).map(PathBuf::from)
}

/// Brimsys eigener Ordner; `BRIMSY_HOME` ersetzt ihn (Tests).
pub fn data_dir() -> PathBuf {
    env_path("BRIMSY_HOME").unwrap_or_else(|| user_home().join("Library/Application Support/Brimsy"))
}

fn user_home() -> PathBuf {
    env_path("HOME").unwrap_or_else(|| PathBuf::from("/nonexistent"))
}

/// Wo die Ordner der Helfer liegen. Mit `BRIMSY_HOME` ein Ersatz-Benutzerordner,
/// damit ein Test nie an echte Einstellungen kommt.
pub fn home() -> PathBuf {
    env_path("BRIMSY_HOME").map_or_else(user_home, |h| h.join("home"))
}

/// Der Ordner eines Helfers, wenn es ihn auf diesem Mac gibt.
pub fn folder(h: Helper) -> Option<PathBuf> {
    let (var, usual) = h.folder();
    // Hermes: der Pfad im Kern ist der von Windows.
    let usual = if h == Helper::Hermes { ".hermes" } else { usual };
    var.and_then(env_path).or_else(|| Some(home().join(usual))).filter(|d| d.is_dir())
}

/// `'…'` für `sh`.
fn sh_quote(s: &str) -> String {
    format!("'{}'", s.replace('\'', "'\\''"))
}

/// Der Programmpfad aus `'…' --helper <id>` (sh), wenn es unser Programm ist.
fn exe_of_sh(line: &str, h: Helper) -> Option<String> {
    let quoted = line.strip_suffix(h.id())?.strip_suffix(" --helper ")?;
    let exe = quoted.strip_prefix('\'')?.strip_suffix('\'')?.replace("'\\''", "'");
    ours(&exe).then_some(exe)
}

/// Der Programmpfad aus `& '…' --helper <id>` (PowerShell, die Form des Kerns).
fn exe_of_ps(line: &str, h: Helper) -> Option<String> {
    let quoted = line.strip_suffix(h.id())?.strip_suffix(" --helper ")?.strip_prefix("& ")?;
    let exe = quoted.strip_prefix('\'')?.strip_suffix('\'')?.replace("''", "'");
    ours(&exe).then_some(exe)
}

fn ours(exe: &str) -> bool {
    Path::new(exe).file_name().is_some_and(|n| n == "Brimsy")
}

fn strings(v: &Value, key: &str, out: &mut Vec<String>) {
    match v {
        Value::Object(o) => {
            if let Some(Value::String(s)) = o.get(key) {
                out.push(s.clone());
            }
            o.values().for_each(|v| strings(v, key, out));
        }
        Value::Array(a) => a.iter().for_each(|v| strings(v, key, out)),
        _ => {}
    }
}

/// Ersetzt den Wert `old` (und davor den Schlüssel `from` durch `to`) im Text,
/// ohne etwas anderes anzurühren.
fn swap(text: &mut String, from: &str, to: &str, old: &str, new: &str) {
    let (old, new) = (Value::from(old).to_string(), Value::from(new).to_string());
    let (from, to) = (Value::from(from).to_string(), Value::from(to).to_string());
    let mut at = 0;
    while let Some(i) = text[at..].find(&old).map(|i| i + at) {
        text.replace_range(i..i + old.len(), &new);
        at = i + new.len();
        if from != to {
            if let Some(k) = text[..i].rfind(&from) {
                if text[k + from.len()..i].trim() == ":" {
                    text.replace_range(k..k + from.len(), &to);
                    at = at + to.len() - from.len();
                }
            }
        }
    }
}

/// Cursor und Copilot bekommen im Kern PowerShell-Befehle. `mac`: in die
/// `sh`-Form, sonst zurück, damit der Kern seine Einträge wiedererkennt.
fn translate(h: Helper, text: &str, mac: bool) -> String {
    let (core_key, mac_key) = match h {
        Helper::Cursor => ("command", "command"),
        Helper::Copilot => ("powershell", "bash"),
        _ => return text.to_string(),
    };
    let (from, to) = if mac { (core_key, mac_key) } else { (mac_key, core_key) };
    let Ok(v) = serde_json::from_str::<Value>(text.trim_start_matches('\u{feff}')) else {
        return text.to_string();
    };
    let mut lines = Vec::new();
    strings(&v, from, &mut lines);
    lines.sort();
    lines.dedup();
    let mut out = text.to_string();
    for line in lines {
        let new = if mac {
            exe_of_ps(&line, h).map(|e| format!("{} --helper {}", sh_quote(&e), h.id()))
        } else {
            exe_of_sh(&line, h).map(|e| format!("& '{}' --helper {}", e.replace('\'', "''"), h.id()))
        };
        if let Some(new) = new {
            swap(&mut out, from, to, &line, &new);
        }
    }
    out
}

/// Der Programmpfad, mit dem `h` laut `text` verbunden ist.
pub fn linked(h: Helper, text: &str) -> Option<String> {
    linked_exe(h, &translate(h, text, false))
}

/// Die Datei mit oder ohne Brimsys Einträge; `None`, wenn sie unlesbar ist.
pub fn rewritten(h: Helper, text: &str, exe: Option<&str>) -> Option<String> {
    let new = rewrite(h, &translate(h, text, false), exe)?;
    Some(translate(h, &new, true))
}

/// Die Hook-Datei und ihr Inhalt (leer, wenn es sie noch nicht gibt).
fn current(h: Helper) -> Option<(PathBuf, String)> {
    let path = folder(h)?.join(h.file());
    match std::fs::read_to_string(&path) {
        Ok(text) => Some((path, text)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Some((path, String::new())),
        Err(_) => None,
    }
}

pub fn is_linked(h: Helper) -> bool {
    current(h).is_some_and(|(_, text)| linked(h, &text).is_some())
}

/// Ob zwei Fassungen dasselbe sagen (Leerraum egal).
fn same(a: &str, b: &str) -> bool {
    let value = |s: &str| serde_json::from_str::<Value>(s.trim_start_matches('\u{feff}')).ok();
    match (value(a), value(b)) {
        (Some(a), Some(b)) => a == b,
        _ => a.trim() == b.trim(),
    }
}

/// Die Fassung von vor dem Verbinden, in Brimsys eigenem Ordner.
fn last_backup(h: Helper) -> PathBuf {
    data_dir().join("backup").join(h.id())
}

/// Die Rechte von `real`; für eine neue Datei nur der Besitzer.
fn mode_of(real: &Path) -> u32 {
    use std::os::unix::fs::PermissionsExt;
    std::fs::metadata(real).map_or(0o600, |m| m.permissions().mode() & 0o7777)
}

/// Schreibt `path` neu, mit `mode` von Anfang an: die Datei ist auch während
/// des Schreibens nie weiter lesbar als das Original.
fn write_private(path: &Path, new: &str, mode: u32) -> std::io::Result<()> {
    use std::io::Write;
    use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
    match std::fs::remove_file(path) {
        Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(e),
        _ => {}
    }
    let mut file = std::fs::OpenOptions::new().write(true).create_new(true).mode(mode).open(path)?;
    // Die umask kann beim Anlegen Rechte weggenommen haben.
    file.set_permissions(std::fs::Permissions::from_mode(mode))?;
    file.write_all(new.as_bytes())
}

/// Ersetzt `real`, wenn dort noch `before` steht (leer: es gibt sie noch
/// nicht); `new` `None` entfernt sie. `false`: seit dem Lesen geändert.
fn replace(real: &Path, before: &str, new: Option<&str>) -> std::io::Result<bool> {
    let unchanged = || match std::fs::read_to_string(real) {
        Ok(now) => Ok(now == before),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(before.is_empty()),
        Err(e) => Err(e),
    };
    let Some(new) = new else {
        return Ok(unchanged()? && std::fs::remove_file(real).map(|_| true)?);
    };
    let name = real.file_name().unwrap_or_default().to_string_lossy();
    let tmp = real.with_file_name(format!(".{name}.brimsy.tmp"));
    let done = real
        .parent()
        .map_or(Ok(()), std::fs::create_dir_all)
        .and_then(|_| write_private(&tmp, new, mode_of(real)))
        .and_then(|_| {
            // Unmittelbar vor dem Umbenennen nachsehen.
            if !unchanged()? {
                std::fs::remove_file(&tmp)?;
                return Ok(false);
            }
            std::fs::rename(&tmp, real).map(|_| true)
        });
    done.inspect_err(|_| {
        let _ = std::fs::remove_file(&tmp);
    })
}

/// Verbindet oder trennt einen Helfer. `exe` ist Brimsys eigenes Programm.
pub fn change(h: Helper, on: bool, exe: &str) -> Result<(), NoticeKind> {
    // Ändert jemand die Datei dazwischen, wird sie neu gelesen.
    for _ in 0..3 {
        if change_once(h, on, exe)? {
            return Ok(());
        }
    }
    Err(NoticeKind::Unreadable)
}

fn change_once(h: Helper, on: bool, exe: &str) -> Result<bool, NoticeKind> {
    if folder(h).is_none() {
        return if on { Err(NoticeKind::NotFound) } else { Ok(true) };
    }
    let (path, text) = current(h).ok_or(NoticeKind::Unreadable)?;
    if on && h == Helper::Hermes && text.trim().is_empty() {
        return Err(NoticeKind::NotFound);
    }
    let was = linked(h, &text).is_some();
    if !on && !was {
        return Ok(true);
    }
    let new = rewritten(h, &text, on.then_some(exe)).ok_or(NoticeKind::Unreadable)?;
    // Ein symbolischer Link bleibt ein Link.
    let real = std::fs::canonicalize(&path).unwrap_or_else(|_| path.clone());
    let failed = |_| NoticeKind::Unreadable;
    let backup = last_backup(h);
    if on && !was {
        let existed = path.exists();
        std::fs::create_dir_all(backup.parent().unwrap_or(Path::new("."))).map_err(failed)?;
        let mode = mode_of(&real);
        write_private(&backup, &format!("{}{text}", if existed { '+' } else { '-' }), mode).map_err(failed)?;
        // Daneben die allererste Fassung, wie im Original.
        let stem = real.file_stem().unwrap_or_default().to_string_lossy();
        let kind = real.extension().unwrap_or_default().to_string_lossy();
        let keep = real.with_file_name(format!("{stem}.before-brimsy.{kind}"));
        if !is_blank(&text) && h != Helper::Copilot && !keep.exists() {
            write_private(&keep, &text, mode).map_err(failed)?;
        }
    }
    let saved = if on {
        replace(&real, &text, Some(&new))
    } else {
        let before = std::fs::read_to_string(&backup).ok().filter(|b| !b.is_empty());
        let before = before.as_ref().map(|b| (b.starts_with('+'), &b[1..]));
        match before {
            // Seither nichts Fremdes geändert: genau wie vorher.
            Some((true, old)) if same(old, &new) || (is_blank(old) && is_blank(&new)) => replace(&real, &text, Some(old)),
            Some((false, _)) if is_blank(&new) => replace(&real, &text, None),
            _ if h != Helper::Claude && is_blank(&new) => replace(&real, &text, None),
            _ => replace(&real, &text, Some(&new)),
        }
    };
    saved.map_err(failed)
}

/// Verbunden, aber mit einem Brimsy, das es nicht mehr gibt, oder mit weniger
/// Ereignissen als heute: nachziehen.
pub fn heal(h: Helper, exe: &str) {
    let Some((_, text)) = current(h) else { return };
    let Some(old) = linked(h, &text) else { return };
    if !Path::new(&old).is_file() || (old == exe && outdated(h, &translate(h, &text, false))) {
        let _ = change(h, true, exe);
    }
}

/// Was da ist und was verbunden ist.
pub fn look() -> (Links, Links) {
    let (mut found, mut linked) = (Links::default(), Links::default());
    for h in Helper::ALL {
        *found.at(h) = folder(h).is_some();
        *linked.at(h) = is_linked(h);
    }
    (found, linked)
}

#[cfg(test)]
mod tests {
    use super::*;

    const EXE: &str = "/Applications/Brimsy Test's/Brimsy.app/Contents/MacOS/Brimsy";

    #[test]
    fn cursor_and_copilot_get_sh_commands_and_are_recognised() {
        for h in [Helper::Cursor, Helper::Copilot] {
            let on = rewritten(h, "", Some(EXE)).unwrap();
            assert!(!on.contains("powershell") && !on.contains("& "), "{on}");
            serde_json::from_str::<Value>(&on).unwrap();
            assert_eq!(linked(h, &on).as_deref(), Some(EXE), "{on}");
            let off = rewritten(h, &on, None).unwrap();
            assert!(is_blank(&off), "{off}");
        }
        let copilot = rewritten(Helper::Copilot, "", Some(EXE)).unwrap();
        assert!(copilot.contains(r#""bash":"#));
    }

    #[test]
    fn foreign_entries_survive_word_for_word() {
        let other = r#"{ "type": "command",   "command": "/usr/local/bin/island --hook" }"#;
        let text = format!("{{\n  \"model\": \"x\",\n  \"hooks\": {{\n    \"Stop\": [\n      {{ \"hooks\": [ {other} ] }}\n    ]\n  }}\n}}\n");
        let on = rewritten(Helper::Claude, &text, Some(EXE)).unwrap();
        assert!(on.contains(other) && on.contains("\"async\":true"), "{on}");
        let off = rewritten(Helper::Claude, &on, None).unwrap();
        assert!(off.contains(other) && same(&off, &text), "{off}");
        assert_eq!(rewritten(Helper::Claude, "{ kaputt", Some(EXE)), None);
    }

    #[test]
    fn copies_are_never_wider_than_the_original_and_a_changed_file_is_not_replaced() {
        use std::os::unix::fs::PermissionsExt;
        let dir = std::env::temp_dir().join(format!("brimsy-link-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let real = dir.join("settings.json");
        write_private(&real, "alt", 0o600).unwrap();
        assert_eq!(mode_of(&real), 0o600);
        let keep = dir.join("settings.before-brimsy.json");
        // Eine zu weite ältere Kopie wird ersetzt.
        std::fs::write(&keep, "x").unwrap();
        std::fs::set_permissions(&keep, std::fs::Permissions::from_mode(0o644)).unwrap();
        write_private(&keep, "alt", mode_of(&real)).unwrap();
        assert_eq!(mode_of(&keep), 0o600);

        assert!(!replace(&real, "anders", Some("neu")).unwrap());
        assert_eq!(std::fs::read_to_string(&real).unwrap(), "alt");
        assert!(!replace(&real, "anders", None).unwrap() && real.exists());
        assert!(!dir.join(".settings.json.brimsy.tmp").exists());
        assert!(replace(&real, "alt", Some("neu")).unwrap());
        assert_eq!(std::fs::read_to_string(&real).unwrap(), "neu");
        assert_eq!(mode_of(&real), 0o600);
        std::fs::remove_dir_all(&dir).unwrap();
    }
}
