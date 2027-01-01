//! „Fast voll“: ein Gespräch oder ein Limit des Abos (`check_full`,
//! `look_how_full` und `may_tell_full` der Vorlage). Ob und wann etwas neu ist,
//! entscheidet `core` (`nearly`); es steht in `data.json`.

use super::Engine;
use crate::clock;
use crate::pages;
use crate::services::{agent_turn, agent_usage};
use notchi_core::agent::{Filling, Notice, NoticeKind, Who};
use notchi_core::agent_hooks::Helper;
use notchi_core::hush::Caller;
use notchi_core::usage::Usage;

impl Engine {
    /// Verdeckt oder bei „Nicht stören“ wird nicht nachgesehen: so wird es
    /// gesagt, sobald es geht, und gilt nicht schon als gesagt.
    fn may_tell_full(&self) -> bool {
        let s = &self.st.settings;
        s.agents.full && !s.hushes(Caller::Helpers) && !self.fullscreen && !self.aside.away() && !self.expanded
    }

    /// Ob die Limits von Claude Code zählen („Read its limits“).
    fn reads_limits(&self) -> bool {
        self.st.settings.claude_limits && self.st.settings.agent_page.limits
    }

    /// Nach einer Antwort: der einzige Moment, in dem bei geschlossener Seite
    /// nachgesehen wird.
    pub(super) fn look_how_full(&self, who: Who, session: u64) {
        let Who::Built(h) = who else { return };
        if !self.may_tell_full() || !agent_usage::READABLE.contains(&h) {
            return;
        }
        agent_turn::ask(h, session, self.reads_limits(), self.sink());
    }

    /// Sagt einmal, was sich füllt; nur von Sitzungen, die man arbeiten sah.
    pub(super) fn check_full(&mut self, h: Helper, usage: &Usage) {
        if !self.may_tell_full() || !self.st.settings.agent_links.get(h) {
            return;
        }
        self.seat_sync();
        let (who, wall, now) = (Who::Built(h), clock::unix_now(), clock::mono());
        let seen: Vec<(u64, String)> = self.st.seats.of(who, now).iter().map(|x| (x.session, x.folder.clone())).collect();
        if seen.is_empty() {
            return;
        }
        let before = self.st.store.nearly.clone();
        let mut news = Vec::new();
        for (session, context, at) in &usage.sessions {
            let Some((_, folder)) = seen.iter().find(|(s, _)| s == session) else { continue };
            if self.st.store.nearly.context(h, *session, *context, *at, wall) {
                let share = (context.share() * 100.0).round() as u8;
                news.push((NoticeKind::Full(Filling::Context(share)), folder.clone(), *session, *session));
            }
        }
        for l in &usage.limits {
            if self.st.store.nearly.limit(h, l, usage.limits_at, wall) {
                let (name, when) = (pages::agents::limit_name(l), pages::agents::resets_text(&self.st, l, wall));
                let text = notchi_core::tf!("{} · se renueva: {}", "{} · resets {}", name, when);
                // Von keiner Sitzung; zum Warten eines je Limit.
                let turn = notchi_core::agent::hash(&format!("{}/{}", h.id(), l.minutes));
                news.push((NoticeKind::Full(Filling::Limit), text, 0, turn));
            }
        }
        if self.st.store.nearly != before {
            self.save_store();
        }
        for (kind, folder, session, turn) in news {
            let n = Notice {
                who: notchi_core::agent::display_name(h.id()),
                folder,
                kind,
                from: who,
                // Auf dem Mac trägt die Meldung ihre Sitzung, wie in `on_agent`.
                window: session as i64,
                session,
                detail: String::new(),
            };
            if self.must_wait(Caller::Helpers) {
                self.st.agents.later(n, turn, now);
            } else {
                self.show_agent(n);
            }
        }
    }
}
