"""Offline checks for the standard rate compiler and read-only drift reports."""
import copy
import io
import json
import subprocess
import tarfile
import unittest

import pricing
import upstream


class PricingTests(unittest.TestCase):
    def setUp(self):
        self.data = json.loads(pricing.INPUT.read_text())

    def test_snapshot_is_reproducible(self):
        expected = pricing.OUTPUT.read_text()
        self.assertEqual(pricing.generate(self.data), expected)
        self.data["collectedUTC"] = "2027-01-01T01:00:00Z"
        self.data["models"] = dict(reversed(self.data["models"].items()))
        self.assertEqual(pricing.generate(self.data), expected)

    def test_each_effective_change_updates_revision(self):
        for change in ("input", "ttl", "threshold", "date", "multiplier"):
            data = copy.deepcopy(self.data)
            model = data["models"]["openai/gpt-6.3-astra"]["text"]
            if change == "input":
                model["input"]["price"] += 1
            elif change == "ttl":
                model["input"]["overrides"][0]["cache"]["write"]["12h"] += 1
            elif change == "threshold":
                for side in model.values():
                    side["overrides"][0]["when"]["context"]["gt"] += 1
            else:
                for key, item in data["models"].items():
                    if key.startswith("google/"):
                        if change == "date":
                            item["dates"][0]["before"] = "2027-01-02"
                        else:
                            item["dates"][0]["factor"] = 0.6
            with self.subTest(change=change):
                self.assertNotEqual(pricing.generate(data).splitlines()[3], pricing.generate(self.data).splitlines()[3])

    def test_invalid_and_partial_data_are_rejected(self):
        for change in ("currency", "model", "read", "tier", "order", "bad_rate"):
            data = copy.deepcopy(self.data)
            field = data["models"]["alibaba/qwen3-coder-flash"]["text"]["input"]
            if change == "currency":
                data["unit"] = "CNY"
            elif change == "model":
                data["models"].pop("google/gemini-3.6-flash")
            elif change == "read":
                del field["cache"]["read"]
            elif change == "tier":
                field["overrides"].pop()
            elif change == "order":
                field["overrides"].reverse()
            else:
                field["price"] = float("nan")
            with self.subTest(change=change), self.assertRaises((ValueError, KeyError)):
                pricing.generate(data)

    def test_unknown_conditions_do_not_partially_apply(self):
        model = {"schema": 2, "cost": {"text": {}, "multipliers": [
            {"when": {"date": {"lt": "2027-01-01"}, "holiday": {"equals": "CN"}}, "factor": {"text": 0.5}}
        ]}}
        with self.assertRaises(ValueError):
            pricing.project(model)
        model["cost"]["multipliers"][0]["when"] = {"service_tier": {"equals": "flex"}, "date": {"lt": "2027-01-01"}}
        self.assertEqual(pricing.project(model)["dates"], [])

    def test_unchanged_adjusted_and_missing_prices(self):
        row = {"id": "openai/gpt-6.3-astra", "pricing": {"prompt": "0.000008", "completion": "0.00004"}}
        dev = {"openai": {"models": {"gpt-6.3-astra": {"cost": {"input": 8, "output": 40}}}}}
        before = upstream.feeds({"data": [row]}, dev)
        self.assertEqual(upstream.compare(before, upstream.feeds({"data": [row]}, dev)), {})
        row["pricing"]["prompt"] = "0.000009"
        self.assertEqual(upstream.compare(before, upstream.feeds({"data": [row]}, dev)),
                         {"router/openai/gpt-6.3-astra": "changed"})
        self.assertEqual(upstream.compare(before, {}), {key: "removed" for key in before})
        self.assertIn("incomplete", upstream.report("prices", lambda _: b'{"data":[]}'))

    def test_unreachable_is_distinct_from_truncation(self):
        def offline(url):
            raise subprocess.CalledProcessError(6, ["curl", url])
        self.assertIn("unavailable", upstream.report("prices", offline))
        self.assertIn("incomplete", upstream.report("prices", lambda _: b"{"))

    def test_parser_change_is_reported_without_executing_upstream(self):
        def archive(url):
            name = "tokscale" if "tokscale" in url else "tokens"
            _, revision, root = upstream.CORES[name]
            head = url.endswith("HEAD")
            files = ["LICENSE", ("cli/" if name == "tokens" else "") + "Cargo.lock",
                     root + "src/lib.rs", root + "src/sessions/gemini.rs", root + "src/pricing/lookup.rs"]
            buffer = io.BytesIO()
            with tarfile.open(fileobj=buffer, mode="w:gz",
                              pax_headers={"comment": "a" * 40 if head else revision}) as bundle:
                for path in files:
                    body = b"updated" if head and path.endswith("gemini.rs") else b"original"
                    info = tarfile.TarInfo("example/" + path)
                    info.size = len(body)
                    bundle.addfile(info, io.BytesIO(body))
            return buffer.getvalue()
        for result in upstream.cores(archive).values():
            self.assertTrue(result["gemini"])
            self.assertEqual(len(result["files"]), 1)


if __name__ == "__main__":
    unittest.main()
