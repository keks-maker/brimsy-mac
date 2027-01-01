//! Die Anfragen der Songtexte, über `curl` statt WinHTTP. Schnittstelle wie
//! `upstream/app/src/services/http.rs`.

use std::fmt;
use std::io::Read;
use std::process::{Command, Stdio};
use std::sync::mpsc::RecvTimeoutError;
use std::time::Duration;

pub const DEFAULT_TIMEOUT: Duration = Duration::from_secs(8);

/// So oft wird nachgesehen, ob eine Antwort noch gebraucht wird.
const LOOK: Duration = Duration::from_millis(100);

pub struct Response {
    pub status: u16,
    pub body: String,
    pub retry_after_s: Option<u64>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FetchError {
    Timeout,
    Network(String),
    Other(String),
}

impl fmt::Display for FetchError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            FetchError::Timeout => f.write_str("timed out"),
            FetchError::Network(s) | FetchError::Other(s) => f.write_str(s),
        }
    }
}

pub struct MtaGuard;

impl MtaGuard {
    pub fn new() -> Self {
        Self
    }
}

/// Was [`Client::get_page`] bringt, wie im Original.
#[derive(Clone, PartialEq, Eq)]
pub enum Page {
    Body(Vec<u8>),
    /// Wohin der Server schickt; wer fragt, entscheidet.
    Moved(String),
    Status(u16),
    TooBig,
}

pub struct Client {
    agent: String,
}

impl Client {
    pub fn new(user_agent: &str) -> Result<Self, FetchError> {
        Ok(Self { agent: user_agent.replace("(Windows)", "(macOS)") })
    }

    /// Für eine Adresse, die ein Geheimnis ist: `curl` stünde mit ihr in der
    /// Prozessliste, deshalb holt Swift sie (`hooks`).
    pub fn for_secrets(user_agent: &str) -> Result<Self, FetchError> {
        Self::new(user_agent)
    }

    /// Höchstens `max` Byte; eine Umleitung wird gemeldet, nicht befolgt.
    pub fn get_page(&self, url: &str, timeout: Duration, max: u64) -> Result<Page, FetchError> {
        let (code, bytes) = super::hooks::fetch(url, timeout.as_secs_f64(), max);
        Ok(match code {
            200..=299 => Page::Body(bytes),
            301 | 302 | 303 | 307 | 308 => Page::Moved(String::from_utf8_lossy(&bytes).into_owned()),
            100..=999 => Page::Status(code as u16),
            -3 => Page::TooBig,
            -1 => return Err(FetchError::Timeout),
            -2 => return Err(FetchError::Network("no connection".into())),
            _ => return Err(FetchError::Other("not fetched".into())),
        })
    }

    /// Holt `url`; abgebrochen, sobald `wanted` sagt, dass es niemand mehr braucht.
    pub fn get_while(&self, url: &str, timeout: Duration, wanted: &dyn Fn() -> bool) -> Result<Response, FetchError> {
        let failed = |e: std::io::Error| FetchError::Other(e.to_string());
        let mut child = Command::new("/usr/bin/curl")
            .args(["-s", "-i", "--max-time", &timeout.as_secs().to_string(), "-A", &self.agent, "--"])
            .arg(url)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .spawn()
            .map_err(failed)?;
        // Die Ausgabe nebenher leeren, sonst steht curl an der vollen Leitung.
        let mut pipe = child.stdout.take().ok_or_else(|| FetchError::Other("no output".into()))?;
        let (done, read) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let mut out = Vec::new();
            let _ = pipe.read_to_end(&mut out);
            let _ = done.send(out);
        });
        let out = loop {
            match read.recv_timeout(LOOK) {
                Ok(out) => break out,
                Err(RecvTimeoutError::Timeout) if wanted() => {}
                Err(_) => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(FetchError::Other("no longer wanted".into()));
                }
            }
        };
        match child.wait().map_err(failed)?.code() {
            Some(0) => parse(&String::from_utf8_lossy(&out)),
            Some(28) => Err(FetchError::Timeout),
            Some(6 | 7 | 35) => Err(FetchError::Network("no connection".into())),
            code => Err(FetchError::Other(format!("curl exit {code:?}"))),
        }
    }
}

/// Die Ausgabe von `curl -i`: Köpfe, Leerzeile, Rumpf.
fn parse(text: &str) -> Result<Response, FetchError> {
    let bad = || FetchError::Other("unreadable reply".into());
    let mut rest = text;
    loop {
        let (head, body) = rest.split_once("\r\n\r\n").or_else(|| rest.split_once("\n\n")).ok_or_else(bad)?;
        let status: u16 = head.split_whitespace().nth(1).and_then(|s| s.parse().ok()).ok_or_else(bad)?;
        // "100 Continue" und Umleitungen haben eigene Kopfblöcke.
        if status < 200 && body.starts_with("HTTP/") {
            rest = body;
            continue;
        }
        let retry_after_s = head.lines().find_map(|l| {
            let (name, value) = l.split_once(':')?;
            name.eq_ignore_ascii_case("retry-after").then(|| value.trim().parse().ok()).flatten()
        });
        return Ok(Response { status, body: body.to_string(), retry_after_s });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_reply_nobody_wants_is_dropped() {
        // Er nimmt an und schweigt.
        let server = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let url = format!("http://{}/", server.local_addr().unwrap());
        let client = Client::new("test").unwrap();
        let begun = std::time::Instant::now();
        assert!(client.get_while(&url, DEFAULT_TIMEOUT, &|| false).is_err());
        assert!(begun.elapsed() < Duration::from_secs(2));
    }

    #[test]
    fn head_and_body_are_split() {
        let r = parse("HTTP/2 429 \r\nRetry-After: 7\r\n\r\n{\"a\":1}").unwrap();
        assert_eq!((r.status, r.retry_after_s, r.body.as_str()), (429, Some(7), "{\"a\":1}"));
    }
}
