//! Was die Seiten verlangen (`upstream/app/src/commands.rs`), wie in
//! `run_commands` des Originals. Mac-Dienste gehen als Auftrag an Swift.

use super::Engine;
use crate::clock;
use crate::commands::{ClipCmd, Command, MediaCmd, PomodoroCmd, ShelfCmd, TodoCmd};
use crate::image_text::Reading;
use crate::pages::shelf::ZipEnd;
use crate::pages::PageKind;
use crate::services::agent_usage;
use crate::services::lyrics::LyricsService;
use crate::state::{LyricsStatus, PeekKind};
use notchi_core::datetime::{Date, LocalDateTime};
use notchi_core::panels::{Do, Kind};
use notchi_core::timeline::Timeline;
use notchi_core::todo::Todo;
use serde_json::json;

/// Wie `settle` in `app.rs`: eine verschobene Aufgabe meldet sich wieder.
fn settle(todo: &mut Todo, id: u64, now: &LocalDateTime) -> bool {
    if let Some(at) = todo.due_alerts(now).into_iter().find(|(i, _)| *i == id).map(|(_, at)| at) {
        todo.mark_alerted(id, at);
    }
    true
}

impl Engine {
    pub(super) fn run_commands(&mut self) {
        for c in std::mem::take(&mut self.st.cmds) {
            self.run_command(c);
        }
        self.take_copy();
    }

    fn run_command(&mut self, c: Command) {
        match c {
            Command::SaveSettings => self.save(),
            Command::PressMic => self.press_mic(),
            Command::SaveStore => self.save_store(),
            Command::Clip(c) => self.clip_cmd(c),
            Command::Snip(c) => self.snip_cmd(c),
            Command::Todo(c) => self.todo_cmd(c),
            Command::Shelf(c) => self.shelf_cmd(c),
            Command::SetPage(p) => {
                self.set_page(p);
                self.request_lyrics();
            }
            Command::Drink => self.drink(),
            Command::SetWaterReminders(on) => {
                if !on {
                    self.water_queue.clear();
                    if self.peek == Some(PeekKind::Water) {
                        self.peek = None;
                        self.release_pointer();
                    }
                }
                self.st.settings.water.reminders = on;
                self.save();
            }
            Command::SetDnd(on) => self.set_dnd(on),
            Command::Pomodoro(c) => {
                self.forget_pomodoro_end();
                let wall = clock::wall();
                let p = &mut self.st.pomodoro;
                match c {
                    PomodoroCmd::Toggle => p.toggle(wall),
                    PomodoroCmd::Reset => p.reset(),
                    PomodoroCmd::SetPhase(phase) => p.set_phase(phase),
                    PomodoroCmd::SkipBreak => p.skip_break(wall),
                }
            }
            Command::Clock(c) => self.clock_cmd(c),
            Command::Media(cmd) => self.media_cmd(cmd),
            // In den Pixeln, in denen es gezeichnet wird; den Rand nimmt `put_image`.
            Command::AppIcon(key, px) => {
                let app = key.strip_prefix(notchi_core::shell_app::APPS_FOLDER).unwrap_or(&key).to_string();
                self.request(json!({ "do": "app_icon", "key": key, "app": app, "px": px }));
            }
            Command::ShowMediaWindow => {
                if let Some(app) = self.st.media.as_ref().map(|m| m.app_id.clone()) {
                    self.collapse();
                    self.request(json!({ "do": "show_app", "app": app }));
                }
            }
            Command::SetVolume(level) => {
                let level = level.clamp(0.0, 1.0);
                self.st.volume.level = level;
                self.request(json!({ "do": "volume", "level": level }));
            }
            Command::SetMute(muted) => {
                self.st.volume.muted = muted;
                self.request(json!({ "do": "mute", "on": muted }));
            }
            Command::ToggleLyricsMode => {
                self.st.settings.lyrics_mode = !self.st.settings.lyrics_mode;
                self.save();
                self.request_lyrics();
            }
            Command::GoToAgent(_, session) => {
                if let Some(s) = session {
                    self.go_to_session(s);
                }
            }
            Command::WantUsage => {
                self.look_at_doors(true);
                self.read_contexts();
                let links = self.st.settings.agent_links;
                let who: Vec<_> = agent_usage::READABLE.into_iter().filter(|h| links.get(*h)).collect();
                if !who.is_empty() {
                    let limits = self.st.settings.claude_limits && self.st.settings.agent_page.limits;
                    let t = &self.st.local;
                    let today = i64::from(t.hour) * 3600 + i64::from(t.minute) * 60 + i64::from(t.second);
                    agent_usage::ask(who, limits, clock::unix_now() - today, self.sink());
                }
            }
            Command::OpenSettings => {
                self.collapse();
                self.open_settings = 1;
                self.tour_in_settings();
            }
            Command::Tour(c) => self.tour_cmd(c),
            Command::OpenAgentSettings => {
                self.collapse();
                self.open_settings = 2;
            }
            Command::OpenNews => {
                self.collapse();
                self.open_settings = 3;
            }
            Command::InstallUpdate => self.update_install(true),
            Command::DismissPeek => self.end_peek(),
            Command::RefreshDevices => self.request(json!({ "do": "devices" })),
            Command::OpenPanel(p) => {
                // Von den Feldern des Originals gibt es den Kalender.
                if p.own() == Some(Kind::Calendar) {
                    self.toggle_calendar();
                }
            }
            Command::ClosePanel => self.st.panel = None,
            Command::Panel(what) => {
                self.st.panels.expect(&what, clock::mono());
                if let Do::Days(from, to, day) = what {
                    self.appointments.days = Some((from, to, day));
                    self.request(json!({ "do": "agenda", "from": from, "to": to }));
                }
            }
            Command::OpenCalendar(day) => self.open_calendar_at(day),
            Command::OpenPlanner(task) => self.open_planner(task),
            Command::PlanDay(day) => {
                self.open_planner(None);
                self.st.ui.planner.select(day);
            }
            Command::ClosePlanner => {
                self.planner_open = false;
                self.set_page(PageKind::Todo);
            }
            Command::ShutNotch => self.collapse(),
            Command::AnswerAutostart(on) => self.answer_autostart(on),
            Command::Quit => {}
            // Teile der Windows-Taskleiste, die der Mac selbst hat.
            _ => {}
        }
    }

