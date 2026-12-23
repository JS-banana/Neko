use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::fs;
use std::io::{self, BufRead, BufReader, BufWriter, Write};
use std::path::Path;
use tokens_core::sessions::gemini::{parse_gemini_file, GeminiSession};

// tokens-core skips malformed lines and returns no rows on read failure. Reject
// incomplete snapshots before they can replace a previously indexed session.
fn session(path: &Path, output: &mut impl Write) -> Result<(), Box<dyn std::error::Error>> {
    let metadata = fs::symlink_metadata(path)?;
    if !metadata.is_file() || metadata.len() > 64 * 1024 * 1024 {
        return Err("invalid session file".into());
    }
    let mut reader = BufReader::new(fs::File::open(path)?);
    let mut has_tokens = false;
    let mut has_stats = false;
    let mut has_session_id = false;
    match path.extension().and_then(|s| s.to_str()) {
        Some("jsonl") => {
            let mut line = Vec::new();
            while reader.read_until(b'\n', &mut line)? != 0 {
                if !line.trim_ascii().is_empty() {
                    let row: Value = serde_json::from_slice(&line)?;
                    if !row.is_object() {
                        return Err("invalid session record".into());
                    }
                    has_tokens |= row.get("tokens").is_some_and(Value::is_object);
                    has_stats |= row.get("stats").is_some_and(Value::is_object)
                        || row.pointer("/result/stats").is_some_and(Value::is_object);
                    has_session_id |= ["sessionId", "session_id"].iter().any(|key| {
                        row.get(key)
                            .and_then(Value::as_str)
                            .is_some_and(|s| !s.is_empty())
                    });
                }
                line.clear();
            }
        }
        Some("json") => {
            let session: GeminiSession = serde_json::from_reader(reader)?;
            has_tokens = session.messages.iter().any(|m| m.tokens.is_some());
            has_session_id = !session.session_id.is_empty();
        }
        _ => return Err("unsupported session".into()),
    }
    if has_tokens && has_stats {
        // The upstream result cannot distinguish per-call rows from overlapping totals.
        return Err("ambiguous session totals".into());
    }

    let messages = parse_gemini_file(path);
    if messages.is_empty() && has_tokens {
        return Err("missing usage".into());
    }
    output.write_all(b"[")?;
    for (index, message) in messages.iter().enumerate() {
        let t = &message.tokens;
        if index > 0 {
            output.write_all(b",")?;
        }
        // Never serialize UnifiedMessage: it can contain workspace and session details.
        let session = if has_session_id {
            Sha256::digest(message.session_id.as_bytes())
        } else {
            // Filename stems alone collide between projects.
            Sha256::digest(path.as_os_str().as_encoded_bytes())
        };
        let row = json!({
            "id": format!("{session:x}:{index}"),
            "timestamp": message.timestamp,
            "aggregate": has_stats,
            "model": message.model_id,
            "input": t.input, "output": t.output, "read": t.cache_read,
            "write": t.cache_write, "reasoning": t.reasoning,
        });
        serde_json::to_writer(&mut *output, &row)?;
    }
    output.write_all(b"]")?;
    Ok(())
}

// One request at a time. A damaged file must not suppress later sessions.
fn main() -> io::Result<()> {
    let mut output = BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        let path: String = serde_json::from_str(&line?)?;
        if session(Path::new(&path), &mut output).is_err() {
            output.write_all(b"null")?;
        }
        output.write_all(b"\n")?;
        output.flush()?;
    }
    Ok(())
}
