#!/usr/bin/env python3
"""Prepare private GitHub drafts and validate a human-published Latest release. Never publish."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

import updates as u
from updates import require

API = f"repos/{u.REPO}"
MARKER = re.compile(r"<!-- neko-ci:(\d+):(\d+) -->")
OLD_DRAFT_INSTALLERS = {u.LEGACY_ZIP, "Neko-macOS-universal.dmg"}


def gh(*args, payload=None):
    # Keep API responses and credentials out of failure logs.
    result = subprocess.run(["gh", *args], input=json.dumps(payload) if payload else None,
                            text=True, capture_output=True)
    require(result.returncode == 0, f"GitHub {args[0]} failed: {result.stderr.strip()}")
    return result.stdout


def api(path, method="GET", payload=None):
    args = ("--input", "-") if payload else ()
    return json.loads(gh("api", "-X", method, API + "/" + path, *args, payload=payload))


def next_version(version, build, published, previous_build):
    current = u.version_parts(version)
    major, minor, patch = u.version_parts(published)
    if current <= (major, minor, patch):
        version = f"{major}.{minor}.{patch + 1}"
    return version, str(max(int(build), int(previous_build) + 1))


def latest():
    release = api("releases/latest")
    tag = release["tag_name"]
    require(not release["draft"] and not release["prerelease"] and tag.startswith("v"),
            "Expected a published stable release")
    u.version_parts(tag[1:])
    return release


def plan():
    # Use the released app's build number, including any previous automatic patch bump.
    tag = latest()["tag_name"]
    version = tag[1:]
    archive = u.LEGACY_ZIP if u.version_parts(version) < (0, 4, 0) else u.asset_names(version).zip
    with tempfile.TemporaryDirectory() as temp:
        gh("release", "download", tag, "--repo", u.REPO, "--pattern", archive, "--dir", temp)
        info = u.archive_info(Path(temp) / archive, legacy=True)
        u.check_info(info)
        require("v" + info["CFBundleShortVersionString"] == tag, "Latest ZIP and version differ")
        version, build, _ = u.build_settings()
        return next_version(version, build, tag[1:], info["CFBundleVersion"])


def asset_hashes(folder, names):
    return {name: "sha256:" + u.digest(folder / name) for name in names}


def check_uploaded(release, hashes):
    assets = release["assets"]
    require(len(assets) == len(hashes) and all(a["state"] == "uploaded" for a in assets)
            and {a["name"]: a["digest"] for a in assets} == hashes,
            "GitHub assets differ from the verified candidate")


def check_draft(release, tag):
    require(release["draft"] and not release["prerelease"] and release["tag_name"] == tag,
            "Refusing to change a public or unrelated release")
    require(release["author"]["login"] == "github-actions[bot]" and MARKER.search(release["body"] or ""),
            "Refusing to replace a hand-written draft")
    allowed = set(u.asset_names(tag[1:]))
    if tag == "v0.4.0":
        allowed.update(OLD_DRAFT_INSTALLERS)
    require(all(a["name"] in allowed for a in release["assets"]), "Draft contains custom assets")


def verify_draft_assets(endpoint, tag, sha, hashes):
    """Retire the old 0.4.0 filenames only after every replacement has been verified."""
    saved = api(endpoint)
    while True:
        check_draft(saved, tag)
        require(saved["target_commitish"] == sha, "Draft source changed during upload")
        current = [a for a in saved["assets"] if a["name"] in hashes]
        check_uploaded({"assets": current}, hashes)
        old = next((a for a in saved["assets"] if a["name"] in OLD_DRAFT_INSTALLERS), None)
        if not old:
            return saved
        asset_id = int(old["id"])
        gh("api", "-X", "DELETE", f"{API}/releases/assets/{asset_id}")
        saved = api(endpoint)
        require(all(a["id"] != asset_id for a in saved["assets"]), "Old draft asset was not removed")


def draft(folder):
    sha = os.environ["GITHUB_SHA"]
    require(os.environ["GITHUB_EVENT_NAME"] == "push" and sha == u.source_revision(),
            "Only a clean main push can prepare a draft")
    names, info = u.check_assets(folder)
    hashes = asset_hashes(folder, names)
    u.check_revision(info)
    version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    tag = "v" + version
    if api("git/ref/heads/main")["object"]["sha"] != sha:
        print("Skipped superseded main commit")
        return
    if u.version_parts(latest()["tag_name"][1:]) >= u.version_parts(version):
        print("Skipped an already published version")
        return
    # Do not create or move a public tag. GitHub creates it when a human publishes.
    require(not any(r["ref"] == "refs/tags/" + tag for r in api("git/matching-refs/tags/" + tag)),
        "Release tag already exists")
    runs = (int(os.environ["GITHUB_RUN_ID"]), int(os.environ["BUILD_ATTEMPT"]))
    marker = f"<!-- neko-ci:{runs[0]}:{runs[1]} -->"
    notes = u.release_notes(version)
    body = (f"{notes}\n\n## Install\n\nOpen `{names.dmg}` and drag `Neko.app` to Applications. "
            f"Alternatively, unzip `{names.zip}`. Both run on Apple silicon and Intel Macs with "
            f"macOS {info['LSMinimumSystemVersion']} or later. See `{names.manifest}` for build details "
            f"and `{names.sums}` for checksums.\n\nThis build is ad hoc signed and has not been notarized "
            "by Apple. If macOS blocks the first launch, verify the source and follow "
            "[Apple's guidance](https://support.apple.com/102445)."
            f"\n\nLicense: AGPL-3.0-only · [Corresponding source (exact build revision)](https://github.com/{u.REPO}/tree/{sha})\n"
            f"\nBuild {build} · [CI run](https://github.com/{u.REPO}/actions/runs/{runs[0]})\n\n{marker}")
    payload = {"tag_name": tag, "target_commitish": sha, "name": "Neko " + tag, "body": body}
    # GET /releases/tags/{tag} can miss a draft. Use the authenticated list.
    pages = json.loads(gh("api", "--paginate", "--slurp", API + "/releases?per_page=100"))
    existing = [r for page in pages for r in page if r["tag_name"] == tag]
    require(len(existing) <= 1, "Ambiguous release tag")
    if existing:
        release = api(f"releases/{existing[0]['id']}")
        check_draft(release, tag)
        if release["target_commitish"] == sha and marker in release["body"] and {
                a["name"]: a.get("digest") for a in release["assets"]} == hashes:
            check_uploaded(release, hashes)
            print("Draft already prepared for this build")
            return
        release = api(f"releases/{release['id']}", "PATCH", payload)
    else:
        release = api("releases", "POST", {**payload, "draft": True, "prerelease": False})
    endpoint = f"releases/{release['id']}"
    if re.fullmatch(r"untagged-[0-9a-f]+", release.get("tag_name") or "") and release["draft"]:
        release = api(endpoint, "PATCH", payload)
    check_draft(release, tag)
    require(release["target_commitish"] == sha, "Draft source mismatch")
    gh("release", "upload", tag, "--repo", u.REPO, "--clobber", *(str(folder / n) for n in names))
    saved = verify_draft_assets(endpoint, tag, sha, hashes)
    require(saved["target_commitish"] == sha and saved["body"].replace("\r\n", "\n").strip() == body,
            "Draft or source changed during upload")
    check_uploaded(saved, hashes)
    print(f"Draft ready: {saved['html_url']}")


def check_run(run, sha):
    require(run["event"] == "push" and run["head_branch"] == "main" and run["head_sha"] == sha
            and run["head_repository"]["full_name"] == u.REPO and run["conclusion"] == "success"
            and run["path"] == ".github/workflows/macOS.yml", "No matching successful main build")


def verify_public(folder):
    release = latest()
    requested = os.environ.get("RELEASE_ID")
    if requested and str(release["id"]) != requested:
        print("Release is not Latest, keeping the current feed")
        return
    tag = release["tag_name"]
    marker = MARKER.search(release["body"] or "")
    require(marker, "Missing CI receipt in release notes")
    sha = u.run("git", "rev-parse", "--verify", f"refs/tags/{tag}^{{commit}}").stdout.strip()
    u.run("git", "merge-base", "--is-ancestor", sha, "origin/main")
    check_run(api(f"actions/runs/{marker[1]}/attempts/{marker[2]}"), sha)
    folder.mkdir()
    # A release editor can change assets. Only sign bytes retained by the trusted build.
    gh("run", "download", marker[1], "--repo", u.REPO, "--name", "Neko-macOS-" + marker[2],
       "--dir", str(folder))
    names, info = u.check_assets(folder)
    hashes = asset_hashes(folder, names)
    check_uploaded(release, hashes)
    require(info.get("NekoSourceRevision") == sha and tag == "v" + info["CFBundleShortVersionString"],
            "Tag, source and candidate must match")
    with tempfile.TemporaryDirectory() as public:
        for name in names:
            url = f"https://github.com/{u.REPO}/releases/download/{tag}/{name}"
            u.run("curl", "-q", "-fsSL", "--proto", "=https", "--proto-redir", "=https", "--retry", "5",
                  "--retry-all-errors", "--max-time", "120", url, "-o", Path(public) / name)
        require(asset_hashes(Path(public), names) == hashes, "Public downloads differ from CI")
    previous = folder / "previous.xml"
    previous.write_bytes(subprocess.check_output(["git", "show", "origin/mac-updates:appcast.xml"]))
    channel = u.verified_channel(previous, u.CONFIG["SUPublicEDKey"])
    last = max(int(i.findtext(u.SU + "version")) for i in channel.findall("item"))
    build = int(info["CFBundleVersion"])
    if last == build:
        item = channel.find("item/enclosure")
        require(item.get("url") == f"https://github.com/{u.REPO}/releases/download/{tag}/{names.zip}",
                "Another release has this build")
        u.verify_signature(u.CONFIG["SUPublicEDKey"], item.get(u.SU + "edSignature", ""), folder / names.zip)
        print("Feed already current")
        return
    require(build > last, "Refusing a feed downgrade")
    require(latest()["id"] == release["id"], "Latest moved during verification")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a") as out:
        print(f"sha={sha}\ntag={tag}\nbuild={build}\narchive={names.zip}\nchecksum={u.digest(folder / names.zip)}", file=out)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["plan", "draft", "verify-public"])
    parser.add_argument("folder", type=Path, nargs="?")
    args = parser.parse_args()
    require(os.environ["GITHUB_REPOSITORY"] == u.REPO and os.environ["GITHUB_REF"] == "refs/heads/main",
            "Expected the upstream main branch")
    if args.command == "plan":
        version, build = plan()
        with Path(os.environ["GITHUB_ENV"]).open("a") as out:
            print(f"NEKO_RELEASE_VERSION={version}\nNEKO_RELEASE_BUILD={build}", file=out)
    elif args.folder is None:
        parser.error("supply the release folder")
    elif args.command == "draft":
        draft(args.folder)
    else:
        verify_public(args.folder)


if __name__ == "__main__":
    main()
