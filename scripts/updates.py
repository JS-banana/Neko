#!/usr/bin/env python3
"""Build the local Mac package or sign its exact ZIP and appcast. Never uploads."""
import argparse
import base64
from contextlib import contextmanager
import hashlib
import html
import os
from pathlib import Path, PurePosixPath
import plistlib
import re
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[1]
CONFIG = plistlib.loads((ROOT / "Config/Updates.plist").read_bytes())
BUNDLE = "io.github.js-banana.neko"
REPO = "JS-banana/Neko"
FEED = f"https://raw.githubusercontent.com/{REPO}/mac-updates/appcast.xml"
APP = "Neko.app"
ZIP = "Neko-macOS.zip"
SDK_VERSION = "2.11.0"
SDK_SHA256 = "34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e"
ARCHS = ("arm64", "x86_64")
NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", NS)
SU = "{" + NS + "}"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


@contextmanager
def distribution():
    """Always extract tools and framework from the verified upstream archive."""
    cache = ROOT / ".build/sparkle"
    cache.mkdir(parents=True, exist_ok=True)
    archive = cache / f"Sparkle-{SDK_VERSION}.tar.xz"
    with tempfile.TemporaryDirectory(dir=cache) as directory:
        sdk = Path(directory)
        if not archive.is_file() or digest(archive) != SDK_SHA256:
            url = f"https://github.com/sparkle-project/Sparkle/releases/download/{SDK_VERSION}/{archive.name}"
            target = sdk / archive.name
            run("curl", "-q", "-fsSL", "--retry", "3", "--max-time", "180", "--proto", "=https",
                "--proto-redir", "=https", "-o", target, url)
            require(digest(target) == SDK_SHA256, "Sparkle download checksum mismatch")
            target.replace(archive)
        run("tar", "-xf", archive, "-C", sdk, "./Sparkle.framework", "./bin", "./LICENSE")
        run("codesign", "--verify", "--all-architectures", "--deep", "--strict", sdk / "Sparkle.framework")
        yield sdk


def verify_code(app, expected_hashes):
    helper = app / "Contents/Helpers/Update.app"
    run("codesign", "--verify", "--deep", "--all-architectures", "--strict", app)
    for target in (app, helper):
        binary = target / "Contents/MacOS" / ("Neko" if target == app else "Update")
        image = binary.read_bytes()
        require(not any(path in image for path in (os.fsencode(ROOT), b"/Users/", b"/var/folders/", b"/DerivedData/Build/")),
                "The shipped executable contains a local build path")
        for arch in ARCHS:
            report = run("codesign", "-dvvvvvv", "--arch", arch, target)
            details = report.stderr + report.stdout
            require("Signature=adhoc" in details and "runtime" in details and "Authority=" not in details,
                    f"Expected ad hoc runtime: {target}")
            if target == helper:
                allowed = set(re.findall(r"\[Data\] ([0-9a-f]{40})\b", details))
                require("Has Library Load Constraints" in details and allowed == expected_hashes,
                        "The helper must restrict library loading to the pinned Sparkle binaries")
        raw = run("codesign", "-d", "--entitlements", ":-", target).stdout
        entitlements = plistlib.loads(raw.encode()) if raw.strip() else {}
        expected = {"com.apple.security.cs.disable-library-validation": True} if target == helper else {}
        require(entitlements == expected, f"Unexpected entitlements in {target}")
    host_libraries = run("otool", "-L", app / "Contents/MacOS/Neko").stdout
    require("Sparkle.framework/" not in host_libraries, "Only the helper may load Sparkle")


def embed_helper(app, sdk):
    tools = app / "Contents/Helpers/Update.app/Contents"
    for name in ("MacOS", "Frameworks", "Resources"):
        (tools / name).mkdir(parents=True, exist_ok=True)
    run("ditto", sdk / "Sparkle.framework", tools / "Frameworks/Sparkle.framework")
    shutil.copyfile(sdk / "LICENSE", tools / "Resources/Sparkle-LICENSE")
    shutil.copyfile(ROOT / "MacUpdater/Info.plist", tools / "Info.plist")
    run("xcrun", "clang", "-arch", "arm64", "-arch", "x86_64", "-mmacosx-version-min=15.0",
        "-fobjc-arc", "-O2", "-F", sdk, "-framework", "Sparkle", "-framework", "AppKit",
        "-Wl,-rpath,@executable_path/../Frameworks", ROOT / "MacUpdater/main.m", "-o", tools / "MacOS/Update")