    pub(super) fn toggle_calendar(&mut self) {
        if self.terminal_focused() {
            return;
        }
        self.st.panel = match self.st.panel {
            Some(_) => None,
            None => Some(Kind::Calendar),
        };
        if self.st.panel.is_some() {
            self.show_calendar_day(Date::of(&self.st.local));
        }
    }

    pub(super) fn open_planner(&mut self, task: Option<u64>) {
        if self.terminal_focused() {
            return;
        }
        if !self.expanded {
            self.expand();
        }
        if !self.expanded {
            return;
        }
        self.st.panel = None;
        self.planner_open = true;
        let today = Date::of(&self.st.local);
        let mut ui = crate::pages::planner::PlannerUi::open_at(today, task.and_then(|id| self.st.store.todo.task(id)));
        ui.day_buf = std::mem::take(&mut self.st.ui.planner.day_buf);
        ui.nodate_buf = std::mem::take(&mut self.st.ui.planner.nodate_buf);
        self.st.ui.planner = ui;
    }

    fn media_cmd(&mut self, cmd: MediaCmd) {
        if cmd == MediaCmd::NextPlayer {
            return self.next_player();
        }
        // Der Knopf ändert sich sofort; die Meldung des Players bestätigt.
        let now = self.st.now;
        match (cmd, self.st.media.as_mut()) {
            (MediaCmd::PlayPause, Some(m)) => {
                let pos = m.timeline.position_at(now);
                m.timeline = Timeline { position_s: pos, sampled_at: now, playing: !m.timeline.playing, ..m.timeline };
            }
            (MediaCmd::Seek(s), Some(m)) => {
                m.timeline = Timeline { position_s: s.max(0.0), sampled_at: now, ..m.timeline };
            }
            _ => {}
        }
        let (name, s) = match cmd {
            MediaCmd::PlayPause => ("playpause", 0.0),
            MediaCmd::Next => ("next", 0.0),
            MediaCmd::Prev => ("prev", 0.0),
            MediaCmd::Seek(s) => ("seek", s.max(0.0)),
            // Oben erledigt: kein Befehl an einen Player.
            MediaCmd::NextPlayer => return,
        };
        let mut request = json!({ "do": "media", "cmd": name, "s": s });
        // Bei mehreren Playern gilt der Befehl dem gezeigten.
        if let Some(pid) = self.players.target() {
            request["pid"] = json!(pid);
        }
        self.request(request);
    }

