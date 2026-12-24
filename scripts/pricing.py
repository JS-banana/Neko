"""Build Neko's standard text rates from the reviewed models.dev v2 subset, offline."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
import math
from pathlib import Path
import tarfile

ROOT = Path(__file__).resolve().parents[1]
INPUT = ROOT / "Pricing/models-dev.json"
OUTPUT = ROOT / "Core/StandardRates.swift"
COMMIT = "911b3e8a9c1d636476e63f36a7e88446e9aaf02c"
ARCHIVE = "4728af3935e8e286d7d8cad12af6eb33aceaa2d5af24d07764e34a5703099e62"
MODELS = {
    "openai": "gpt-5.4 gpt-5.5 gpt-5.6-luna gpt-5.6-terra gpt-5.6-sol gpt-6-luna gpt-6-sol "
              "gpt-6-astra gpt-6.1-sol gpt-6.1-terra gpt-6.2-astra gpt-6.2-sol gpt-6.3-astra",
    "anthropic": "claude-haiku-5-5 claude-opus-5-5 claude-opus-5-6 claude-sonnet-5-5 claude-sonnet-5-6",
    "moonshotai": "kimi-k3 kimi-k3.1-pro kimi-k3.1-pro-highspeed",
    "google": "gemini-3.6-flash gemini-3.7-flash gemini-3.8-flash",
    "alibaba": "qwen3-coder-flash",
}
KEYS = sorted(f"{provider}/{model}" for provider, names in MODELS.items() for model in names.split())


def require(condition, message):
    if not condition:
        raise ValueError(message)


def project(model):
    """Only text, unbatched, global standard pricing. Never partially apply a condition."""
    cost = model["cost"]
    require(model["schema"] == 2 and model.get("currency", "USD") == cost.get("currency", "USD") == "USD",
            "schema or currency")
    dates = []
    for rule in cost.get("multipliers", []):
        when = rule["when"]
        if when in ({"batch": {"equals": True}}, {"region": {"equals": "us"}},
                    {"not": {"region": {"equals": "global"}}}):
            continue
        if when.get("service_tier") in [{"equals": s} for s in ("priority", "flex", "ultrafast", "fast")]:
            continue
        require(set(when) == {"date"} and set(when["date"]) == {"lt"}, f"unsupported condition {when}")
        dates.append({"before": when["date"]["lt"], "factor": rule["factor"]["text"]})
    # Audio, tool fees, cache storage, and alternative explicit read prices
    # are outside the standard text estimate.
    return {"text": cost["text"], "dates": dates}


def extract(archive):
    import tomllib  # Only refreshing the input requires Python 3.11+.
    require(hashlib.sha256(archive.read_bytes()).hexdigest() == ARCHIVE, "unexpected models.dev archive")
    models = {}
    with tarfile.open(archive, "r:gz") as tar:
        for key in KEYS:
            provider, name = key.split("/")
            member = tar.getmember(f"models.dev-{COMMIT}/providers/{provider}/models/{name}.toml")
            require(member.isfile() and member.size < 512_000, key)
            with tar.extractfile(member) as stream:
                models[key] = project(tomllib.load(stream))
    return {"commit": COMMIT, "collectedUTC": "2026-12-24T04:18:00Z", "unit": "USD/1M", "models": models}


def number(value):
    require(type(value) in (int, float) and math.isfinite(value) and value > 0, f"invalid rate {value}")
    return float(value)


def bands(side):
    base = {k: v for k, v in side.items() if k != "overrides"}
    result = {0: base}
    for item in side.get("overrides", []):
        condition = item["when"]
        require(set(condition) == {"context"} and set(condition["context"]) == {"gt"}, "not a strict tier")
        size = condition["context"]["gt"]
        # Later overrides win in v2. Reordering overlapping conditions would
        # change the tariff. Require ascending, complete overrides in this subset.
        require(type(size) is int and max(result) < size <= 10**9, "invalid or out-of-order tier")
        result[size] = {k: v for k, v in item.items() if k != "when"}
    return result


def compile_rates(data):
    require(data["commit"] == COMMIT and data["unit"] == "USD/1M", "unverified source or unit")
    require(sorted(data["models"]) == KEYS, "incomplete model set")
    rates = {}
    for key in KEYS:
        model = data["models"][key]
        text = model["text"]
        require(set(text) == {"input", "output"}, key)
        inputs, outputs = bands(text["input"]), bands(text["output"])
        require(inputs.keys() == outputs.keys(), f"{key} mismatched context tiers")
        if key.startswith("openai/") or key.endswith("/claude-haiku-5-5"):
            require(len(inputs) == 2, f"{key} lost context tier")
        if key.startswith("alibaba/"):
            require(len(inputs) == 4, f"{key} lost context tier")
        prices = {}
        for size in sorted(inputs):
            i, o = inputs[size], outputs[size]
            require(set(i) == {"price", "cache"} and set(o) == {"price"}, key)
            cache = i["cache"]
            require(set(cache) <= {"read", "write", "storage", "explicit"}, key)
            row = [number(i["price"]), number(o["price"]), number(cache["read"])]
            if key.startswith("alibaba/"):
                require(set(cache) == {"read", "explicit"}, key)
                row.append(number(cache["explicit"]["write"]))
            elif key.startswith(("moonshotai/", "anthropic/")):
                require(set(cache["write"]) == {"5m", "1h"}, key)
                row.extend(number(cache["write"][k]) for k in ("5m", "1h"))
            elif key.startswith("openai/") and key not in ("openai/gpt-5.4", "openai/gpt-5.5"):
                require(set(cache["write"]) == {"30m", "12h"}, key)
                row.extend([number(cache["write"]["30m"]), None, number(cache["write"]["12h"])])
            else:
                require("write" not in cache, key)
            prices[size] = row
        dates = model["dates"]
        require(len(dates) == int(key.startswith("google/")), f"{key} unexpected dates")
        promo = None
        if dates:
            require(len(prices) == 1 and set(dates[0]) == {"factor", "before"}, key)
            cutoff = datetime.strptime(dates[0]["before"], "%Y-%m-%d").replace(tzinfo=timezone.utc)
            promo = [int(cutoff.timestamp()), [number(x * number(dates[0]["factor"])) for x in prices[0]]]
        rates[key] = (prices, promo)
    return rates


def generate(data):
    rates = compile_rates(data)
    revision = hashlib.sha256(json.dumps(rates, sort_keys=True).encode()).hexdigest()[:12]

    def card(values):
        args = [str(n) for n in values[:3]]
        for label, value in zip(["write", "hour"], values[3:5]):
            if value is not None:
                args.append(f"{label}: {value}")
        return "RateCard(" + ", ".join(args) + ")"

    flash = rates["google/gemini-3.8-flash"]
    require(all(rates[k] == flash for k in rates if k.startswith("google/")), "Flash routes diverged")
    date, promo = flash[1]
    lines = [
        "// Generated by scripts/pricing.py from Pricing/models-dev.json. Do not edit.",
        f"// models.dev {COMMIT} (MIT). USD per million standard text tokens.",
        "nonisolated enum StandardRates {",
        f'    static let revision = "v2-{revision}"',
        f'    static let flashChange = {date}.0',
        f'    static let promotionalFlash = {card(promo)}',
        f'    static let standardFlash = {card(flash[0][0])}',
        "    static let prices: [String: RemoteRate] = [",
    ]
    long_writes = []
    for key, (prices, promotion) in rates.items():
        name = key.split("/")[1]
        if promotion:
            continue
        base = card(prices[0])
        if len(prices) == 1:
            lines.append(f'        "{name}": RemoteRate(base: {base}),')
        else:
            lines += [f'        "{name}": RemoteRate(', f'            base: {base},',
                      '            tiers: [']
            lines += [f'                {n}: {card(row)},' for n, row in prices.items() if n]
            if len(prices) == 2:
                lines[-1] = lines[-1].rstrip(',')
            lines.append('            ]),')
        if len(prices[0]) == 6:
            tiers = ", ".join(f"{n}: {row[5]}" for n, row in prices.items())
            long_writes.append(f'        "{name}": [{tiers}],')
    lines += ['    ]', '    static let twelveHour: [String: [Int: Double]] = [', *long_writes, '    ]', '}']
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--extract", type=Path, help="read the pinned source archive and print the input JSON")
    parser.add_argument("--check", action="store_true", help="verify the checked-in generated Swift file")
    args = parser.parse_args()
    if args.extract:
        data = extract(args.extract)
        compile_rates(data)
        print(json.dumps({k: v for k, v in data.items() if k != "models"}, indent=2)[:-2] + ',\n  "models": {')
        print(",\n".join(f'    "{k}": {json.dumps(v, sort_keys=True)}' for k, v in data["models"].items()))
        print("  }\n}")
    else:
        swift = generate(json.loads(INPUT.read_text()))
        if args.check:
            require(OUTPUT.read_text() == swift, "regenerate Core/StandardRates.swift")
        else:
            print(swift, end="")
