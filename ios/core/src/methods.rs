//! The app methods this client may send, checked against web/protocol/methods.json (the same registry the
//! desktop's web link allow-list is generated from). The desktop enforces grants and classes itself; this list
//! only keeps the iOS app from sending anything the PWA does not (H-03: no new remote access).

use serde::Deserialize;
use std::collections::HashMap;
use std::sync::OnceLock;

/// The registry, compiled in so a protocol change that drops a method fails the tests.
pub const METHODS_JSON: &str = include_str!("../../../web/protocol/methods.json");

/// Methods the iOS app may send, by area of the app. Each must exist in methods.json with an allowed class.
pub const APP_METHODS: &[&str] = &[
    // Phase 2: the main screens.
    "workspace.list",
    "sessions.list",
    "conversation.read",
    "conversation.watch",
    "conversation.send",
    // The messages waiting to be sent (capability `messageQueue`), see `AHEAD_OF_REGISTRY`.
    "conversation.waitingEdit",
    "conversation.waitingRemove",
    "conversation.waitingSend",
    "session.cancel",
    "session.answerApproval",
    "session.answerQuestion",
    // 3.2 and 3.3: pairing and computers. The rest of those parts goes to the Worker API, not over the link.
    "device.selection",
    "host.health",
    // 3.4: the transcript.
    "conversation.older",
    "conversation.attachment",
    "chat.mentionedFile",
    "file.prepare",
    "visual.dispatch",
    "mono.document",
    "mono.file",
    "mono.emoji",
    // 3.5: the composer.
    "commands.list",
    "commands.run",
    "models.list",
    "accounts.usage",
    "session.configure",
    "session.resumeUsage",
    "session.resumeUsageAtReset",
    "sessions.handoff",
    "cloud.resume",
    // 3.6: Monos. `mono.saveFile` is denied to the web, so the app has not got it. `mono.delete`: see `AHEAD`.
    "mono.create",
    "mono.update",
    "mono.reset",
    "mono.delete",
    "mono.profile",
    "mono.runAction",
    "mono.board",
    "mono.boardUpdate",
    "mono.actionLog",
    "mono.browserSettings",
    "mono.browserUpdate",
    // 3.7: Chief.
    "chief.profile",
    "chief.update",
    "chief.machines",
    "chief.proposals",
    "chief.proposal.send",
    "chief.proposal.edit",
    "chief.proposal.cancel",
    // 3.8: approvals and questions.
    "session.keepQuestionOpen",
    "mono.browserApprovals",
    "mono.answerBrowserApproval",
    // 3.9: sessions.
    "session.start",
    "session.rename",
    "session.archive",
    "session.delete",
    "project.worktrees",
    "cloud.startOptions",
    "folder.create",
    "folder.rename",
    "folder.move",
    "folder.delete",
    // 4.1 and 4.2: the vault. `vault.reveal`, `vault.remove` and a new value or site need a passkey ticket, which the app
    // gets from the server's page (web/docs/app-handoff.md).
    "vault.list",
    "vault.add",
    "vault.update",
    "vault.remove",
    "vault.reveal",
    // 4.3 files and 4.4 changes and git.
    "project.files",
    "project.file",
    "project.search",
    "project.changes",
    "project.git",
    "project.gitAction",
    // 4.5 terminal: none. `terminal.*` needs a passkey ticket, which the server's page does not give for it.
    // 4.6: cloud.
    "cloud.instances",
    "cloud.stop",
    "cloud.retryStart",
    "cloud.keepRunning",
    "cloud.moveToCloud",
    "cloud.cancelMove",
    "cloud.moveToLocal",
    "cloudSettings.get",
    "cloudSettings.update",
    "cloudSettings.removePlan",
    "cloudSettings.removeAccount",
    // 4.7: computer settings. `device.confirm` goes with a passkey ticket. 4.8 uses only the Worker API.
    "desktop.updateStatus",
    "desktop.update",
    "device.leave",
    "device.confirm",
    "device.deny",
];

/// Methods of a protocol change that is not in methods.json yet, with the class it gives them. The app asks for one only
/// when the desktop lists its capability. The registry wins once it has the method; the entry can go then.
///
/// `conversation.attachment`: capability `messageAttachments`, https://github.com/hhoangg/zptah/pull/355.
///
/// `conversation.waiting*`: capability `messageQueue`, https://github.com/hhoangg/zptah/pull/356. Remove them once it is
/// merged.
pub const AHEAD_OF_REGISTRY: &[(&str, &str)] = &[
    ("conversation.attachment", "read"),
    ("conversation.waitingEdit", "control"),
    ("conversation.waitingRemove", "control"),
    ("conversation.waitingSend", "control"),
];

/// Methods that methods.json still denies while a newer desktop already takes them. The app offers `mono.delete` only to a
/// desktop that advertises `monoDelete`; every other desktop refuses it. Remove an entry once its class is an allowed one.
pub const AHEAD: &[&str] = &["mono.delete"];

/// Classes a web device may use. `denied`, `unsupportedWeb` and `terminal` (needs a passkey ticket) are not sent.
pub const ALLOWED_CLASSES: &[&str] = &["read", "control", "param"];

#[derive(Deserialize)]
struct Registry {
    methods: Vec<Entry>,
}

#[derive(Deserialize)]
struct Entry {
    name: String,
    class: String,
}

fn registry() -> &'static HashMap<String, String> {
    static REGISTRY: OnceLock<HashMap<String, String>> = OnceLock::new();
    REGISTRY.get_or_init(|| {
        let parsed: Registry = serde_json::from_str(METHODS_JSON).expect("methods.json parses");
        parsed
            .methods
            .into_iter()
            .map(|e| (e.name, e.class))
            .collect()
    })
}

/// The class of `method` in methods.json, or in `AHEAD_OF_REGISTRY` while it is not there.
pub fn method_class(method: &str) -> Option<&'static str> {
    registry().get(method).map(String::as_str).or_else(|| {
        AHEAD_OF_REGISTRY
            .iter()
            .find(|(name, _)| *name == method)
            .map(|(_, class)| *class)
    })
}

/// True when this client may send `method`.
pub fn is_allowed(method: &str) -> bool {
    APP_METHODS.contains(&method)
        && method_class(method)
            .is_some_and(|class| ALLOWED_CLASSES.contains(&class) || AHEAD.contains(&method))
}

/// True for a call that changes something. Its command id is kept for the user's retry, so that the desktop answers the
/// repeat from its receipts. A read gets a new id every time: a receipt would answer it with old data. `vault.list` is
/// a read whose class says control because it needs that permission.
///
/// Of the vault only `vault.add` keeps one: the desktop has a receipt for it (a keyed digest stands for the value), so a
/// repeat after a lost reply gets the first answer. It does not look at receipts for any other `vault.*` call. A desktop
/// without that receipt ignores the id and refuses a second add by name.
pub fn keeps_command_id(method: &str) -> bool {
    method == "vault.add"
        || !method.starts_with("vault.")
            && (method_class(method) == Some("control")
                || matches!(method, "session.start" | "project.gitAction"))
}

/// Methods answered as a stream (`watch: true` in the envelope).
pub fn is_watch(method: &str) -> bool {
    method == "conversation.watch"
}

/// Request timeout: `REQUEST_TIMEOUT_MS` (35 s) or the larger per-method value of limits.ts.
pub fn request_timeout_ms(method: &str) -> u64 {
    match method {
        "file.prepare" => 5 * 60_000 + 45_000,
        _ => 35_000,
    }
}
