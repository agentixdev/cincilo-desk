//! Cincilo helper — the customer-side build of this app.
//!
//! This fork is used ONLY as the receiving end of a Cincilo support session:
//!   * it talks only to Cincilo's own rendezvous/relay server;
//!   * it can be controlled but cannot control another device (incoming only);
//!   * nothing is installed and no settings are exposed;
//!   * every connection must be accepted by a click from the person at the device
//!     (there is no password that could let someone in unattended);
//!   * when started from a Cincilo session download (file named
//!     `cincilo-help-<code>.exe`) it tells that session its ID, so nobody has to
//!     read or type an ID.
//!
//! Source for this fork: https://github.com/agentixdev/cincilo-desk (AGPL-3.0).

use hbb_common::config;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
use hbb_common::{
    config::{Config, LocalConfig},
    log, tokio,
};
#[cfg(not(any(target_os = "android", target_os = "ios")))]
use std::time::Duration;

const RENDEZVOUS_SERVER: &str = "srv1674808.hstgr.cloud";
/// Public half of the server's key (safe to publish; the private half never leaves the server).
const SERVER_PUBLIC_KEY: &str = "kMBhblWIU3babGxlLGv47oekooynKvAsmxr13gZ6ey4=";
const ANNOUNCE_URL: &str = "https://www.cincilo.com/api/support/control/announce";
const FILE_PREFIX: &str = "cincilo-help-";

/// Fixed product settings. Called before any configuration is read.
pub fn apply() {
    *config::APP_NAME.write().unwrap() = "Cincilo".to_owned();
    {
        let mut hard = config::HARD_SETTINGS.write().unwrap();
        for (k, v) in [
            ("conn-type", "incoming"),
            ("disable-installation", "Y"),
            ("disable-settings", "Y"),
            ("disable-ab", "Y"),
            ("disable-account", "Y"),
        ] {
            hard.insert(k.to_owned(), v.to_owned());
        }
    }
    {
        let mut over = config::OVERWRITE_SETTINGS.write().unwrap();
        for (k, v) in [
            ("custom-rendezvous-server", RENDEZVOUS_SERVER),
            ("key", SERVER_PUBLIC_KEY),
            // Accept-by-click only: no password can open this device.
            ("approve-mode", "click"),
            // The expert sees the screen and uses mouse, keyboard and clipboard.
            // Nothing else: no file copy, no restart, no recording, no input lock.
            ("enable-file-transfer", "N"),
            ("enable-remote-restart", "N"),
            ("enable-record-session", "N"),
            ("enable-block-input", "N"),
        ] {
            over.insert(k.to_owned(), v.to_owned());
        }
    }
    {
        let mut builtin = config::BUILTIN_SETTINGS.write().unwrap();
        for (k, v) in [
            // One clear choice in the accept window: Accept or Decline.
            ("hide-elevate-button-in-accept-window", "Y"),
            ("enable-perm-change-in-accept-window", "N"),
        ] {
            builtin.insert(k.to_owned(), v.to_owned());
        }
    }
}

/// Local option holding the session code, read by the accept prompt (flutter/lib/cincilo.dart).
pub const CODE_OPTION: &str = "cincilo-code";

/// The session code carried in the downloaded file's name, if any.
/// `cincilo-help-AbC123.exe`, `Cincilo-Help-AbC123 (1).exe` → `AbC123`.
pub fn session_code_from(name: &str) -> Option<String> {
    let lower = name.to_lowercase();
    let start = lower.rfind(FILE_PREFIX)? + FILE_PREFIX.len();
    let code: String = name[start..]
        .chars()
        .take_while(|c| c.is_ascii_alphanumeric())
        .collect();
    if code.len() >= 12 && code.len() <= 64 {
        Some(code)
    } else {
        None
    }
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn session_code() -> Option<String> {
    // The portable launcher passes the name of the file the person actually ran.
    if let Ok(name) = std::env::var(crate::common::PORTABLE_APPNAME_RUNTIME_ENV_KEY) {
        if let Some(code) = session_code_from(&name) {
            return Some(code);
        }
    }
    let exe = std::env::current_exe().ok()?;
    session_code_from(exe.file_name()?.to_str()?)
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
/// (Android gets its code from the link tapped on the Cincilo page; Dart side.)
/// Tell the Cincilo session which ID this device has. Runs once, in the background,
/// from the main window process only; does nothing when there is no session code.
pub fn announce_in_background() {
    static ONCE: std::sync::Once = std::sync::Once::new();
    ONCE.call_once(|| {
        let code = session_code();
        // Remembered (or cleared) for the accept prompt, which runs in its own process.
        LocalConfig::set_option(CODE_OPTION.to_owned(), code.clone().unwrap_or_default());
        let Some(code) = code else {
            return;
        };
        std::thread::spawn(move || {
            for _ in 0..60 {
                let id = Config::get_id();
                if !id.is_empty() && announce(&code, &id) {
                    return;
                }
                std::thread::sleep(Duration::from_secs(3));
            }
            log::warn!("cincilo: could not announce this device to the session");
        });
    });
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
#[tokio::main(flavor = "current_thread")]
async fn announce(code: &str, id: &str) -> bool {
    // Both values are plain ASCII letters/digits, so this is valid JSON as written.
    let id: String = id.chars().filter(|c| c.is_ascii_alphanumeric()).collect();
    let body = format!("{{\"code\":\"{}\",\"remote_id\":\"{}\"}}", code, id);
    match crate::common::post_request(ANNOUNCE_URL.to_owned(), body, "").await {
        Ok(resp) => resp.contains("\"ok\":true"),
        Err(err) => {
            log::warn!("cincilo: announce failed: {}", err);
            false
        }
    }
}

#[cfg(test)]
mod tests {
    use super::session_code_from;

    #[test]
    fn reads_the_code_from_the_file_name() {
        assert_eq!(session_code_from("cincilo-help-AbC123def456.exe").as_deref(), Some("AbC123def456"));
        assert_eq!(session_code_from("Cincilo-Help-AbC123def456 (1).exe").as_deref(), Some("AbC123def456"));
        assert_eq!(session_code_from("cincilo-help-short.exe"), None);
        assert_eq!(session_code_from("rustdesk.exe"), None);
    }
}