def seal(app, sdk, settings):
    """Preserve the actual helper executable when re-signing an isolated rehearsal copy."""
    contents = app / "Contents"
    info_path = contents / "Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    require(info["CFBundleIdentifier"] == BUNDLE, "Use a Release build of Neko")
    helper = contents / "Helpers/Update.app"
    helper_plist = helper / "Contents/Info.plist"
    helper_info = plistlib.loads(helper_plist.read_bytes())
    require(helper_info["CFBundleIdentifier"] == BUNDLE + ".updater", "Invalid release helper")
    helper_info["CFBundleIdentifier"] = settings.get("CFBundleIdentifier", BUNDLE) + ".updater"
    helper_plist.write_bytes(plistlib.dumps(helper_info))
    framework = helper / "Contents/Frameworks/Sparkle.framework"
    require(digest(framework / "Sparkle") == digest(sdk / "Sparkle.framework/Sparkle"),
            "The helper must use the pinned Sparkle version")
    hashes = []
    for arch in ARCHS:
        details = run("codesign", "-dvvv", "--arch", arch, framework).stderr
        hashes.append(re.search(r"^CDHash=([0-9a-f]{40})$", details, re.MULTILINE)[1])
    constraint = sdk / "Sparkle.coderequirement"
    constraint.write_bytes(plistlib.dumps({"cdhash": {"$in": [bytes.fromhex(h) for h in hashes]}}))
    sign = ("codesign", "--force", "--sign", "-", "--timestamp=none", "--options", "runtime")
    run(*sign, "--entitlements", ROOT / "MacUpdater/Update.entitlements", "--library-constraint",
        constraint, "--enforce-constraint-validity", helper)
    info.update(settings)
    info_path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
    run(*sign, app)
    verify_code(app, set(hashes))


