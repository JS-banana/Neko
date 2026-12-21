#!/usr/bin/env python3
"""Offline distribution checks. No real update key or publishing credentials."""
import argparse
import base64
from datetime import datetime, timezone
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import plistlib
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
        u.check_info(cls.info)
        cls.distribution = u.distribution()
        cls.sdk = cls.distribution.__enter__()
        cls.addClassCleanup(cls.distribution.__exit__, None, None, None)
        cls.signer = cls.sdk / "bin/sign_update"
        cls.seed, cls.public = ephemeral_pair()

    def test_shipped_bundle(self):
        self.assertEqual(u.APP, "Neko.app")
        self.assertEqual(self.info["SUFeedURL"], u.FEED)
        if revision := u.source_revision():
            self.assertEqual(self.info.get("NekoSourceRevision"), revision)
        self.assertTrue(self.info["SUEnableAutomaticChecks"])
        self.assertFalse(self.info["SUAutomaticallyUpdate"])
        self.assertFalse(self.info["SUEnableSystemProfiling"])
        self.assertEqual((ARCHIVE.parent/"SHA256SUMS").read_text().strip(), f"{u.digest(ARCHIVE)}  {u.ZIP}")
        with tempfile.TemporaryDirectory() as work:
            u.run("ditto", "-x", "-k", ARCHIVE, work)
            app = Path(work) / u.APP
            helper = app / "Contents/Helpers/Update.app"
            original = self.sdk / "Sparkle.framework"
            actual = helper / "Contents/Frameworks/Sparkle.framework"
            self.assertEqual(u.digest(actual / "Sparkle"), u.digest(original / "Sparkle"))
            self.assertTrue((helper / "Contents/Resources/Sparkle-LICENSE").is_file())
            hashes = set()
            for arch in u.ARCHS:
                details = u.run("codesign", "-dvvv", "--arch", arch, original).stderr
                hashes.add(next(line.split("=")[1] for line in details.splitlines() if line.startswith("CDHash=")))
            u.verify_code(app, hashes)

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
            archive = Path(work) / u.ZIP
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
            archive = root / u.ZIP
            u.run("ditto", "-x", "-k", ARCHIVE, root)
            u.seal(root / u.APP, self.sdk, {**u.CONFIG, "NekoSourceRevision": revision})
            u.run("ditto", "-c", "-k", "--keepParent", root / u.APP, archive)
            info = u.archive_info(archive)
            version = info["CFBundleShortVersionString"]
            build = info["CFBundleVersion"]
            tag = f"v{version}"
            checksum = u.digest(archive)
            sums = root / "SHA256SUMS"
            sums.write_text(f"{checksum}  {u.ZIP}\n")
            feed = root / "appcast.xml"
            previous = root / "previous.xml"
            url = f"https://github.com/{u.REPO}/releases/download/{tag}/{u.ZIP}"
            notes = u.release_notes(version)
            u.write_feed(self.signer, archive, previous, {**info, "CFBundleVersion": str(int(build) - 1)},
                         url, notes=notes, test_key=self.seed)
            u.write_feed(self.signer, archive, feed, info, url, notes=notes, test_key=self.seed)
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
                             notes="Different notes", test_key=self.seed)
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
            archive = Path(tmp) / u.ZIP
            archive.write_bytes(ARCHIVE.read_bytes())
            url = f"https://example.invalid/{u.ZIP}"
            def sign(meta, previous=None, notes=""):
                u.write_feed(self.signer, archive, feed, meta, url,
                             previous=previous, notes=notes, test_key=self.seed)
            sign(info)
            original = feed.read_bytes()
            channel = ET.parse(feed).find("channel")
            self.assertEqual(channel.findtext(u.SU+"bundleIdentifier"), u.BUNDLE)
            self.assertEqual(channel.findtext("item/"+u.SU+"version"), "10")
            enclosure = channel.find("item/enclosure")
            self.assertEqual(enclosure.get("url"), url)
            self.assertEqual(enclosure.get("length"), str(archive.stat().st_size))
            signature = enclosure.get(u.SU+"edSignature")
            u.sign_tool(self.signer, "--verify", archive, signature, test_key=self.seed)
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
                u.sign_tool(self.signer, "--verify", feed, test_key=self.seed)
            with self.assertRaises(ValueError):
                sign({**info,"CFBundleVersion":"12"}, feed)
            with archive.open("ab") as file:
                file.write(b"corrupt")
            with self.assertRaises(ValueError):
                u.sign_tool(self.signer, "--verify", archive, signature, test_key=self.seed)


def local_upgrade(archive, automatic=False, previous=None):
    """Run a loopback-only exercise with a unique app ID and disposable signing key."""
    def checked_info(path, app_name):
        info = u.archive_info(path, app_name=app_name)
        u.check_info(info)
        u.require((path.parent / "SHA256SUMS").read_text(encoding="ascii").strip() == f"{u.digest(path)}  {u.ZIP}",
                  "Rehearsal ZIP and SHA256SUMS do not match")
        return info

    info = checked_info(archive, u.APP)
    installed_name = u.APP
    if previous:
        # Preserve the actual installation name for upgrades from 0.3.0.
        with zipfile.ZipFile(previous) as z:
            if f"{PREVIOUS_APP}/Contents/Info.plist" in z.namelist():
                installed_name = PREVIOUS_APP
        old = checked_info(previous, installed_name)
        u.require(int(old["CFBundleVersion"]) < int(info["CFBundleVersion"]), "Select an older build to update")
    seed, public = ephemeral_pair()
    identity = "io.github.js-banana.neko.updatetest." + secrets.token_hex(6)
    with tempfile.TemporaryDirectory(prefix="Neko-UpdateTest-") as tmp, u.distribution() as sdk:
        home = Path(tmp)
        feed = home / "appcast.xml"
        signed = home / u.ZIP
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
                payload = {"/appcast.xml": feed, "/" + u.ZIP: signed}.get(self.path.split("?")[0])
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
                                 url+u.ZIP, test_key=seed, notes="仅供本机验收，使用独立测试密钥。")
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
                index = sample_home / "Library/Application Support" / identity / "usage-v4.sqlite"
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
