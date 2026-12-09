//! Development host for the Notes dApp.
//!
//! Reproduces what Stauri does when it runs a dApp, so the plugin and its UI can be
//! developed without rebuilding the application:
//!
//! * loads `notes.wasm` into an Extism sandbox (memory cap, fuel limit, no WASI);
//! * registers the three notes host functions against an in-memory log with the
//!   same shapes the application uses;
//! * serves the built UI bundle on the same origin behind `POST /api/call`.
//!
//! Usage:
//!   cargo run --release -- --port 8099
//!   cargo run --release -- --once '{"query":""}'   # one `note_list`, print, exit
//!
//! The application stores the log under its data directory and grants the
//! permissions from the manifest; here the store lives only as long as the process.

use extism::*;
use serde::{Deserialize, Serialize};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};
use tiny_http::{Header, Response, Server};

/// Fuel per plugin call: the notebook parses small JSON documents.
const FUEL_PER_CALL: u64 = 10_000_000;

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Note {
    id: String,
    title: String,
    body: String,
    updated_at: u64,
    deleted: bool,
    #[serde(default)]
    tags: Vec<String>,
    #[serde(default)]
    color: String,
}

#[derive(Default)]
struct Log {
    notes: Vec<Note>,
    next: u64,
}

type Shared = Arc<Mutex<Log>>;

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or_default()
}

host_fn!(notes_list(user_data: Shared; input: String) -> String {
    let _ = input;
    let store = user_data.get()?.lock().unwrap().clone();
    let log = store.lock().unwrap();
    serde_json::to_string(&log.notes).map_err(Error::from)
});

host_fn!(notes_put(user_data: Shared; input: String) -> String {
    #[derive(Deserialize)]
    struct Put {
        #[serde(default)]
        id: String,
        #[serde(default)]
        title: String,
        #[serde(default)]
        body: String,
        #[serde(default)]
        tags: Vec<String>,
        #[serde(default)]
        color: String,
    }
    let put: Put = serde_json::from_str(&input).map_err(|e| Error::msg(format!("put: {e}")))?;
    let store = user_data.get()?.lock().unwrap().clone();
    let mut log = store.lock().unwrap();
    let id = if put.id.trim().is_empty() {
        log.next += 1;
        format!("n{}", log.next)
    } else {
        put.id.trim().to_string()
    };
    let note = Note {
        id: id.clone(),
        title: put.title,
        body: put.body,
        updated_at: now_ms(),
        deleted: false,
        tags: put.tags,
        color: put.color,
    };
    match log.notes.iter_mut().find(|n| n.id == id) {
        Some(existing) => *existing = note.clone(),
        None => log.notes.push(note.clone()),
    }
    serde_json::to_string(&note).map_err(Error::from)
});

host_fn!(notes_remove(user_data: Shared; input: String) -> String {
    #[derive(Deserialize)]
    struct Remove {
        id: String,
    }
    let remove: Remove =
        serde_json::from_str(&input).map_err(|e| Error::msg(format!("remove: {e}")))?;
    let store = user_data.get()?.lock().unwrap().clone();
    let mut log = store.lock().unwrap();
    let note = log
        .notes
        .iter_mut()
        .find(|n| n.id == remove.id)
        .ok_or_else(|| Error::msg("remove: no such note"))?;
    note.deleted = true;
    note.updated_at = now_ms();
    serde_json::to_string(&note).map_err(Error::from)
});

host_fn!(message_targets(user_data: Shared; input: String) -> String {
    let _ = (user_data, input);
    // No messenger here: two stand-ins exercise the picker and the send path.
    Ok(serde_json::json!({
        "contacts": [{ "id": "0xdev-contact", "name": "Dev contact" }],
        "channels": [{
            "id": "0xdev-channel",
            "name": "dev-channel",
            "community": "0xdev-community",
        }],
    })
    .to_string())
});

host_fn!(message_send(user_data: Shared; input: String) -> String {
    let _ = user_data;
    #[derive(Deserialize)]
    struct Send {
        #[serde(default, rename = "chatId")]
        chat_id: String,
        #[serde(default, rename = "communityId")]
        community_id: String,
        #[serde(default)]
        text: String,
    }
    let send: Send =
        serde_json::from_str(&input).map_err(|e| Error::msg(format!("send: {e}")))?;
    if send.chat_id.trim().is_empty() {
        return Err(Error::msg("message_send: chatId is required"));
    }
    if send.text.trim().is_empty() {
        return Err(Error::msg("message_send: text is required"));
    }
    println!(
        "[message_send] -> {} ({})\n{}",
        send.chat_id, send.community_id, send.text
    );
    Ok(serde_json::json!({ "ok": true }).to_string())
});

host_fn!(note_export(user_data: Shared; input: String) -> String {
    let _ = user_data;
    #[derive(Deserialize)]
    struct Export {
        #[serde(default, rename = "suggestedName")]
        suggested_name: String,
        #[serde(default)]
        text: String,
    }
    let export: Export =
        serde_json::from_str(&input).map_err(|e| Error::msg(format!("export: {e}")))?;
    if export.text.trim().is_empty() {
        return Err(Error::msg("note_export: text is required"));
    }
    // No system dialog here: the file lands in the temp directory.
    let name = if export.suggested_name.trim().is_empty() {
        "notes.md"
    } else {
        export.suggested_name.trim()
    };
    let path = std::env::temp_dir().join(name);
    std::fs::write(&path, export.text).map_err(|e| Error::msg(format!("export: {e}")))?;
    Ok(serde_json::json!({ "path": path.display().to_string() }).to_string())
});