def check_info(info, expected=CONFIG):
    require(info.get("CFBundleIdentifier") == BUNDLE, "Invalid host identity")
    require("LSEnvironment" not in info, "Unexpected launch environment in release package")
    require(info.get("CFBundleExecutable") == "Neko" and info.get("CFBundleDisplayName") == "Neko",
            "Invalid host executable or display name")
    require(re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", info["CFBundleShortVersionString"]), "Invalid version")
    require(re.fullmatch("[1-9][0-9]*", info["CFBundleVersion"]), "Invalid build number")
    require(len(base64.b64decode(info["SUPublicEDKey"], validate=True)) == 32, "Invalid Sparkle public key")
    require(all(info.get(k) == v for k, v in expected.items()), "Mismatched Sparkle settings")
    for key in ("SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed", "SURequireFeedBundleIdentifier"):
        require(info.get(key) is True, f"Unsafe update configuration: {key}")


def source_revision():
    """Only a clean checkout without personal Xcode overrides can identify a release."""
    if not (ROOT / ".git").exists() or (ROOT / "Config/Local.xcconfig").exists():
        return None
    git = ("git", "-C", ROOT)
    if run(*git, "status", "--porcelain", "--untracked-files=normal").stdout:
        return None
    return run(*git, "rev-parse", "--verify", "HEAD").stdout.strip()


def check_revision(info):
    revision = source_revision()
    require(revision and info.get("NekoSourceRevision") == revision,
            "Build the candidate from the same clean source commit without Local.xcconfig")


def package(source, output):
    require(CONFIG["SUFeedURL"] == FEED, "Update repository mismatch")
    revision = source_revision()
    output.mkdir(parents=True, exist_ok=True)
    destination = output / APP
    require(not destination.is_symlink(), "Refusing to replace a symlink")
    require(not (output / "appcast.xml").exists(), "A signed feed already exists. Choose a new DIST.")
    if destination.exists():
        old_info = plistlib.loads((destination / "Contents/Info.plist").read_bytes())
        require(old_info["CFBundleIdentifier"] == BUNDLE, "Refusing to replace an unrelated app")
        binary = str(destination.resolve() / "Contents/MacOS/Neko")
        require(binary not in run("ps", "-axo", "comm=").stdout.splitlines(),
                "This output app is running. Choose a separate DIST.")
    with tempfile.TemporaryDirectory(dir=output) as directory, distribution() as sdk:
        stage = Path(directory)
        app = stage / APP
        run("ditto", source, app)
        embed_helper(app, sdk)
        settings = dict(CONFIG)
        if revision:
            settings["NekoSourceRevision"] = revision
        seal(app, sdk, settings)
        check_info(plistlib.loads((app / "Contents/Info.plist").read_bytes()))
        archive = stage / ZIP
        run("ditto", "-c", "-k", "--keepParent", app, archive)
        (stage / "SHA256SUMS").write_text(f"{digest(archive)}  {ZIP}\n", encoding="ascii")
        if destination.exists():
            destination.rename(stage / "previous.app")
        app.rename(destination)
        archive.replace(output / ZIP)
        (stage / "SHA256SUMS").replace(output / "SHA256SUMS")
    print(f"Verified universal ad hoc application and constrained updater: {destination}")


def sign_tool(tool, *args, test_key=None):
    """Use a project-scoped Keychain identity. Test seeds stay in the input pipe."""
    auth = ["--account", "tokenscope"] if test_key is None else ["--ed-key-file", "-"]
    result = subprocess.run([tool, *auth, *args], input=test_key, capture_output=True,
                            env={k: os.environ[k] for k in ("PATH", "HOME", "TMPDIR") if k in os.environ})
    # Never pass through diagnostics which could include malformed key material.
    require(result.returncode == 0, "Sparkle signing or verification failed. Check the project key and file.")
    return result.stdout.decode().strip()


def archive_info(archive, *, app_name=APP):
    require(archive.name == ZIP and not archive.is_symlink(), f"Expected a local {ZIP}")
    with zipfile.ZipFile(archive) as z:
        names = z.namelist()
        require(len(set(names)) == len(names) and all(
            name.startswith(app_name + "/") and ".." not in PurePosixPath(name).parts for name in names
        ), "Unexpected ZIP layout")
        require(z.testzip() is None, "Corrupt ZIP")
        info = plistlib.loads(z.read(f"{app_name}/Contents/Info.plist"))
        helper = plistlib.loads(z.read(f"{app_name}/Contents/Helpers/Update.app/Contents/Info.plist"))
        require(helper.get("CFBundleIdentifier") == info["CFBundleIdentifier"] + ".updater",
                "Helper and host identifiers do not match")
        return info


def verify_signature(public_key, signature, path):
    verify = subprocess.run(["xcrun", "swift", ROOT / "scripts/verify_update.swift", public_key,
                             signature, path], capture_output=True)
    require(verify.returncode == 0, "The signature does not match the public key or file")


def release_notes(version):
    changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    sections = re.split(r"^## (.+)$", changelog, flags=re.MULTILINE)
    require(len(sections) >= 3 and sections[1] == version and sections[2].strip(),
            "The first CHANGELOG.md section must describe the packaged version")
    return sections[2].strip()


def notes_html(notes):
    return "<p>" + html.escape(notes).replace("\n", "<br>") + "</p>"


def verified_channel(feed, public_key):
    """Verify the exact signed prefix in Sparkle 2.11's SPUExtractSignedFeed format."""
    data = feed.read_bytes()
    body, marker, block = data.rpartition(b"<!-- sparkle-signatures:\n")
    match = re.fullmatch(rb"edSignature: ([A-Za-z0-9+/=]+)\nlength: ([0-9]+)\n-->\s*", block)
    require(marker and match and len(body) == int(match[2]), "Missing or invalid signed appcast trailer")
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "body.xml"
        path.write_bytes(body)
        verify_signature(public_key, match[1].decode("ascii"), path)
    root = ET.fromstring(body)
    require(root.tag == "rss" and len(root.findall("channel")) == 1, "Invalid appcast")
    channel = root.find("channel")
    require(channel.findtext(SU + "bundleIdentifier") == BUNDLE, "Appcast is for another app")
    return channel


def verify_release(archive, tag, checksum, previous=None):
    """Read-only gate for a manually selected candidate. No signing identity or network access."""
    require(archive.name == ZIP and archive.is_file() and not archive.is_symlink(), f"Expected a local {ZIP}")
    require(checksum == digest(archive), "Selected release SHA-256 does not match the ZIP")
    require((archive.parent / "SHA256SUMS").read_text(encoding="ascii").strip() == f"{checksum}  {ZIP}",
            "Mismatched SHA256SUMS")
    key = CONFIG["SUPublicEDKey"]
    channel = verified_channel(archive.parent / "appcast.xml", key)
    items = channel.findall("item")
    require(len(items) == 1 and len(items[0].findall("enclosure")) == 1, "Expected a single release and archive")
    item = items[0]
    download = item.find("enclosure")
    require(download.get("url") == f"https://github.com/{REPO}/releases/download/{tag}/{ZIP}",
            "Mismatched release tag or archive URL")
    require(download.get("length") == str(archive.stat().st_size), "Incorrect archive length")
    verify_signature(key, download.get(SU + "edSignature", ""), archive)
    info = archive_info(archive)
    check_info(info)
    check_revision(info)
    version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    require(tag == f"v{version}", "Tag and packaged version differ")
    settings = (ROOT / "Config/Base.xcconfig").read_text(encoding="utf-8")
    for name, value in [("MARKETING_VERSION", version), ("CURRENT_PROJECT_VERSION", build),
                        ("MACOSX_DEPLOYMENT_TARGET", info["LSMinimumSystemVersion"])]:
        require(re.findall(rf"^{name}\s*=\s*(\S+)\s*$", settings, re.MULTILINE) == [value],
                f"Incorrect source setting: {name}")
    require(info["SUFeedURL"] == FEED and item.findtext(SU + "shortVersionString") == version
            and item.findtext(SU + "version") == build
            and item.findtext(SU + "minimumSystemVersion") == info["LSMinimumSystemVersion"],
            "Appcast and ZIP metadata differ")
    require(item.findtext("description") == notes_html(release_notes(version)), "Release notes differ")
    if previous:
        old = verified_channel(previous, key).findall("item")
        require(old and all(int(build) > int(entry.findtext(SU + "version")) for entry in old),
                "Build number must strictly increase")
    return version, build


def write_feed(signer, archive, destination, info, download, *, notes="", previous=None, test_key=None):
    """Sign and verify before replacing anything. A given build is immutable."""
    version = info["CFBundleShortVersionString"]
    build = info["CFBundleVersion"]
    bundle = info["CFBundleIdentifier"]
    if previous is not None:
        sign_tool(signer, "--verify", previous, test_key=test_key)
        channel = ET.parse(previous).find("channel")
        require(channel.findtext(SU + "bundleIdentifier") == bundle, "Appcast is for another app")
        old_build = max(int(item.findtext(SU + "version")) for item in channel.findall("item"))
        require(int(build) >= old_build, "Refusing an update feed downgrade")

    signature = sign_tool(signer, "-p", archive, test_key=test_key)
    verify_signature(info["SUPublicEDKey"], signature, archive)
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Neko"
    ET.SubElement(channel, SU + "bundleIdentifier").text = bundle
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Neko {version}"
    ET.SubElement(item, SU + "version").text = build
    ET.SubElement(item, SU + "shortVersionString").text = version
    ET.SubElement(item, SU + "minimumSystemVersion").text = info["LSMinimumSystemVersion"]
    if notes:
        ET.SubElement(item, "description").text = notes_html(notes)
    ET.SubElement(item, "enclosure", {
        "url": download,
        "length": str(archive.stat().st_size),
        "type": "application/octet-stream",
        SU + "edSignature": signature,
    })
    with tempfile.TemporaryDirectory(dir=destination.parent) as d:
        feed = Path(d) / "appcast.xml"
        ET.ElementTree(rss).write(feed, encoding="utf-8", xml_declaration=True)
        sign_tool(signer, "-p", feed, test_key=test_key)
        sign_tool(signer, "--verify", feed, test_key=test_key)
        if previous is not None and int(build) == old_build:
            require(previous.read_bytes() == feed.read_bytes(), "Refusing to rewrite an existing build")
        try:
            # Never replace an accepted feed, even when --previous names a separate file.
            os.link(feed, destination)
        except FileExistsError:
            require(not destination.is_symlink() and destination.read_bytes() == feed.read_bytes(),
                    "Refusing to rewrite an existing build. Choose a new DIST.")


def feed(archive, previous):
    info = archive_info(archive)
    check_info(info)
    check_revision(info)
    require(info["SUFeedURL"] == FEED, "Unexpected feed URL")
    require((archive.parent / "SHA256SUMS").read_text().strip() == f"{digest(archive)}  {ZIP}",
            "Release ZIP changed after packaging")
    version = info["CFBundleShortVersionString"]
    destination = archive.parent / "appcast.xml"
    if previous is None and destination.exists():
        previous = destination
    notes = release_notes(version)
    with distribution() as sdk:
        write_feed(sdk / "bin/sign_update", archive, destination, info,
                   f"https://github.com/{REPO}/releases/download/v{version}/{ZIP}",
                   previous=previous, notes=notes)
    print(f"Signed ZIP and local appcast for {version} ({info['CFBundleVersion']}): {destination}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    build = commands.add_parser("package")
    build.add_argument("source", type=Path)
    build.add_argument("output", type=Path)
    publish = commands.add_parser("feed")
    publish.add_argument("archive", type=Path)
    publish.add_argument("--previous", type=Path, help="Previously signed stable appcast, if any.")
    check = commands.add_parser("verify-release")
    check.add_argument("archive", type=Path)
    check.add_argument("--tag", required=True)
    check.add_argument("--sha256", required=True)
    check.add_argument("--previous", type=Path)
    args = parser.parse_args()
    if args.command == "package":
        package(args.source, args.output)
    elif args.command == "verify-release":
        version, build = verify_release(args.archive, args.tag, args.sha256, args.previous)
        print(f"Verified Neko {version} ({build}), archive, checksum and signed appcast")
    else:
        feed(args.archive, args.previous)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as exc:
        raise SystemExit(exc.stderr or str(exc)) from exc
    except (OSError, ValueError, KeyError, ET.ParseError, zipfile.BadZipFile) as exc:
        raise SystemExit(str(exc)) from exc
