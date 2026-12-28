#!/usr/bin/env python3
"""Offline distribution checks. No real update key or publishing credentials."""
import argparse
import base64
from datetime import datetime, timezone
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import plistlib
import re
import secrets
import sqlite3
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET
import zipfile

import release as r
import updates as u

PREVIOUS_APP = "Neko Monitor.app"


def ephemeral_pair():
    seed = base64.b64encode(secrets.token_bytes(32)) + b"\n"
    source = """
import CryptoKit
import Foundation
let seed = Data(base64Encoded:readLine()!)!
let key = try Curve25519.Signing.PrivateKey(rawRepresentation:seed)
print(key.publicKey.rawRepresentation.base64EncodedString())
"""
    public = subprocess.run(["xcrun", "swift", "-e", source], input=seed, check=True,
                            capture_output=True).stdout.decode().strip()
    return seed, public


class PackageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.info = u.archive_info(ARCHIVE)
        cls.names = u.asset_names(cls.info["CFBundleShortVersionString"])
        u.check_info(cls.info)
        cls.distribution = u.distribution()
        cls.sdk = cls.distribution.__enter__()
        cls.addClassCleanup(cls.distribution.__exit__, None, None, None)
        cls.signer = cls.sdk / "bin/sign_update"
        cls.seed, cls.public = ephemeral_pair()
        # PR/local builds retain the configured version after an automatic patch.
        # Replay its actual notes in the offline tests; never override a planned release.
        version = cls.info["CFBundleShortVersionString"]
        if not os.environ.get("NEKO_RELEASE_VERSION") and version == u.build_settings()[0]:
            text = u.CHANGELOG.read_text(encoding="utf-8")
            configured = u.version_parts(version)
            for index, heading in enumerate(re.finditer(r"^## (.+)$", text, re.MULTILINE)):
                current = u.version_parts(heading[1])
                if index and current == configured:
                    changelog = patch.object(u, "CHANGELOG")
                    changelog.start().read_text.return_value = text[heading.start():]
                    cls.addClassCleanup(changelog.stop)
                if current[:2] != configured[:2] or current <= configured:
                    break

    def test_shipped_bundle(self):
        self.assertEqual(u.APP, "Neko.app")
        self.assertEqual(self.info["SUFeedURL"], u.FEED)
        if revision := u.source_revision():
            self.assertEqual(self.info.get("NekoSourceRevision"), revision)
        self.assertTrue(self.info["SUEnableAutomaticChecks"])
        self.assertFalse(self.info["SUAutomaticallyUpdate"])
        self.assertFalse(self.info["SUEnableSystemProfiling"])
        u.check_assets(ARCHIVE.parent)
        with tempfile.TemporaryDirectory() as work:
            u.run("ditto", "-x", "-k", ARCHIVE, work)
            app = Path(work) / u.APP
            u.verify_dmg(ARCHIVE.parent / self.names.dmg, app)
            u.verify_license(app, self.info.get("NekoSourceRevision"))
            parser = app / "Contents/Helpers/neko-tokens"
            rust_notices = (app / "Contents/Resources/TokensNotices.txt").read_text()
            self.assertIn("serde_json", rust_notices)
            # verify_dmg above compares the entire mounted app with this ZIP.
            self.assertIn("option-ext 0.2.0 (MPL-2.0) — corresponding crate source:\n"
                          "https://static.crates.io/crates/option-ext/option-ext-0.2.0.crate",
                          rust_notices)
            self.assertEqual(set(u.run("lipo", "-archs", parser).stdout.split()), set(u.ARCHS))
            self.assertNotIn(b"/Users/", parser.read_bytes())
            for arch in u.ARCHS:
                self.assertIn("runtime", u.run("codesign", "-dvvv", "--arch", arch, parser).stderr)
            sample = Path(work) / "session-example.jsonl"
            sample.write_text('{"id":"example","model":"gemini-3.8-flash","type":"gemini",'
                              '"timestamp":"2026-05-01T00:01:00Z","content":"PRIVATE_FIXTURE",'
                              '"tokens":{"input":20,"cached":5,"output":2,"thoughts":3,"total":25}}')
            requests = [sample, Path(work) / "missing.jsonl", sample]
            output = subprocess.run([parser], input="".join(json.dumps(str(p)) + "\n" for p in requests),
                                    check=True, text=True, capture_output=True, timeout=30).stdout
            self.assertNotIn("PRIVATE_FIXTURE", output)
            self.assertNotIn(str(sample), output)
            [row], missing, repeated = map(json.loads, output.splitlines())
            self.assertIsNone(missing)
            self.assertEqual(repeated, [row])
            self.assertEqual((row["input"], row["read"], row["output"], row["reasoning"]), (15, 5, 2, 3))
            helper = app / "Contents/Helpers/Update.app"
            original = self.sdk / "Sparkle.framework"
            actual = helper / "Contents/Frameworks/Sparkle.framework"
            self.assertEqual(u.digest(actual / "Sparkle"), u.digest(original / "Sparkle"))
            self.assertTrue((helper / "Contents/Resources/Sparkle-LICENSE").is_file())
            helper_info = plistlib.loads((helper / "Contents/Info.plist").read_bytes())
            self.assertEqual(helper_info.get("CFBundleName"), "Neko Updater")
            self.assertEqual(helper_info.get("CFBundleDisplayName"), "Neko Updater")
            for lang, expected_name in [("en", "Neko Updater"), ("zh-Hans", "Neko 更新"), ("zh-Hant", "Neko 更新")]:
                strings_path = helper / f"Contents/Resources/{lang}.lproj/InfoPlist.strings"
                self.assertTrue(strings_path.is_file(), f"Missing {strings_path}")
                parsed = json.loads(u.run("plutil", "-convert", "json", "-o", "-", strings_path).stdout)
                self.assertEqual(parsed.get("CFBundleName"), expected_name)
                self.assertEqual(parsed.get("CFBundleDisplayName"), expected_name)
            hashes = set()
            for arch in u.ARCHS:
                details = u.run("codesign", "-dvvv", "--arch", arch, original).stderr
                hashes.add(next(line.split("=")[1] for line in details.splitlines() if line.startswith("CDHash=")))
            u.verify_code(app, hashes)

    def test_license_embeds_exact_source_and_keeps_upstream_notices(self):
        revision = "a" * 40
        with tempfile.TemporaryDirectory() as work:
            app = Path(work) / u.APP
            resources = app / "Contents/Resources"
            resources.mkdir(parents=True)
            (resources / "ThirdPartyNotices.txt").write_bytes(
                (u.ROOT / "App/Resources/ThirdPartyNotices.txt").read_bytes())
            u.embed_license(app, revision)
            u.verify_license(app, revision)
            self.assertIn(b"AGPL-3.0-only", (resources / "SourceAndLicense.txt").read_bytes())
            self.assertIn(f"/tree/{revision}".encode(), (resources / "SourceAndLicense.txt").read_bytes())
            self.assertIn(b"GNU AFFERO GENERAL PUBLIC LICENSE", (resources / "LICENSE").read_bytes())
            with self.assertRaisesRegex(ValueError, "SourceAndLicense"):
                u.verify_license(app, "b" * 40)
            (resources / "ThirdPartyNotices.txt").unlink()
            with self.assertRaisesRegex(ValueError, "ThirdPartyNotices"):
                u.verify_license(app, revision)
            local = u.source_notice(None)
            self.assertIn(b"no exact corresponding public source revision", local)
            self.assertNotIn(b"/tree/", local)
            with self.assertRaisesRegex(ValueError, "Invalid source revision"):
                u.source_notice("main")

    def test_both_installers_are_required_and_bound_to_checksums(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            for name in self.names:
                (folder / name).write_bytes((ARCHIVE.parent / name).read_bytes())
            u.check_assets(folder)
            for name in (self.names.dmg, self.names.zip, self.names.manifest):
                file = folder / name
                original = file.read_bytes()
                file.write_bytes(original + b"\n")
                with self.assertRaisesRegex(ValueError, "SHA256SUMS"):
                    u.check_assets(folder)
                file.write_bytes(original)
            (folder / self.names.dmg).unlink()
            with self.assertRaisesRegex(ValueError, "Missing"):
                u.check_assets(folder)

    def test_manifest_matches_the_sealed_app_even_if_sums_are_rewritten(self):
        names = self.names
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            for name in (names.dmg, names.zip):
                (folder / name).write_bytes((ARCHIVE.parent / name).read_bytes())
            record = json.loads((ARCHIVE.parent / names.manifest).read_bytes())
            self.assertEqual(record["sourceCommit"], self.info.get("NekoSourceRevision"))
            self.assertEqual(record["architectures"], {"app": list(u.ARCHS), "updater": list(u.ARCHS)})
            self.assertEqual(record["minimumSystemVersion"], self.info["LSMinimumSystemVersion"])
            for field, value in [("notarized", True), ("build", "0"), ("sourceCommit", "f" * 40),
                                 ("signatureType", "Developer ID"), ("architectures", {}), ("artifacts", [])]:
                with self.subTest(field=field):
                    altered = json.dumps({**record, field: value}, indent=2, sort_keys=True) + "\n"
                    (folder / names.manifest).write_text(altered)
                    (folder / names.sums).write_text(u.checksums(folder, names))
                    with self.assertRaisesRegex(ValueError, "Manifest"):
                        u.check_assets(folder)
            renamed = folder / "Neko-0.0.0-macOS-universal.zip"
            (folder / names.zip).rename(renamed)
            with self.assertRaisesRegex(ValueError, "filename"):
                u.archive_info(renamed)

    def test_versioned_names_follow_the_tag_including_automatic_patches(self):
        for version in ("0.4.0", "0.4.1", "1.12.35"):
            self.assertEqual(u.asset_names(version), (f"Neko-{version}-macOS-universal.dmg",
                                                      f"Neko-{version}-macOS-universal.zip",
                                                      "release-manifest.json", "SHA256SUMS"))
        for invalid in ("../1.2.3", "1.2", "v1.2.3", "1.2.3\n", "1.2.3-rc"):
            with self.assertRaises(ValueError):
                u.asset_names(invalid)
        for previous, expected in [("0.3.1", u.LEGACY_ZIP), ("0.4.0", "Neko-0.4.0-macOS-universal.zip")]:
            info = {**self.info, "CFBundleShortVersionString": previous}
            with patch.object(r, "latest", return_value={"tag_name": "v" + previous}), \
                    patch.object(r, "gh") as gh, patch.object(u, "archive_info", return_value=info):
                r.plan()
                self.assertIn(expected, gh.call_args[0])

    def test_only_obsolete_assets_of_a_verified_bot_draft_are_removed(self):
        tag = "v0.4.0"
        sha = "1" * 40
        hashes = {n: "sha256:" + str(i) for i, n in enumerate(u.asset_names(tag[1:]))}
        new = [{"id": i, "name": n, "digest": h, "state": "uploaded"} for i, (n, h) in enumerate(hashes.items())]
        old = [{"id": i + 10, "name": n} for i, n in enumerate(sorted(r.OLD_DRAFT_INSTALLERS))]
        draft = {"tag_name": tag, "target_commitish": sha, "draft": True, "prerelease": False,
                 "author": {"login": "github-actions[bot]"}, "body": "<!-- neko-ci:123:1 -->"}
        with patch.object(r, "gh") as gh:
            for change in [{"assets": old + new[:-1]}, {"draft": False}, {"target_commitish": "2" * 40},
                           {"assets": old + new + [{"name": "custom.dmg"}]}]:
                with patch.object(r, "api", return_value={**draft, "assets": old + new, **change}), \
                        self.assertRaises(ValueError):
                    r.verify_draft_assets("releases/1", tag, sha, hashes)
            gh.assert_not_called()
            with patch.object(r, "api", side_effect=[{**draft, "assets": old[i:] + new} for i in range(3)]):
                saved = r.verify_draft_assets("releases/1", tag, sha, hashes)
            self.assertEqual(saved["assets"], new)
            self.assertEqual([call.args for call in gh.call_args_list],
                             [("api", "-X", "DELETE", f"{r.API}/releases/assets/{i}") for i in (10, 11)])

    def test_configured_release_requires_the_first_changelog_section(self):
        version = u.build_settings()[0]
        with patch.object(u, "CHANGELOG") as changelog:
            entry = f"## {version}\n\n- Configured release.\n"
            changelog.read_text.return_value = entry
            self.assertEqual(u.release_notes(version), "- Configured release.")
            changelog.read_text.return_value = "## 9.9.9\n\n- Newer patch.\n\n" + entry
            with self.assertRaisesRegex(ValueError, "first CHANGELOG"):
                u.release_notes(version)

    def test_release_version_and_build_advance_independently(self):
        self.assertEqual(r.next_version("0.4.0", "11", "0.3.1", "10"), ("0.4.0", "11"))
        self.assertEqual(r.next_version("0.4.0", "11", "0.4.0", "11"), ("0.4.1", "12"))
        self.assertEqual(r.next_version("0.4.0", "11", "0.4.9", "20"), ("0.4.10", "21"))
        self.assertEqual(r.next_version("0.5.0", "11", "0.4.9", "20"), ("0.5.0", "21"))
        with self.assertRaises(ValueError):
            r.next_version("0.4.0", "11", "0.4.1-rc1", "12")

    def test_draft_and_public_release_guards(self):
        tag = "v0.4.0"
        release = {"tag_name": tag, "draft": True, "prerelease": False, "assets": [],
                   "author": {"login": "github-actions[bot]"}, "body": "<!-- neko-ci:123:1 -->"}
        r.check_draft(release, tag)
        for change in ({"draft": False}, {"prerelease": True}, {"tag_name": "v0.3.1"},
                       {"author": {"login": "maintainer"}}, {"body": "manual"},
                       {"assets": [{"name": "custom.zip"}]}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                r.check_draft({**release, **change}, tag)
        hashes = r.asset_hashes(ARCHIVE.parent, self.names)
        assets = [{"name": name, "state": "uploaded", "digest": digest} for name, digest in hashes.items()]
        r.check_uploaded({"assets": assets}, hashes)
        for invalid in [assets[1:], assets + [assets[0]], [{**assets[0], "digest": "bad"}] + assets[1:]]:
            with self.assertRaises(ValueError):
                r.check_uploaded({"assets": invalid}, hashes)

    def test_draft_is_created_updated_and_never_published(self):
        sha = "1" * 40
        info = {**self.info, "NekoSourceRevision": sha}
        current = {}
        writes = []
        hashes = r.asset_hashes(ARCHIVE.parent, self.names)

        def api(path, method="GET", payload=None):
            if path == "git/ref/heads/main":
                return {"object": {"sha": sha}}
            if path.startswith("git/matching-refs/"):
                return []
            if path == "releases/latest":
                return {"tag_name": "v0.3.1", "draft": False, "prerelease": False}
            if method == "POST":
                self.assertTrue(payload["draft"])
                current.update(id=5, author={"login": "github-actions[bot]"}, assets=[], html_url="local")
            if method in ("POST", "PATCH"):
                self.assertNotEqual(payload.get("draft"), False)
                current.update(payload)
                writes.append(method)
            return current

        def cli(*args):
            if args[0] == "api":
                return json.dumps([[current] if current else []])
            self.assertEqual(args[:2], ("release", "upload"))
            self.assertTrue(current["draft"])
            writes.append("upload")
            current["assets"] = [{"name": n, "state": "uploaded", "digest": h} for n, h in hashes.items()]

        env = dict(GITHUB_SHA=sha, GITHUB_EVENT_NAME="push", GITHUB_RUN_ID="11", BUILD_ATTEMPT="1")
        with patch.dict(os.environ, env), patch.object(r, "api", side_effect=api), \
                patch.object(r, "gh", side_effect=cli), patch.object(u, "check_assets", return_value=(self.names, info)), \
                patch.object(u, "source_revision", return_value=sha):
            r.draft(ARCHIVE.parent)
            self.assertEqual(writes, ["POST", "upload"])
            self.assertIn(f"/tree/{sha}", current["body"])
            self.assertIn("AGPL-3.0-only", current["body"])
            r.draft(ARCHIVE.parent)
            self.assertEqual(writes, ["POST", "upload"])
            current["target_commitish"] = "2" * 40
            r.draft(ARCHIVE.parent)
            self.assertEqual(writes[-2:], ["PATCH", "upload"])
            current["draft"] = False
            with self.assertRaises(ValueError):
                r.draft(ARCHIVE.parent)
            os.environ["GITHUB_EVENT_NAME"] = "pull_request"
            with self.assertRaises(ValueError):
                r.draft(ARCHIVE.parent)
            self.assertEqual(len(writes), 4)

    def test_only_verified_main_artifacts_may_reach_signing(self):
        sha = "a" * 40
        run = {"event": "push", "head_branch": "main", "head_sha": sha, "conclusion": "success",
               "head_repository": {"full_name": u.REPO}, "path": ".github/workflows/macOS.yml"}
        r.check_run(run, sha)
        for change in ({"event": "pull_request"}, {"head_branch": "other"}, {"head_sha": "b" * 40},
                       {"conclusion": "failure"}, {"head_repository": {"full_name": "test/fork"}},
                       {"path": ".github/workflows/other.yml"}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                r.check_run({**run, **change}, sha)

    def test_distinguishes_other_apps_and_preserves_existing_feeds(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            other = root / PREVIOUS_APP
            other.mkdir()
            marker = other / "example"
            marker.write_text("another app")
            occupied = root / u.APP / "Contents"
            occupied.mkdir(parents=True)
            info = occupied / "Info.plist"
            info.write_bytes(plistlib.dumps({"CFBundleIdentifier": "unrelated.app"}))
            with self.assertRaisesRegex(ValueError, "unrelated app"):
                u.package(root / "not-used", root)
            self.assertEqual(plistlib.loads(info.read_bytes())["CFBundleIdentifier"], "unrelated.app")
            (root / "appcast.xml").write_text("signed")
            with self.assertRaisesRegex(ValueError, "signed feed"):
                u.package(root / "not-used", root)
            self.assertEqual(marker.read_text(), "another app")

    def test_rehearsal_requires_an_older_build(self):
        with self.assertRaisesRegex(ValueError, "older build"):
            local_upgrade(ARCHIVE, previous=ARCHIVE)

    def test_previous_filename_is_not_a_release_layout(self):
        with tempfile.TemporaryDirectory() as work:
            archive = Path(work) / self.names.zip
            with zipfile.ZipFile(archive, "w") as z:
                z.writestr(f"{PREVIOUS_APP}/Contents/Info.plist", plistlib.dumps(self.info))
                z.writestr(f"{PREVIOUS_APP}/Contents/Helpers/Update.app/Contents/Info.plist",
                           plistlib.dumps({"CFBundleIdentifier": u.BUNDLE + ".updater"}))
            with self.assertRaisesRegex(ValueError, "ZIP layout"):
                u.archive_info(archive)
            self.assertEqual(u.archive_info(archive, app_name=PREVIOUS_APP), self.info)
            with zipfile.ZipFile(archive, "a") as z:
                z.writestr(f"{u.APP}/Contents/Info.plist", plistlib.dumps(self.info))
            with self.assertRaisesRegex(ValueError, "ZIP layout"):
                u.archive_info(archive, app_name=PREVIOUS_APP)

    def test_invalid_identity_and_settings(self):
        for field, value in (("CFBundleIdentifier", "another.app"), ("CFBundleVersion", "0"),
                             ("SUFeedURL", "http://example.invalid/"), ("SUPublicEDKey", self.public),
                             ("LSEnvironment", {"HOME": "Example"}),
                             ("SURequireFeedBundleIdentifier", False), ("SURequireSignedFeed", False),
                             ("SUVerifyUpdateBeforeExtraction", False)):
            with self.subTest(field=field), self.assertRaises(ValueError):
                u.check_info({**self.info, field: value})

    def test_public_release_gate_uses_only_the_pinned_public_key(self):
        # Sign a private copy of this exact build with a transient key. No release identity is accessed.
        revision = "1" * 40
        with tempfile.TemporaryDirectory() as tmp, patch.dict(u.CONFIG, SUPublicEDKey=self.public), \
                patch.object(u, "source_revision", return_value=revision):
            root = Path(tmp)
            archive = root / self.names.zip
            u.run("ditto", "-x", "-k", ARCHIVE, root)
            u.seal(root / u.APP, self.sdk, {**u.CONFIG, "NekoSourceRevision": revision})
            u.run("ditto", "-c", "-k", "--keepParent", root / u.APP, archive)
            info = u.archive_info(archive)
            version = info["CFBundleShortVersionString"]
            build = info["CFBundleVersion"]
            tag = f"v{version}"
            checksum = u.digest(archive)
            sums = root / "SHA256SUMS"
            u.create_dmg(root / u.APP, root / self.names.dmg)
            u.write_metadata(root, info)
            feed = root / "appcast.xml"
            previous = root / "previous.xml"
            url = f"https://github.com/{u.REPO}/releases/download/{tag}/{self.names.zip}"
            notes = u.release_notes(version)
            u.write_feed(self.signer, archive, previous, {**info, "CFBundleVersion": str(int(build) - 1)},
                         url, notes=notes, signing_key=self.seed)
            u.feed(archive, previous, signing_key=self.seed)
            signed = feed.read_bytes()
            self.assertEqual(u.verify_release(archive, tag, checksum), (version, build))
            self.assertEqual(u.verify_release(archive, tag, checksum, previous), (version, build))
            with patch.object(u, "source_revision", return_value="2" * 40):
                with self.assertRaisesRegex(ValueError, "source commit"):
                    u.verify_release(archive, tag, checksum)
            with patch.object(u, "source_revision", return_value=None):
                with self.assertRaisesRegex(ValueError, "source commit"):
                    u.check_revision(info)
            with self.assertRaisesRegex(ValueError, "rewrite"):
                u.write_feed(self.signer, archive, feed, info, url, previous=previous,
                             notes="Different notes", signing_key=self.seed)
            self.assertEqual(feed.read_bytes(), signed)
            with self.assertRaisesRegex(ValueError, "strictly increase"):
                u.verify_release(archive, tag, checksum, feed)
            with self.assertRaisesRegex(ValueError, "tag"):
                u.verify_release(archive, "v0.0.0", checksum)
            with self.assertRaisesRegex(ValueError, "SHA-256"):
                u.verify_release(archive, tag, "0" * 64)
            with self.assertRaisesRegex(ValueError, "CHANGELOG"):
                u.release_notes("0.0.0")
            feed.write_bytes(signed.replace(b"Neko", b"Test"))
            with self.assertRaisesRegex(ValueError, "signature"):
                u.verify_release(archive, tag, checksum)
            feed.write_bytes(signed + b"extra")
            with self.assertRaisesRegex(ValueError, "trailer"):
                u.verify_release(archive, tag, checksum)
            feed.write_bytes(signed)
            sums.write_text("incorrect\n")
            with self.assertRaisesRegex(ValueError, "SHA256SUMS"):
                u.verify_release(archive, tag, checksum)

    def test_signed_feed_and_version_order(self):
        info = {**self.info, "SUPublicEDKey": self.public, "CFBundleVersion": "10"}
        with tempfile.TemporaryDirectory() as tmp:
            feed = Path(tmp) / "appcast.xml"
            archive = Path(tmp) / self.names.zip
            archive.write_bytes(ARCHIVE.read_bytes())
            url = f"https://example.invalid/{self.names.zip}"
            def sign(meta, previous=None, notes=""):
                u.write_feed(self.signer, archive, feed, meta, url,
                             previous=previous, notes=notes, signing_key=self.seed)
            sign(info)
            original = feed.read_bytes()
            channel = ET.parse(feed).find("channel")
            self.assertEqual(channel.findtext(u.SU+"bundleIdentifier"), u.BUNDLE)
            self.assertEqual(channel.findtext("item/"+u.SU+"version"), "10")
            enclosure = channel.find("item/enclosure")
            self.assertEqual(enclosure.get("url"), url)
            self.assertEqual(enclosure.get("length"), str(archive.stat().st_size))
            signature = enclosure.get(u.SU+"edSignature")
            u.sign_tool(self.signer, "--verify", archive, signature, signing_key=self.seed)
            with self.assertRaisesRegex(ValueError, "public key"):
                sign(self.info)
            with self.assertRaisesRegex(ValueError, "downgrade"):
                sign({**info,"CFBundleVersion":"9"}, feed)
            with self.assertRaisesRegex(ValueError, "rewrite"):
                sign(info, feed, notes="changed")
            with self.assertRaisesRegex(ValueError, "another app"):
                sign({**info,"CFBundleIdentifier":"wrong.identifier"}, feed)
            self.assertEqual(feed.read_bytes(), original)
            sign(info, feed)
            previous = feed
            feed = Path(tmp) / "next" / "appcast.xml"
            feed.parent.mkdir()
            sign({**info,"CFBundleVersion":"11"}, previous, notes="1 < 2")
            self.assertIn("1 &lt; 2", ET.parse(feed).findtext("channel/item/description"))
            feed.write_bytes(feed.read_bytes().replace(b"Neko",b"Changed"))
            with self.assertRaises(ValueError):
                u.sign_tool(self.signer, "--verify", feed, signing_key=self.seed)
            with self.assertRaises(ValueError):
                sign({**info,"CFBundleVersion":"12"}, feed)
            with archive.open("ab") as file:
                file.write(b"corrupt")
            with self.assertRaises(ValueError):
                u.sign_tool(self.signer, "--verify", archive, signature, signing_key=self.seed)


def local_upgrade(archive, automatic=False, previous=None):
    """Run a loopback-only exercise with a unique app ID and disposable signing key."""
    def checked_info(path, app_name, legacy=False):
        info = u.archive_info(path, app_name=app_name, legacy=legacy)
        u.check_info(info)
        if legacy and path.name == u.LEGACY_ZIP:
            u.require((path.parent / "SHA256SUMS").read_text(encoding="ascii").strip() == f"{u.digest(path)}  {path.name}",
                      "Rehearsal ZIP and SHA256SUMS do not match")
        else:
            u.check_assets(path.parent)
        return info

    info = checked_info(archive, u.APP)
    installed_name = u.APP
    if previous:
        # Preserve the actual installation name for upgrades from 0.3.0.
        with zipfile.ZipFile(previous) as z:
            if f"{PREVIOUS_APP}/Contents/Info.plist" in z.namelist():
                installed_name = PREVIOUS_APP
        old = checked_info(previous, installed_name, legacy=True)
        u.require(int(old["CFBundleVersion"]) < int(info["CFBundleVersion"]), "Select an older build to update")
    seed, public = ephemeral_pair()
    identity = "io.github.js-banana.neko.updatetest." + secrets.token_hex(6)
    with tempfile.TemporaryDirectory(prefix="Neko-UpdateTest-") as tmp, u.distribution() as sdk:
        home = Path(tmp)
        feed = home / "appcast.xml"
        signed = home / archive.name
        sample_home = home / "SampleHome"
        sessions = sample_home / ".codex/sessions"
        sessions.mkdir(parents=True)
        usage = {"timestamp": datetime.now(timezone.utc).isoformat(), "type": "token_usage_record",
                 "payload": {"response_id": "example", "model": "gpt-6.3-astra",
                             "usage": {"input_tokens": 300000, "cached_input_tokens": 290000,
                                       "output_tokens": 1000}}}
        (sessions / "fixture.jsonl").write_text(json.dumps(usage) + "\n")

        served = set()

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                payload = {"/appcast.xml": feed, "/" + archive.name: signed}.get(self.path.split("?")[0])
                if not payload or not payload.is_file():
                    self.send_error(404)
                    return
                self.send_response(200)
                self.send_header("Content-Type", "application/rss+xml" if payload == feed else "application/zip")
                self.send_header("Content-Length", str(payload.stat().st_size))
                self.end_headers()
                self.wfile.write(payload.read_bytes())
                served.add(payload)

        with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
            url = f"http://127.0.0.1:{server.server_port}/"
            test = {**u.CONFIG, "SUFeedURL": url+"appcast.xml", "SUPublicEDKey": public,
                    "CFBundleIdentifier": identity, "CFBundleDisplayName": "Neko Update Test",
                    "LSEnvironment": {"HOME": str(sample_home), "CFFIXED_USER_HOME": str(sample_home)}}
            if automatic:
                # Only this disposable bundle uses Sparkle's install-on-quit default.
                test["SUAutomaticallyUpdate"] = True
            for role, package in (("new", archive), ("installed", previous or archive)):
                root = home / role
                root.mkdir()
                u.run("ditto", "-x", "-k", package, root)
                app = root / (u.APP if role == "new" else installed_name)
                u.run("codesign", "--verify", "--deep", "--all-architectures", "--strict", app)
                settings = dict(test)
                if role == "installed" and not previous:
                    settings.update(CFBundleShortVersionString="0.0.1", CFBundleVersion="1")
                u.seal(app, sdk, settings)
                if role == "new":
                    u.run("ditto", "-c", "-k", "--keepParent", app, signed)
                    u.write_feed(sdk / "bin/sign_update", signed, feed, u.archive_info(signed),
                                 url+archive.name, signing_key=seed, notes="仅供本机验收，使用独立测试密钥。")
            threading.Thread(target=server.serve_forever, daemon=True).start()
            print(f"Open this test copy: {app}\nIsolated ID: {identity}", flush=True)
            try:
                input("Quit the test copy, then press Return to verify and remove the test packages.\n")
                u.require(served == {feed, signed}, "The test copy did not fetch both the signed feed and ZIP")
                installed = plistlib.loads((app / "Contents/Info.plist").read_bytes())
                u.require(installed["CFBundleIdentifier"] == identity and
                          installed["CFBundleVersion"] == info["CFBundleVersion"] and
                          installed["CFBundleShortVersionString"] == info["CFBundleShortVersionString"],
                          "The installed application was not updated")
                u.run("codesign", "--verify", "--deep", "--all-architectures", "--strict", app)
                u.require(u.digest(app / "Contents/MacOS/Neko") == u.digest(home / "new" / u.APP / "Contents/MacOS/Neko"),
                          "Unexpected executable after updating")
                index = sample_home / "Library/Application Support" / identity / "usage-v5.sqlite"
                with sqlite3.connect(index.as_uri() + "?mode=ro", uri=True) as db:
                    rows = db.execute("SELECT agent,model,input,read,output FROM events").fetchall()
                db.close()
                u.require(rows == [("codex", "gpt-6.3-astra", 10000, 290000, 1000)],
                          "The isolated usage index did not retain the expected sample")
                print(f"Verified updated application: {installed['CFBundleShortVersionString']} ({installed['CFBundleVersion']})")
                print("Verified loopback downloads and 301,000 synthetic tokens")
            finally:
                server.shutdown()
                # CFPreferences can persist these domains outside SampleHome.
                for domain in (identity, identity + ".updater"):
                    subprocess.run(["defaults", "delete", domain], capture_output=True, check=False)


if __name__ == "__main__":
    ARCHIVE = Path(sys.argv.pop(1)).resolve()
    if sys.argv[1:2] in (["--try-update"], ["--try-automatic"]):
        parser = argparse.ArgumentParser(description=local_upgrade.__doc__)
        parser.add_argument("--from-archive", type=Path, help="Use an accepted older Neko ZIP as the installed build.")
        args = parser.parse_args(sys.argv[2:])
        try:
            local_upgrade(ARCHIVE, automatic=sys.argv[1] == "--try-automatic", previous=args.from_archive)
        except (OSError, ValueError, sqlite3.Error, subprocess.CalledProcessError, KeyError) as exc:
            raise SystemExit(str(exc)) from exc
    else:
        unittest.main(verbosity=2)
