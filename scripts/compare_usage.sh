#!/bin/bash
# Offline, synthetic inputs only. Run from the repository root with the
# pinned Tokscale source archive described in docs/UPSTREAM.md.
set -euo pipefail
archive=${1:?Pass the Tokscale 859b7af source tar.gz}
revision=859b7af80110213ad1434298e35fe6da0b8c2059
checksum=6e4e0eeb7e57409a4da71ea24ffab1cb62a5fdcd0b08b972b16448393a6f508a
if [[ $(shasum -a 256 < "$archive" | cut -d' ' -f1) != "$checksum" ]]; then
    echo "Unexpected Tokscale archive" >&2
    exit 1
fi
out=$(mktemp -d "${TMPDIR%/}/Neko-B1.XXXXXX")
echo "Replay directory: $out"
export CARGO_NET_OFFLINE=true
mkdir "$out/home"
TEST_RUNNER_TZ=Asia/Taipei TEST_RUNNER_NEKO_REPLAY_DIR="$out" make test

# Compile the same probe against each unmodified locked dependency graph.
export CARGO_PROFILE_DEV_DEBUG=0
cache="$PWD/.build/upstream/compare"
cargo build --offline --locked --manifest-path Tokens/Cargo.toml --example pricing_probe \
    --target-dir "$cache/tokens"
cp "$cache/tokens/debug/examples/pricing_probe" "$out/tokens"

src="tokscale-$revision"
tar -xzf "$archive" -C "$out" "$src/Cargo.lock" "$src/Cargo.toml" "$src/crates"
cargo build --offline --locked -p tokscale-core --manifest-path "$out/$src/Cargo.toml" \
    --target-dir "$cache/tokscale" --message-format=json > "$out/build.jsonl"
# Use the dependency and proc-macro paths reported by this build of Cargo.
python3 - "$out" <<'PYTHON'
import json
from pathlib import Path
import subprocess
import sys

out = Path(sys.argv[1])
flags = []
with (out / "build.jsonl").open() as artifacts:
    for item in map(json.loads, artifacts):
        for lib in map(Path, item.get("filenames", [])):
            if lib.suffix not in (".rlib", ".dylib"):
                continue
            flags.extend(["-L", str(lib.parent)])
            if item["target"]["name"] in ("serde_json", "tokscale_core"):
                name = "tokens_core" if item["target"]["name"] == "tokscale_core" else "serde_json"
                flags.extend(["--extern", f"{name}={lib}"])
subprocess.run(["rustc", "--edition", "2021", "--cfg", "tokscale", *flags,
                "Tokens/examples/pricing_probe.rs", "-o", out / "tokscale"], check=True)
PYTHON

cd "$out"
for core in tokens tokscale; do
    env -i PATH=/usr/bin:/bin HOME="$out/home" TZ=Asia/Taipei NEKO_REPLAY_DIR="$out" \
        /usr/bin/sandbox-exec -D REAL_HOME="$HOME" \
        -p '(version 1)(allow default)(deny network*)(deny file-read* file-write* (subpath (param "REAL_HOME")))' \
        "$out/$core" > "$core.log" 2> "$core.fields"
    sed '/^file,/,$d' "$core.log" > "$core.prices.csv"
    sed -n '/^file,/,$p' "$core.log" > "$core.sessions.csv"
done
echo "Compare *.neko.csv, *.sessions.csv, *.prices.csv and *.fields in $out"
