"""Exercise the public service capture reviewer without starting a sampler."""

import json
from concurrent.futures import ThreadPoolExecutor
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

    def test_single_service_discovery(self):
        rows = review(ROOT / "samples/device-discovery.jsonl")
        self.assertEqual([(r["round"], r["ups"], r["availability"]) for r in rows], [
            (1, "rack-a", "first_readable"), (1, "rack-b", "first_readable"),
            (2, "rack-a", "readable"), (2, "rack-b", "readable"), (2, "rack-c", "first_readable"),
            (3, "rack-a", "unavailable"), (3, "rack-b", "readable"), (3, "rack-c", "readable"),
            (4, "rack-b", "readable"),
        ])
        self.assertTrue(all("host" not in r and "port" not in r for r in rows))
        self.assertEqual((rows[5]["error"], rows[5]["last_readable_round"]), ("UNKNOWN-UPS", 2))
        self.assertEqual(rows[4]["reported"]["ups.status"], ["OB"])
        self.assertEqual(rows[-1]["reported"]["ups.id"], ["rack-b #1"])

    def test_stream_in_arrival_order(self):
        lines = []
        for line in CAPTURE.read_text(encoding="utf-8").splitlines():
            record = json.loads(line)
            for sample in reversed(record["samples"]):
                lines.append(json.dumps({"round": record["round"], "sample": sample}))
        grouped = review(CAPTURE)
        expected = [row for left, right in zip(grouped[::2], grouped[1::2]) for row in (right, left)]
        self.assertEqual(review("-", "\n".join(lines) + "\n"), expected)

    def test_stream_reports_a_peer_before_the_other_sample_or_eof(self):
        first = json.loads(CAPTURE.read_text(encoding="utf-8").splitlines()[0])
        healthy = first["samples"][1]
        record = {"round": first["round"], "sample": healthy}
        with subprocess.Popen([*REVIEW, "-"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              text=True, encoding="utf-8") as proc, ThreadPoolExecutor(1) as pool:
            try:
                proc.stdin.write(json.dumps(record) + "\n")
                proc.stdin.flush()
                row = json.loads(pool.submit(proc.stdout.readline).result(timeout=5))
                self.assertEqual((row["port"], row["availability"]),
                                 (healthy["port"], "first_readable"))
            finally:
                proc.stdin.close()
            self.assertEqual(proc.wait(timeout=5), 0)

    def test_repeated_source_round(self):
        first = CAPTURE.read_text(encoding="utf-8").splitlines()[0] + "\n"
        result = subprocess.run([*REVIEW, "-"], input=first * 2, text=True,
                                capture_output=True, timeout=5)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("line 2", result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 2)


if __name__ == "__main__":
    unittest.main()