fn build_plugin(wasm: &Path) -> Result<Plugin, Error> {
    let store: Shared = Arc::new(Mutex::new(Log::default()));
    let manifest = Manifest::new([Wasm::file(wasm)]).with_memory_max(256);
    PluginBuilder::new(manifest)
        .with_fuel_limit(FUEL_PER_CALL)
        .with_wasi(false)
        .with_function(
            "notes_list",
            [ValType::I64],
            [ValType::I64],
            UserData::new(store.clone()),
            notes_list,
        )
        .with_function(
            "notes_put",
            [ValType::I64],
            [ValType::I64],
            UserData::new(store.clone()),
            notes_put,
        )
        .with_function(
            "notes_remove",
            [ValType::I64],
            [ValType::I64],
            UserData::new(store.clone()),
            notes_remove,
        )
        .with_function(
            "message_targets",
            [ValType::I64],
            [ValType::I64],
            UserData::new(store.clone()),
            message_targets,
        )
        .with_function(
            "message_send",
            [ValType::I64],
            [ValType::I64],
            UserData::new(store.clone()),
            message_send,
        )
        .with_function(
            "note_export",
            [ValType::I64],
            [ValType::I64],
            UserData::new(store),
            note_export,
        )
        .build()
}

fn call_function(plugin: &mut Plugin, request: &mut tiny_http::Request) -> Result<String, Error> {
    let mut raw = Vec::new();
    request
        .as_reader()
        .take(1 << 20)
        .read_to_end(&mut raw)
        .map_err(|e| Error::msg(format!("read: {e}")))?;
    let call: serde_json::Value =
        serde_json::from_slice(&raw).map_err(|e| Error::msg(format!("call: {e}")))?;
    let function = call
        .get("function")
        .and_then(|v| v.as_str())
        .ok_or_else(|| Error::msg("call: function is missing"))?;
    let input = call.get("input").and_then(|v| v.as_str()).unwrap_or_default();
    plugin.call::<&str, String>(function, input)
}

fn content_type(path: &Path) -> &'static str {
    match path.extension().and_then(|e| e.to_str()) {
        Some("html") => "text/html; charset=utf-8",
        Some("js") | Some("mjs") => "text/javascript; charset=utf-8",
        Some("css") => "text/css; charset=utf-8",
        Some("json") => "application/json",
        Some("svg") => "image/svg+xml",
        Some("png") => "image/png",
        Some("ico") => "image/x-icon",
        Some("woff2") => "font/woff2",
        _ => "application/octet-stream",
    }
}

fn respond(request: tiny_http::Request, body: Vec<u8>, mime: &str, status: u16) {
    let content_type = Header::from_bytes("Content-Type", mime).unwrap();
    let csp = Header::from_bytes(
        "Content-Security-Policy",
        "default-src 'self'; style-src 'self' 'unsafe-inline'; script-src 'self'",
    )
    .unwrap();
    let response = Response::from_data(body)
        .with_status_code(status)
        .with_header(content_type)
        .with_header(csp);
    let _ = request.respond(response);
}

fn main() -> Result<(), Box<dyn std::error::Error + Send + Sync>> {
    let mut once: Option<String> = None;
    let mut port = 8099u16;
    let root = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("..");
    let mut wasm = root.join("dist/notes.wasm");
    let mut ui = root.join("dist/ui");

    let args: Vec<String> = std::env::args().skip(1).collect();
    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--once" => {
                i += 1;
                once = Some(args.get(i).cloned().unwrap_or_else(|| "{}".into()));
            }
            "--port" => {
                i += 1;
                port = args.get(i).ok_or("--port needs a value")?.parse()?;
            }
            "--wasm" => {
                i += 1;
                wasm = PathBuf::from(args.get(i).ok_or("--wasm needs a path")?);
            }
            "--ui" => {
                i += 1;
                ui = PathBuf::from(args.get(i).ok_or("--ui needs a path")?);
            }
            other => return Err(format!("unknown argument: {other}").into()),
        }
        i += 1;
    }

    let mut plugin = build_plugin(&wasm)?;
    if let Some(input) = once {
        println!("{}", plugin.call::<&str, String>("note_list", input.as_str())?);
        return Ok(());
    }

    let server = Server::http(("127.0.0.1", port))?;
    println!("notes dApp on http://127.0.0.1:{port} (UI: {})", ui.display());
    let plugin = Arc::new(Mutex::new(plugin));
    for mut request in server.incoming_requests() {
        let url = request.url().to_string();
        let path = url.split('?').next().unwrap_or("/");
        if path == "/api/call" {
            let mut body = plugin.lock().unwrap();
            match call_function(&mut body, &mut request) {
                Ok(json) => respond(request, json.into_bytes(), "application/json", 200),
                Err(e) => respond(
                    request,
                    format!("{{\"error\":\"{e}\"}}").into_bytes(),
                    "application/json",
                    502,
                ),
            }
            continue;
        }
        let relative = path.trim_start_matches('/');
        let relative = if relative.is_empty() { "index.html" } else { relative };
        let file = ui.join(relative);
        let file = if file.is_file() { file } else { ui.join("index.html") };
        match std::fs::read(&file) {
            Ok(bytes) => respond(request, bytes, content_type(&file), 200),
            Err(_) => respond(request, b"not found".to_vec(), "text/plain", 404),
        }
    }
    Ok(())
}
