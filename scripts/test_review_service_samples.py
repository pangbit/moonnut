"""Exercise the public service capture reviewer without starting a sampler."""

import json
from pathlib import Path
import subprocess
import sys
import unittest


ROOT = Path(__file__).resolve().parents[1]
CAPTURE = ROOT / "samples/service-recovery.jsonl"
REVIEW = [sys.executable, ROOT / "scripts/review_service_samples.py"]


def review(path, stdin=None):
    output = subprocess.check_output([*REVIEW, path], input=stdin, text=True, timeout=5)
    return [json.loads(line) for line in output.splitlines()]


class ServiceReviewTest(unittest.TestCase):
    def test_identity_and_read_history(self):
        rows = review(CAPTURE)
        left, right = rows[::2], rows[1::2]
        self.assertEqual([r["availability"] for r in left],
                         ["unavailable", "first_readable", "unavailable", "recovered", "readable"])
        self.assertEqual([r["availability"] for r in right], ["first_readable"] + ["readable"] * 4)
        for port, observations in ((41001, left), (41002, right)):
            self.assertEqual([(r["round"], r["host"], r["port"], r["ups"]) for r in observations],
                             [(n, "127.0.0.1", port, "rack") for n in range(1, 6)])
        self.assertEqual(left[0]["error"], "connect_failed")
        self.assertNotIn("last_readable_round", left[0])
        self.assertEqual(left[1]["reported"]["ups.id"], right[1]["reported"]["ups.id"])
        self.assertEqual((left[2]["error"], left[2]["last_readable_round"]), ("DATA-STALE", 2))
        self.assertNotIn("reported", left[2])
        self.assertNotIn("variable_count", left[2])
        self.assertEqual((left[3]["variable_count"], left[3]["reported"]), (0, {}))
        self.assertEqual(left[4]["reported"]["ups.id"], [""])
        self.assertEqual(left[4]["reported"]["device.model"], ["Demo A", "备用"])
        self.assertEqual(left[1]["reported"]["device.serial"], ["DEMO-01"])
        self.assertEqual(left[1]["reported"]["ups.serial"], ["UPS-01"])
        self.assertEqual(left[4]["reported"]["device.serial"], ["DEMO-02"])
        self.assertEqual(left[4]["reported"]["ups.serial"], [""])
        for row in right:
            self.assertEqual(row["reported"], {"ups.id": ["rack #2"], "ups.status": ["OL"]})

    def test_stream_in_arrival_order(self):
        lines = []
        for line in CAPTURE.read_text(encoding="utf-8").splitlines():
            record = json.loads(line)
            for sample in reversed(record["samples"]):
                lines.append(json.dumps({"round": record["round"], "sample": sample}))
        grouped = review(CAPTURE)
        expected = [row for left, right in zip(grouped[::2], grouped[1::2]) for row in (right, left)]
        self.assertEqual(review("-", "\n".join(lines) + "\n"), expected)

    def test_repeated_source_round(self):
        first = CAPTURE.read_text(encoding="utf-8").splitlines()[0] + "\n"
        result = subprocess.run([*REVIEW, "-"], input=first * 2, text=True,
                                capture_output=True, timeout=5)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("line 2", result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 2)


if __name__ == "__main__":
    unittest.main()
