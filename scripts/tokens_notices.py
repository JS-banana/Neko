"""Group identical license files from the locked dependencies of the built Mac slices."""
import json
from pathlib import Path
import subprocess
import sys

packages = {}
for target in sys.argv[1:]:
    manifest = subprocess.check_output([
        "cargo", "metadata", "--manifest-path", "Tokens/Cargo.toml", "--format-version=1",
        "--locked", "--offline", "--filter-platform", target,
    ])
    for package in json.loads(manifest)["packages"]:
        if package["name"] not in ("neko-tokens", "tokens-core"):
            packages[package["id"]] = package

groups = {}
for package in sorted(packages.values(), key=lambda item: (item["name"], item["version"])):
    root = Path(package["manifest_path"]).parent
    notices = sorted(p for p in root.iterdir() if p.is_file() and
                     p.name.lower().startswith(("license", "copying", "copyright", "notice")))
    if not notices:
        raise ValueError(f"Missing license for {package['name']}")
    for notice in notices:
        text = notice.read_text(encoding="utf-8").strip()
        groups.setdefault(text, []).append(f"{package['name']} {package['version']}")

print("neko-tokens • Rust dependencies\n")
for text, names in groups.items():
    print(", ".join(names), text, "", sep="\n\n")

# MPL-covered registry crates distribute executable code with a source locator.
for package in sorted(packages.values(), key=lambda item: (item["name"], item["version"])):
    if (package.get("license") == "MPL-2.0"
            and package.get("source") == "registry+https://github.com/rust-lang/crates.io-index"):
        name, version = package["name"], package["version"]
        print(f"{name} {version} (MPL-2.0) — corresponding crate source:\n"
              f"https://static.crates.io/crates/{name}/{name}-{version}.crate\n")
