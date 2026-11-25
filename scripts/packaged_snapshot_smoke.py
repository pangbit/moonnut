"""Check independent status, saved-notification and optional query apps built from the local package."""

import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile


ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="test this exact local package ZIP")
    parser.add_argument("--check-query", action="store_true", help="also read saved variables and check the empty device selection")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="moonnut-package-") as tmp:
        work = Path(tmp)
        archive = args.archive
        if archive is None:
            build = work / "pack"
            subprocess.run(
                ["moon", "package", "--frozen", "--target-dir", str(build)],
                cwd=ROOT, stdout=sys.stderr, check=True,
            )
            archive, = (build / "publish").glob("pangbit-moonnut-*.zip")
        sdk = work / "sdk"
        with zipfile.ZipFile(archive) as payload:
            payload.extractall(sdk)

        manifest = (sdk / "moon.mod").read_text()
        version, = re.findall(r'^version\s*=\s*"([^"]+)"', manifest, re.MULTILINE)
        async_dep, = re.findall(r'"(moonbitlang/async@[^"]+)"', manifest)
        examples = ["power_events", "status"]
        if args.check_query:
            examples.append("query")
        for example in examples:
            app = work / example
            app.mkdir()
            for name in ("moon.pkg", "main.mbt"):
                shutil.copyfile(sdk / "examples" / example / name, app / name)
            (app / "moon.mod").write_text(
                f'name = "local/{example}"\nversion = "0.1.0"\npreferred_target = "native"\n'
                f'import {{ "pangbit/moonnut@{version}", "{async_dep}" }}\n'
            )
        # Keep the downstream build frozen while resolving MoonNUT only from the ZIP.
        dep = Path(".mooncakes/moonbitlang/async")
        shutil.copytree(ROOT / dep, work / dep)
        subprocess.run(["moon", "work", "init", "sdk", *examples],
                       cwd=work, stdout=sys.stderr, check=True)
        status_output = subprocess.check_output(
            ["moon", "run", "--frozen", "--target", "native", ".", "--", "--snapshot", "-"],
            cwd=work / "status", text=True, timeout=60,
            input=("ups.status: OL\nups.test.result: 更换电池: B\nups.test.date: 07/17/12\n"
                   "outlet.4.status: off\noutlet.2.id: 2\noutlet.4.id: 2\noutlet.2.desc: 机柜: A\n"
                   "outlet.2.status: on\noutlet.count: 4.00\noutlet.0.status: on\n"
                   "outlet.4.current: 00.19\noutlet.4.current.maximum: 0.56\n"
                   "battery.voltage.nominal: 024\nbattery.voltage.cell.max: 3.44\nbattery.voltage: 24.84\n"),
        )
        readings = [line for line in status_output.splitlines()
                    if line.startswith(("low_battery=", "ups.test.", "outlet.", "battery.voltage"))]
        if readings != ["low_battery=false", "ups.test.result=更换电池: B", "ups.test.date=07/17/12",
                        "outlet.4.current=00.19 A", "battery.voltage.nominal=024 V", "battery.voltage=24.84 V",
                        "outlet.4.id=2", "outlet.4.status=off", "outlet.2.id=2",
                        "outlet.2.desc=机柜: A", "outlet.2.status=on"]:
            raise SystemExit(f"Unexpected packaged status readings: {readings!r}")
        if args.check_query:
            def run_query(*args, input_text=None):
                return subprocess.check_output(
                    ["moon", "run", "--frozen", "--target", "native", ".", "--", *args],
                    cwd=work / "query", text=True, timeout=60, input=input_text,
                    env={k: v for k, v in os.environ.items() if not k.startswith("MOONNUT_")},
                )

            empty = run_query("127.0.0.1", "1", "--plaintext", "--device-snapshots")
            if empty != "[]\n":
                raise SystemExit(f"Expected an empty device snapshot report, got {empty!r}")
            saved = work / "listing.txt"
            listing = "ups.id: 机房: B\r\nups.id: \r\nbattery.voltage: 001.50\r\n"
            saved.write_bytes(("\ufeff" + listing).encode("utf-16-le"))
            rows = json.loads(run_query("--snapshot", saved, "--json"))
            if rows != [{"name": "ups.id", "value": "机房: B"}, {"name": "ups.id", "value": ""},
                        {"name": "battery.voltage", "value": "001.50"}]:
                raise SystemExit(f"Unexpected rows from the saved listing: {rows!r}")
            piped = run_query("--snapshot", "-", "--json", input_text=listing)
            if json.loads(piped) != rows:
                raise SystemExit(f"Standard input and file produced different rows: {piped!r}")

            if run_query("--snapshot", saved, "BATTERY.VOLTAGE") != "001.50\n":
                raise SystemExit("Scalar lookup changed the saved numeric spelling")
            empty_value = run_query("--snapshot", "-", "ups.contact", "--json",
                                    input_text="ups.contact: \n")
            if json.loads(empty_value) != {"name": "ups.contact", "value": ""}:
                raise SystemExit(f"Unexpected empty scalar: {empty_value!r}")
            for name in ("missing.variable", "ups.id"):
                try:
                    run_query("--snapshot", saved, name)
                except subprocess.CalledProcessError as error:
                    if (error.returncode, error.output) != (1, ""):
                        raise
                else:
                    raise SystemExit(f"Expected missing or repeated {name} to fail")

        app = work / "power_events"
        frames = (
            ("OL CHRG", ""),
            ("OB", "ONBATT\n"),
            ("OB LB", "LOWBATT\n"),
            ("OB LB", ""),
            ("OL CHRG", "ONLINE\n"),
        )
        files = []
        expected = ""
        for index, (status, added) in enumerate(frames, 1):
            name = f"sample-{index}.txt"
            encoding = "utf-16" if index == 4 else "utf-8"
            (app / name).write_bytes(f"ups.status: {status}\r\n".encode(encoding))
            files.append(name)
            expected += added
            result = subprocess.run(
                ["moon", "run", "--frozen", "--target", "native", ".", "--", "--snapshots", *files],
                cwd=app, stdout=subprocess.PIPE, text=True, check=True,
            )
            if result.stdout != expected:
                raise SystemExit(
                    f"Snapshot {index} ({status}): expected {expected!r}, got {result.stdout!r}"
                )
        args = ["--named-snapshots"]
        for ups, detail in (("missing", None), ("literal", "n/a"), ("empty", ""), ("rack", "告警: [A]  ")):
            sample = app / f"{ups}.txt"
            sample.write_text("ups.status: OL ALARM\n" + (
                "" if detail is None else f"ups.alarm: {detail}\n"), encoding="utf-8")
            args.extend((ups, str(sample)))
        args.extend(("rack", files[-1]))
        bypass = app / "bypass.txt"
        bypass.write_text("ups.status: OL BYPASS\n", encoding="utf-8")
        for ups, sample in (("a", bypass), ("b", bypass), ("a", bypass),
                            ("b", files[-1]), ("a", files[-1])):
            args.extend((ups, str(sample)))
        named = subprocess.check_output(
            ["moon", "run", "--frozen", "--target", "native", ".", "--", *args],
            cwd=app, text=True, timeout=60,
        )
        events = [json.loads(line) for line in named.splitlines()]
        if events != [
            {"ups": "missing", "event": "ALARM n/a"},
            {"ups": "literal", "event": "ALARM n/a", "ups.alarm": "n/a"},
            {"ups": "empty", "event": "ALARM ", "ups.alarm": ""},
            {"ups": "rack", "event": "ALARM 告警: [A]  ", "ups.alarm": "告警: [A]  "},
            {"ups": "rack", "event": "NOTALARM"},
            {"ups": "a", "event": "BYPASS"},
            {"ups": "b", "event": "BYPASS"},
            {"ups": "b", "event": "NOTBYPASS"},
            {"ups": "a", "event": "NOTBYPASS"},
        ]:
            raise SystemExit(f"Unexpected named power events: {events!r}")
        print(result.stdout, end="")


if __name__ == "__main__":
    main()
