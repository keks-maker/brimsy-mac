//! Die Anfragen der Songtexte, über `curl` statt WinHTTP. Schnittstelle wie
//! `upstream/app/src/services/http.rs`.

use std::fmt;
use std::process::Command;
use std::time::Duration;

pub const DEFAULT_TIMEOUT: Duration = Duration::from_secs(8);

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

pub struct Client {
    agent: String,
}

impl Client {
    pub fn new(user_agent: &str) -> Result<Self, FetchError> {
        Ok(Self { agent: user_agent.replace("(Windows)", "(macOS)") })
    }

    pub fn get(&self, url: &str, timeout: Duration) -> Result<Response, FetchError> {
        let out = Command::new("/usr/bin/curl")
            .args(["-s", "-i", "--max-time", &timeout.as_secs().to_string(), "-A", &self.agent, "--"])
            .arg(url)
            .output()
            .map_err(|e| FetchError::Other(e.to_string()))?;
        match out.status.code() {
            Some(0) => parse(&String::from_utf8_lossy(&out.stdout)),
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
    fn head_and_body_are_split() {
        let r = parse("HTTP/2 429 \r\nRetry-After: 7\r\n\r\n{\"a\":1}").unwrap();
        assert_eq!((r.status, r.retry_after_s, r.body.as_str()), (429, Some(7), "{\"a\":1}"));
    }
}