    /// Songtexte nur, wenn sie zu sehen sein können (Seite offen, Textmodus).
    pub(super) fn request_lyrics(&mut self) {
        if !self.expanded || !self.st.settings.pages.music || !self.st.settings.lyrics_mode || self.st.page != PageKind::Music {
            return;
        }
        let Some(m) = self.st.media.clone().filter(|m| !m.title.trim().is_empty()) else {
            return;
        };
        if self.st.lyrics.track_key == m.track_key && self.st.lyrics.status != LyricsStatus::Idle {
            return;
        }
        self.st.lyrics.track_key = m.track_key.clone();
        let duration = m.timeline.has_duration().then_some(m.timeline.duration_s);
        if m.untitled || !notchi_core::lyrics_lookup::worth_lookup(&m.title, &m.artist, duration) {
            self.st.lyrics.status = LyricsStatus::NotFound;
            return;
        }
        if self.lyrics.is_none() {
            self.lyrics = LyricsService::start(self.sink()).ok();
        }
        self.st.lyrics.status = match &self.lyrics {
            Some(l) => {
                l.set_online(self.st.settings.lyrics_online);
                l.request(&m);
                LyricsStatus::Loading
            }
            None => LyricsStatus::NotFound,
        };
    }

    pub(super) fn todo_cmd(&mut self, c: TodoCmd) {
        let now = clock::local_now();
        let snooze_min = i64::from(self.st.settings.todo.snooze_min);
        let mut peek_done = None;
        // Der Tag der eben erledigten Aufgabe.
        let mut checked = None;
        let todo = &mut self.st.store.todo;
        let changed = match c {
            TodoCmd::Add { title, date } => todo.add(&title, date, now).is_some(),
            TodoCmd::Check(id) => {
                peek_done = Some(id);
                checked = todo.task(id).map(|t| t.date);
                todo.check(id, now)
            }
            TodoCmd::Snooze(id) => {
                peek_done = Some(id);
                todo.snooze_for(id, &now, snooze_min)
            }
            TodoCmd::SetTitle(id, s) => todo.set_title(id, &s),
            TodoCmd::Uncheck(id, day) => todo.uncheck(id, day) && settle(todo, id, &now),
            TodoCmd::SetDate(id, d) => todo.set_date(id, d) && settle(todo, id, &now),
            TodoCmd::SetTime(id, t) => todo.set_time(id, t) && settle(todo, id, &now),
            TodoCmd::SetRepeat(id, r) => todo.set_repeat(id, r, Date::of(&now)) && settle(todo, id, &now),
            TodoCmd::SetNote(id, s) => todo.set_note(id, &s),
            TodoCmd::SetList(id, list) => todo.set_list(id, list),
            TodoCmd::Delete(id) => todo.delete(id),
            TodoCmd::AddList { for_task, name } => {
                let color = todo.next_free_color();
                match todo.add_list(&name, color) {
                    Some(list) => {
                        todo.set_list(for_task, list);
                        let p = &mut self.st.ui.planner;
                        p.list_edit = Some(list);
                        p.list_name_buf = name;
                        p.menu = None;
                        true
                    }
                    None => false,
                }
            }
            TodoCmd::RenameList(list, name) => todo.rename_list(list, &name),
            TodoCmd::RecolorList(list, color) => todo.recolor_list(list, color),
            TodoCmd::DeleteList(list) => todo.delete_list(list),
        };
        if !changed {
            return;
        }
        self.save_store();
        if let Some(id) = peek_done.filter(|id| self.peek == Some(PeekKind::Task(*id))) {
            self.task_alerts.remove(id);
            self.task_told(id, checked.is_some());
        }
        if checked.is_some_and(|due| self.st.store.todo.day_is_done(due, Date::of(&now))) {
            self.offer_visit(None, notchi_core::visit::Moment::AllDone);
        }
    }

    /// Die Antwort auf die Meldung einer Aufgabe: die Figur feiert oder gähnt
    /// und geht; ohne Figur ist die Meldung sofort weg (`task_told`).
    fn task_told(&mut self, id: u64, done: bool) {
        let title = self.st.store.todo.task(id).map(|t| t.title.clone()).unwrap_or_default();
        let told = PeekKind::TaskTold { title, done };
        let play = crate::acting::of_peek(&told, &self.st.power);
        if self.input.calm || !play.is_some_and(|p| p.comes(&self.st.settings)) {
            return self.end_peek();
        }
        self.dismiss_peek();
        self.show_peek(told, false);
    }

