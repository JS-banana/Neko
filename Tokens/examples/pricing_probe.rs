// Offline comparison only. See docs/UPSTREAM.md. The standalone rustc run
// aliases tokscale_core to tokens_core and sets --cfg tokscale.
#![allow(unexpected_cfgs)]

use serde_json::{json, Value};
use std::{collections::HashMap, path::Path};
use tokens_core::{
    pricing::{ModelPricing, PricingService},
    sessions::{antigravity_cli, claudecode, codex, cursor, gemini},
    TokenBreakdown,
};

// Project the same per-million fields onto each library's public data model.
// Never resolve a tier, time window or alias before calling the service.
fn prices() -> HashMap<String, ModelPricing> {
    let source: Value = serde_json::from_str(include_str!("quotes.json")).unwrap();
    let mut prices = HashMap::new();
    for provider in source.as_object().unwrap().values() {
        for (name, model) in provider["models"].as_object().unwrap() {
            let cost = &model["cost"];
            let mut fields = json!({});
            for tier in std::iter::once(cost).chain(cost["tiers"].as_array().into_iter().flatten())
            {
                let suffix = tier["tier"]["size"].as_u64().map_or_else(String::new, |n| {
                    assert_eq!(n % 1000, 0);
                    format!("_above_{}k_tokens", n / 1000)
                });
                for (key, field) in [
                    ("input", "input_cost_per_token"),
                    ("output", "output_cost_per_token"),
                    ("cache_read", "cache_read_input_token_cost"),
                    ("cache_write", "cache_creation_input_token_cost"),
                    (
                        "cache_write_1h",
                        "cache_creation_input_token_cost_above_1hr",
                    ),
                ] {
                    if let Some(rate) = tier[key].as_f64() {
                        fields[format!("{field}{suffix}")] = json!(rate / 1_000_000.0);
                    }
                }
            }
            let price: ModelPricing = serde_json::from_value(fields.clone()).unwrap();
            let supported = serde_json::to_value(&price).unwrap();
            for key in fields.as_object().unwrap().keys() {
                if supported[key].is_null() {
                    eprintln!("unsupported,{name},{key}");
                }
            }
            assert!(prices.insert(name.clone(), price).is_none());
        }
    }
    prices
}

fn quote(
    service: &PricingService,
    name: &str,
    provider: Option<&str>,
    usage: &TokenBreakdown,
    hour: i64,
) -> (f64, f64) {
    let usd = service.calculate_cost_with_provider(name, provider, usage);
    // Tokens exposes only the derived surcharge. Tokscale includes the
    // supplied hourly component in calculate_cost_with_provider itself.
    #[cfg(not(tokscale))]
    let extra = service.cache_write_1h_surcharge(name, provider, usage, hour);
    #[cfg(tokscale)]
    let extra = {
        assert_eq!(usage.cache_write_1h, hour);
        0.0
    };
    (usd, extra)
}

fn main() {
    let rates = prices();
    let models = PricingService::new_with_custom_and_models_dev(
        Default::default(),
        Default::default(),
        Default::default(),
        rates.clone(),
    );
    let lite = PricingService::new(rates, Default::default());
    let requests: Vec<Value> = serde_json::from_str(include_str!("requests.json")).unwrap();
    println!("id,model,provider_hint,source,key,matched_provider,covered,per_request_usd,extra_1h_usd,requests,expected_usd,delta_usd");
    for (label, service) in [("models.dev", &models), ("litellm", &lite)] {
        for row in &requests {
            let id = row["id"].as_str().unwrap();
            let name = row["model"].as_str().unwrap();
            let hint = row["provider"].as_str();
            let hour = row["hour"].as_i64().unwrap_or(0);
            let count = row["count"].as_u64().unwrap_or(1);
            let [input, output, cache_read, cache_write, reasoning]: [i64; 5] =
                serde_json::from_value(row["tokens"].clone()).unwrap();
            let usage = TokenBreakdown {
                input,
                output,
                cache_read,
                cache_write,
                reasoning,
                #[cfg(tokscale)]
                cache_write_1h: hour,
            };
            let found = service.lookup_with_source_and_provider(name, None, hint);
            let covered = service.covers_usage_with_provider(name, hint, &usage);
            let (usd, extra) = quote(service, name, hint, &usage, hour);
            let (source, key) = found
                .as_ref()
                .map(|f| (f.source.as_str(), f.matched_key.as_str()))
                .unwrap_or((label, ""));
            #[cfg(tokscale)]
            let provider = found
                .as_ref()
                .and_then(|f| f.matched_provider_id.as_deref())
                .unwrap_or("");
            #[cfg(not(tokscale))]
            let provider = "";
            let delta = row["usd"]
                .as_f64()
                .filter(|_| covered)
                .map(|expected| format!("{:.12}", (usd + extra) * count as f64 - expected))
                .unwrap_or_default();
            println!("{id},{name},{},{source},{key},{provider},{covered},{usd:.12},{extra:.12},{count},{},{delta}",hint.unwrap_or(""),row["usd"]);
        }
    }

    if let Some(dir) = std::env::var_os("NEKO_REPLAY_DIR") {
        parse(Path::new(&dir), &models, &lite);
    }
}

fn parse(dir: &Path, models: &PricingService, lite: &PricingService) {
    println!("file,unix_ms,model,provider,input,output,read,write,reasoning,hour,aggregate,source,raw_usd,models_usd,lite_usd");
    for file in [
        "standalone.jsonl",
        "sparse.jsonl",
        "halves.jsonl",
        "cumulative.jsonl",
        "streaming.jsonl",
        "steps.db",
        "session-stats.jsonl",
        "cursor.json",
    ] {
        let path = dir.join(file);
        assert!(path.is_file(), "missing {file}");
        let rows = match file {
            "streaming.jsonl" => claudecode::parse_claude_file(&path),
            "steps.db" => antigravity_cli::parse_antigravity_cli_file(&path),
            "session-stats.jsonl" => gemini::parse_gemini_file(&path),
            "cursor.json" => {
                let raw = cursor::parse_cursor_events_json(&path);
                eprintln!("cursor_raw,{}", raw.len());
                #[cfg(tokscale)]
                let deduped = cursor::parse_cursor_file_deduped(&path);
                #[cfg(not(tokscale))]
                let deduped = raw;
                deduped
            }
            _ => codex::parse_codex_file(&path),
        };
        if rows.is_empty() {
            eprintln!("empty,{file}");
        }
        for row in rows {
            let t = &row.tokens;
            #[cfg(tokscale)]
            let (hour, aggregate) = (t.cache_write_1h, row.gemini_stats_aggregate.to_string());
            #[cfg(not(tokscale))]
            let (hour, aggregate) = (row.cache_write_1h, "unknown");
            let estimate = |service: &PricingService| {
                let name = &row.model_id;
                let hint: Option<&str> = Some(&row.provider_id);
                if file == "session-stats.jsonl"
                    || file == "cursor.json"
                    || !service.covers_usage_with_provider(name, hint, t)
                {
                    return String::new();
                }
                let (usd, extra) = quote(service, name, hint, t, hour);
                format!("{:.12}", usd + extra)
            };
            println!(
                "{file},{},{},{},{},{},{},{},{},{hour},{aggregate},{:?},{:.12},{},{}",
                row.timestamp,
                row.model_id,
                row.provider_id,
                t.input,
                t.output,
                t.cache_read,
                t.cache_write,
                t.reasoning,
                row.cost_source,
                row.cost,
                estimate(models),
                estimate(lite)
            );
        }
    }
}
