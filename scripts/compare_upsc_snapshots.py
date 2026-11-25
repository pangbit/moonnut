"""Compare two saved upsc listings, omitting routine numeric telemetry changes."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_QUERY = ROOT / "_build/native/debug/build/examples/query/query.exe"
MEASUREMENTS = ("power", "load", "voltage", "current", "frequency", "temperature", "humidity")


def read_listing(query, path):
    with path.open("rb") as stream:
        run = subprocess.run([query, "--snapshot", "-", "--json"], stdin=stream, capture_output=True)
    if run.returncode:
        raise ValueError(f"{path}: {run.stderr.decode('utf-8', errors='replace').strip()}")
    rows = json.loads(run.stdout)
    if not rows:
        raise ValueError(f"{path}: no variable rows to compare")
    return [(row["name"], row["value"]) for row in rows]


def comparison_key(row):
    name, value = row
    return name, re.sub(r"[ \t]+", " ", value).strip(" ")


def differences(rows, other):
    remaining = Counter(map(comparison_key, other))
    for name, value in sorted(rows):
        key = comparison_key((name, value))
        if remaining[key]:
            remaining[key] -= 1
        elif not (name.endswith(MEASUREMENTS) and re.fullmatch(r"[0-9]+(?:\.[0-9]+)?", value)):
            yield f"{name}: {value}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--query", type=Path, default=DEFAULT_QUERY,
                        help="native examples/query executable with --snapshot support")
    args = parser.parse_args()
    try:
        query = args.query.resolve()
        help_text = subprocess.run([query, "--help"], capture_output=True)
        if help_text.returncode or b"--snapshot " not in help_text.stdout + help_text.stderr:
            raise ValueError("supply a native examples/query with --snapshot support using --query")
        before = read_listing(query, args.before)
        after = read_listing(query, args.after)
    except (OSError, ValueError) as error:
        parser.exit(2, f"{parser.prog}: {error}\n")

    changed = False
    for sign, rows, other in (("-", before, after), ("+", after, before)):
        for line in differences(rows, other):
            sys.stdout.buffer.write(f"{sign}{line}\n".encode("utf-8"))
            changed = True
    return 0 if changed else 1


if __name__ == "__main__":
    sys.exit(main())