    /// Die Ablage kennt nur Pfade: nichts hier rührt eine Datei an.
    fn shelf_cmd(&mut self, c: ShelfCmd) {
        let shelf = &mut self.st.store.shelf;
        match c {
            ShelfCmd::Remove(ids) => {
                if shelf.remove(&ids) > 0 {
                    self.save_store();
                }
            }
            ShelfCmd::Clear => {
                if shelf.clear() > 0 {
                    self.save_store();
                }
            }
            ShelfCmd::Open(id) => {
                if let Some(path) = shelf.get(id).map(|i| i.path.clone()) {
                    self.request(json!({ "do": "open", "path": path }));
                }
            }
            ShelfCmd::WantThumbs(paths) => self.want_thumbs(paths),
            ShelfCmd::ShowInFolder(ids) => {
                let paths = self.shelf_paths(&ids);
                if !paths.is_empty() {
                    self.collapse();
                    self.request(json!({ "do": "reveal", "paths": paths }));
                }
            }
            ShelfCmd::CopyPaths(ids) => {
                let paths = self.shelf_paths(&ids);
                if !paths.is_empty() {
                    self.request(json!({ "do": "copy_text", "text": paths.join("\n") }));
                    self.st.ui.shelf.copied(clock::mono());
                }
            }
            // Eins nach dem anderen: der Knopf wartet auf das laufende.
            ShelfCmd::Zip(ids) => {
                let paths = self.shelf_paths(&ids);
                if !paths.is_empty() && self.st.ui.shelf.zip_started() {
                    let many = notchi_core::t!("Comprimido", "Archive");
                    super::zip::start(paths, many, self.data_dir.clone(), self.sink());
                }
            }
            ShelfCmd::DragOut(ids) => {
                if !self.input.down {
                    return;
                }
                let items: Vec<_> = ids.iter().filter_map(|id| shelf.get(*id)).collect();
                let info = &self.st.shelf_info;
                let paths = notchi_core::shelf::drag_payload(&items, |p| {
                    matches!(info.get(p), Some(notchi_core::shelf::PathInfo::Missing))
                });
                self.drag_out(paths, ids);
            }
        }
    }

    /// Die Pfade der gewählten Karten, die es noch gibt.
    fn shelf_paths(&self, ids: &[u64]) -> Vec<String> {
        ids.iter()
            .filter_map(|id| self.st.store.shelf.get(*id))
            .map(|i| i.path.clone())
            .filter(|p| std::path::Path::new(p).is_absolute() && std::path::Path::new(p).exists())
            .collect()
    }

    pub(super) fn on_zip_end(&mut self, name: String, end: ZipEnd) {
        self.offer_system(PeekKind::Zip { name, end });
        // Bei offener Notch gibt es keine Meldung: die Seite sagt es.
        let told = matches!(self.peek, Some(PeekKind::Zip { .. }));
        self.st.ui.shelf.zip_done((!told).then_some(end));
    }

    /// Das Zip der Ablage ist fertig: es kommt selbst hinein.
    pub(super) fn on_zip(&mut self, name: String, path: Option<std::path::PathBuf>) {
        let Some(path) = path else {
            return self.on_zip_end(name, ZipEnd::Failed);
        };
        let added = self.st.store.shelf.add(&[path.to_string_lossy().into_owned()], clock::local_now());
        let end = if added > 0 { ZipEnd::Ready } else { ZipEnd::Full };
        self.refresh_shelf();
        self.save_store();
        self.on_zip_end(name, end);
    }

    /// Was die Texterkennung des Macs gelesen hat (`id` des Bildes).
    /// `copied`: seit dem Auftrag wurde etwas anderes kopiert, das bleibt.
    pub(super) fn on_text_read(&mut self, id: u64, lines: Option<Vec<String>>, copied: bool) {
        // Wartet niemand mehr darauf, wird nichts kopiert.
        let waited = (self.st.snip.clip == Some(id) && self.st.snip.read == Some(Reading::Busy)) || self.st.ui.clipboard.is_reading(id);
        let text = lines.as_ref().is_some_and(|l| notchi_core::ocr::join_lines(l.clone()).is_some());
        if !waited {
            return;
        }
        // Wer selbst kopiert hat, will ihn nicht mehr: kein Fehler.
        if copied && text {
            if self.st.snip.clip == Some(id) {
                self.st.snip.read = None;
            }
            self.st.ui.clipboard.read_dropped(id);
            return;
        }
        let state = match lines.map(notchi_core::ocr::join_lines) {
            None => Reading::Failed,
            Some(None) => Reading::Nothing,
            Some(Some(text)) => {
                self.request(json!({ "do": "copy_text", "text": text.replace("\r\n", "\n") }));
                Reading::Done
            }
        };
        self.snip_read(id, state);
        self.st.ui.clipboard.read_done(id, state, clock::mono());
    }

