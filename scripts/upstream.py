"""Read-only upstream drift reports. No local usage or credentials are inputs."""
import argparse
import hashlib
import io
import json
import re
import subprocess
import sys
import tarfile
from datetime import datetime, timezone

from pricing import INPUT, KEYS, MODELS, ROOT, compile_rates, project, require

CORES = {
    "tokens": ("missuo/tokens", "3f1f8db1874a9e63355358a831f8b8335e055ec1", "cli/tokens-core/"),
    "tokscale": ("junhoyeo/tokscale", "859b7af80110213ad1434298e35fe6da0b8c2059", "crates/tokscale-core/"),
}
PROVIDERS = {*MODELS, "deepseek", "zai", "minimax", "tencent", "qwen"}


def download(url):
    return subprocess.run(
        ["curl", "-q", "-fsSL", "--proto", "=https", "--proto-redir", "=https",
         "--max-filesize", "100000000", "--max-time", "75", "--retry", "2", url],
        stdout=subprocess.PIPE, check=True).stdout


def digest(value):
    return hashlib.sha256(value).hexdigest()[:16]


def feeds(router, dev):
    result = {}
    for item in router["data"]:
        key = "router/" + item["id"]
        require(key not in result and {"prompt", "completion"} <= item["pricing"].keys(), key)
        result[key] = item["pricing"]
    require(result, "empty OpenRouter response")
    for vendor in PROVIDERS.intersection(dev):
        for name, model in dev[vendor]["models"].items():
            result[f"dev/{vendor}/{name}"] = model.get("cost")
    require(any(k.startswith("dev/") for k in result), "empty models.dev response")
    return {k: digest(json.dumps(v, sort_keys=True).encode()) for k, v in sorted(result.items())}


def compare(before, after):
    result = {}
    for key in sorted(before.keys() | after.keys()):
        if key not in after:
            result[key] = "removed"
        elif key not in before:
            result[key] = "added"
        elif before[key] != after[key]:
            result[key] = "changed"
    return result


def prices(fetch):
    baseline = json.loads((ROOT / "Pricing/feeds.json").read_text())
    router = json.loads(fetch("https://openrouter.ai/api/v1/models"))
    dev = json.loads(fetch("https://models.dev/api.json"))
    changes = compare(baseline["models"], feeds(router, dev))
    report = {"v1": changes, "v2": {}, "review": "Verify feed changes and effective dates with the supplier."}
    current = json.loads(INPUT.read_text())
    old = compile_rates(current)
    for provider in sorted(MODELS):
        data = json.loads(fetch(f"https://models.dev/experimental/v2.0/providers/{provider}.json"))
        require(data["id"] == provider, f"wrong provider: {provider}")
        for key in KEYS:
            vendor, model = key.split("/")
            if vendor != provider:
                continue
            require(model in data["models"], f"missing v2 model: {key}")
            item = data["models"][model]
            require(item["id"] == model, f"wrong model: {key}")
            current["models"][key] = project({"schema": 2, **item})
    for key, value in compile_rates(current).items():
        if old[key] != value:
            report["v2"][key] = {"previous": old[key], "candidate": value}
    # A model can be intentionally retired. Do not classify a disappearance as
    # a price change or auto-approve an incomplete response.
    if "removed" in changes.values():
        report["review"] = "Missing models: check source completeness and confirmed retirements before activation."
    return report


def core_files(archive, root):
    workspace = "cli/" if root.startswith("cli/") else ""
    files = {}
    with tarfile.open(fileobj=io.BytesIO(archive), mode="r:gz") as bundle:
        for item in bundle:
            path = item.name.partition("/")[2]
            if not item.isfile() or not (path in ("LICENSE", workspace + "Cargo.lock", workspace + "Cargo.toml",
                                                 root + "Cargo.toml") or path.startswith(root + "src/")):
                continue
            require(item.size < 8_000_000 and path not in files, "invalid or duplicate source file")
            with bundle.extractfile(item) as stream:
                files[path] = digest(stream.read())
    for name in ("LICENSE", workspace + "Cargo.lock", root + "src/lib.rs", root + "src/sessions/gemini.rs",
                 root + "src/pricing/lookup.rs"):
        require(name in files, "incomplete source archive: " + name)
        revision = bundle.pax_headers.get("comment", "")
        require(re.fullmatch("[0-9a-f]{40}", revision), "archive has no source revision")
    return revision, files


def cores(fetch):
    report = {}
    for name, (repo, revision, root) in CORES.items():
        url = f"https://codeload.github.com/{repo}/tar.gz/"
        base, before = core_files(fetch(url + revision), root)
        require(base == revision, "wrong source archive")
        candidate = fetch(url + "HEAD")
        head, after = core_files(candidate, root)
        changes = compare(before, after)
        report[name] = {
            "from": revision, "to": head, "candidateArchive": digest(candidate), "files": changes,
            "gemini": root + "src/sessions/gemini.rs" in changes,
            "review": "Replay B1, check helper, lockfile and licenses. Never upgrade automatically.",
        }
    return report


def report(kind, fetch):
    result = {"checkedUTC": datetime.now(timezone.utc).isoformat(), "kind": kind}
    try:
        result["report"] = (prices if kind == "prices" else cores)(fetch)
    except subprocess.CalledProcessError as exc:
        result["unavailable"] = exc.cmd[-1]
    except (ValueError, KeyError, TypeError, AttributeError, tarfile.TarError, EOFError) as exc:
        result["incomplete"] = str(exc)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=["prices", "cores"])
    args = parser.parse_args()
    result = report(args.kind, download)
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0 if "report" in result else 1


if __name__ == "__main__":
    sys.exit(main())