    fn drag_out(&mut self, paths: Vec<String>, ids: Vec<u64>) {
        if paths.is_empty() {
            return;
        }
        self.input.down = false;
        self.input.pressed_id = None;
        self.input.mouse = None;
        self.hovering = false;
        self.hover.pointer_outside(clock::mono());
        self.request(json!({ "do": "drag", "paths": paths, "ids": ids }));
    }

    pub(super) fn want_thumbs(&mut self, paths: Vec<String>) {
        let new: Vec<String> = paths.into_iter().filter(|p| !self.st.shelf_thumbs.contains_key(p)).collect();
        if new.is_empty() {
            return;
        }
        for p in &new {
            self.st.shelf_thumbs.insert(p.clone(), None);
        }
        let px = (notchi_core::shelf_layout::THUMB * self.canvas[0].scale()).ceil() as u32;
        self.request(json!({ "do": "thumbs", "paths": new, "px": px }));
    }

    fn clip_names(&self, ids: &[u64]) -> Vec<String> {
        ids.iter().filter_map(|id| self.st.clips.image(*id)).map(|c| c.name.clone()).collect()
    }

    pub(super) fn delete_clip_files(&self, names: impl IntoIterator<Item = String>) {
        for n in names {
            // Nur eigene Dateien im Ordner der Bilder.
            if std::path::Path::new(&n).file_name().is_some_and(|f| f == n.as_str()) {
                let _ = std::fs::remove_file(crate::services::clip_images::path_of(&n));
            }
        }
    }

    pub(super) fn clip_paths(&self, ids: &[u64]) -> Vec<String> {
        self.clip_names(ids)
            .iter()
            .map(|n| crate::services::clip_images::path_of(n).to_string_lossy().into_owned())
            .collect()
    }

    pub(super) fn clip_cmd(&mut self, c: ClipCmd) {
        match c {
            ClipCmd::CopyImages(ids) => {
                let paths = self.clip_paths(&ids);
                self.request(json!({ "do": "copy_images", "paths": paths }));
                return;
            }
            ClipCmd::WantThumbs(names) => {
                let paths = names
                    .iter()
                    .map(|n| crate::services::clip_images::path_of(n).to_string_lossy().into_owned())
                    .collect();
                return self.want_thumbs(paths);
            }
            ClipCmd::DragImages(ids) => {
                if self.input.down {
                    let paths = self.clip_paths(&ids);
                    self.drag_out(paths, Vec::new());
                }
                return;
            }
            ClipCmd::OpenImage(id) => {
                if let Some(path) = self.clip_paths(&[id]).pop() {
                    self.collapse();
                    self.request(json!({ "do": "open", "path": path }));
                }
                return;
            }
            ClipCmd::ReadImage(id) => {
                if let Some(path) = self.clip_paths(&[id]).pop() {
                    self.st.ui.clipboard.read_started(id);
                    self.request(json!({ "do": "ocr", "id": id, "path": path }));
                }
                return;
            }
            ClipCmd::Copy(id) => {
                if let Some(text) = self.st.clips.get(id).map(|c| c.text.clone()) {
                    self.request(json!({ "do": "copy_text", "text": text }));
                }
                return;
            }
            ClipCmd::PinImage(id, on) => {
                self.st.clips.set_image_pinned(id, on);
            }
            ClipCmd::RemoveImages(ids) => {
                self.delete_clip_files(self.clip_names(&ids));
                self.st.clips.remove_images(&ids);
            }
            ClipCmd::ClearImages => {
                let gone: Vec<String> = self.st.clips.images.iter().filter(|c| !c.pinned).map(|c| c.name.clone()).collect();
                self.delete_clip_files(gone);
                self.st.clips.clear_images();
            }
            ClipCmd::Pin(id, on) => {
                self.st.clips.set_pinned(id, on);
            }
            ClipCmd::Remove(id) => self.st.clips.remove(id),
            ClipCmd::Clear => self.st.clips.clear_unpinned(),
        }
        self.save_clips();
    }
}
