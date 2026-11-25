"""Run the Linux read-only checks or replay saved samples with prebuilt native examples."""

import argparse
import json
from pathlib import Path
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def run(*args):
    subprocess.run(args, cwd=ROOT, check=True)


def check_battery_charge(status):
    cases = (
        ("OB", [("battery.charge", "019.50"), ("battery.charge.approx", "<85"),
                ("battery.charge.low", "020"), ("battery.charge.warning", "050"),
                ("battery.charge.restart", "30")],
         ["battery.charge=019.50 %", "battery.charge.approx=<85", "battery.charge.low=020 %",
          "battery.charge.warning=050 %", "battery.charge.restart=30 %"]),
        ("OB", [("battery.charge.approx", "> 75%")], ["battery.charge.approx=> 75%"]),
        ("OL", [("battery.charge.low", "20")], ["battery.charge.low=20 %"]),
        ("OB LB", [("battery.charge", "090.0")], ["battery.charge=090.0 %"]),
        ("OB", [("battery.charge", "1"), ("battery.charge", "2"),
                ("battery.charge.approx", ""), ("battery.charge.warning", "unknown")], []),
    )
    for flags, rows, expected in cases:
        listing = f"ups.status: {flags}\n" + "".join(f"{key}: {value}\n" for key, value in rows)
        output = subprocess.check_output([status, "--snapshot", "-"], input=listing,
                                         text=True, timeout=5).splitlines()
        reported = [s for s in output if s.startswith(("battery.charge=", "battery.charge."))]
        low = [s for s in output if s.startswith("low_battery=")]
        if reported != expected or low != ["low_battery=" + str("LB" in flags.split()).lower()]:
            raise SystemExit(f"Incorrect battery charge or LB status: {reported!r}, {low!r}")


def check_query_exports(query, status):
    exporter = [sys.executable, ROOT / "scripts/export_upsc_snapshot.py"]
    batch = ROOT / "samples/device-snapshots.json"
    listing = subprocess.check_output([*exporter, "--ups", "zeta", batch], timeout=5)
    if listing != b"ups.status: OL CHRG\nbattery.voltage: 001.50\n":
        raise SystemExit(f"Unexpected listing from the saved batch: {listing!r}")
    details = subprocess.check_output([status, "--snapshot", "-"], input=listing, timeout=5)
    if not {b"raw=OL CHRG", b"battery.voltage=001.50 V"}.issubset(details.splitlines()):
        raise SystemExit(f"Status could not replay the exported listing: {details!r}")
    if subprocess.check_output([*exporter, "--ups", "idle", batch], timeout=5):
        raise SystemExit("Expected an empty listing for idle")

    for ups, reason in (("unlisted", "absent from the export"), ("absent", "UNKNOWN-UPS"),
                        ("stale", "DATA-STALE")):
        result = subprocess.run([*exporter, "--ups", ups, batch], capture_output=True, timeout=5)
        if result.returncode == 0 or result.stdout or reason.encode() not in result.stderr:
            raise SystemExit(f"Incorrect export outcome for {ups}: {result!r}")

    source = "ups.id: 机房: B\nups.id: \nbattery.voltage: 026.40\n".encode("utf-8")
    ordered = subprocess.check_output([query, "--snapshot", "-", "--json"], input=source, timeout=5)
    for encoding in ("utf-8", "utf-8-sig", "utf-16"):
        redirected = ordered.decode("utf-8").encode(encoding)
        restored = subprocess.check_output([*exporter, "-"], input=redirected, timeout=5)
        if restored != source:
            raise SystemExit(f"{encoding} JSON rows did not round-trip: {restored!r}")
    wrong_format = subprocess.run([*exporter, "--ups", "rack", "-"], input=ordered,
                                  capture_output=True, timeout=5)
    if wrong_format.returncode == 0 or wrong_format.stdout or b"--device-snapshots" not in wrong_format.stderr:
        raise SystemExit("Unlabelled variable rows were accepted as a named device")
    print("Saved query exports retained complete readings, device errors and ordered variable rows.")


def check_snapshot_comparison(query):
    compare = [sys.executable, ROOT / "scripts/compare_upsc_snapshots.py", "--query", query]
    online = ROOT / "samples/ups.txt"
    battery = ROOT / "samples/on-battery.txt"
    changed = subprocess.check_output([*compare, online, battery], timeout=5)
    if changed.splitlines() != [b"-battery.charge: 95", b"-ups.status: OL CHRG",
                                b"+battery.charge: 60", b"+ups.status: OB DISCHRG"]:
        raise SystemExit(f"Unexpected changes between supplied listings: {changed!r}")
    with tempfile.TemporaryDirectory() as tmp:
        left, right = Path(tmp) / "before.txt", Path(tmp) / "after.txt"
        left.write_bytes(b"battery.voltage: 026.40\n")
        right.write_bytes(b"battery.voltage: 024.50\n")
        quiet = subprocess.run([*compare, left, right], capture_output=True, timeout=5)
        if quiet.returncode != 1 or quiet.stdout or quiet.stderr:
            raise SystemExit(f"Numeric measurement drift was reported: {quiet!r}")
        left.write_bytes(b"ups.status: OL\nbattery.voltage: 24.84\nbattery.voltage.nominal: 024\n"
                         b"ambient.3.humidity: 0.00\nups.power: \nbattery.temperature: -02.50\n")
        right.write_bytes(b"ups.status: OL\nbattery.voltage.nominal: 024\n"
                          b"ambient.3.humidity: unavailable\nups.power: 00500\nbattery.temperature: +01.25\n")
        removed = [b"ambient.3.humidity: 0.00", b"battery.voltage: 24.84", b"ups.power: "]
        added = [b"ambient.3.humidity: unavailable", b"ups.power: 00500"]
        for before, after, minus, plus in ((left, right, removed, added), (right, left, added, removed)):
            observed = subprocess.check_output([*compare, "--show-measurement-gaps", before, after], timeout=5)
            if observed.splitlines() != [b"-" + row for row in minus] + [b"+" + row for row in plus]:
                raise SystemExit(f"Unexpected measurement gaps: {observed!r}")
        right.write_bytes(b"")
        for before, after in ((online, right), (right, online)):
            result = subprocess.run([*compare, before, after], capture_output=True, timeout=5)
            if result.returncode != 2 or result.stdout or b"no variable rows" not in result.stderr:
                raise SystemExit(f"An empty capture produced a comparison: {result!r}")
    print("Saved comparison detected status changes and measurement gaps, filtered drift and rejected empty captures.")


def check_saved_examples(query, status, power_events):
    check_query_exports(query, status)
    check_snapshot_comparison(query)
    samples = ROOT / "samples"
    online = samples / "ups.txt"
    on_battery = samples / "on-battery.txt"
    low = samples / "low-battery.txt"
    rows = json.loads(subprocess.check_output([query, "--snapshot", online, "--json"], timeout=5))
    expected = []
    for line in online.read_text(encoding="utf-8").splitlines():
        name, value = line.split(": ", 1)
        expected.append({"name": name, "value": value})
    if rows != expected:
        raise SystemExit(f"Unexpected saved variable rows: {rows!r}")
    voltage = subprocess.check_output([query, "--snapshot", online, "battery.voltage"], text=True, timeout=5)
    if voltage != "026.40\n":
        raise SystemExit(f"Unexpected saved battery voltage: {voltage!r}")
    with online.open("rb") as listing:
        details = subprocess.check_output([status, "--snapshot", "-"], stdin=listing, text=True, timeout=5)
    if not {"raw=OL CHRG", "online=true", "battery.voltage=026.40 V"}.issubset(details.splitlines()):
        raise SystemExit(f"Unexpected saved status: {details!r}")

    files = []
    events = ""
    for path, added in ((online, ""), (on_battery, "ONBATT\n"), (low, "LOWBATT\n"),
                        (low, ""), (online, "ONLINE\n")):
        files.append(path)
        events += added
        actual = subprocess.check_output([power_events, "--snapshots", *files], text=True, timeout=5)
        if actual != events:
            raise SystemExit(f"Unexpected events at poll {len(files)}: expected {events!r}, got {actual!r}")
    print("Read battery.voltage=026.40. Five saved polls emitted ONBATT, LOWBATT and ONLINE.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target-dir", type=Path, default=ROOT / "_build",
                        help="native build directory (default: the checkout's _build)")
    parser.add_argument("--skip-package", action="store_true",
                        help="run checkout checks only when testing the package separately")
    parser.add_argument("--saved-examples", nargs=3, type=Path, metavar=("QUERY", "STATUS", "POWER_EVENTS"),
                        help="check the supplied snapshots offline with three prebuilt example executables")
    args = parser.parse_args()
    if args.saved_examples:
        for binary in args.saved_examples:
            if not binary.is_file():
                parser.error(f"example executable not found: {binary}")
        check_saved_examples(*(binary.resolve() for binary in args.saved_examples))
        return
    run(sys.executable, "scripts/test_review_service_samples.py")
    target = args.target_dir.resolve()
    native = ["--target", "native", "--target-dir", target]
    run("moon", "check", *native)
    run("moon", "build", "--frozen", *native)
    run("moon", "test", "--frozen", *native, "snapshot_test.mbt")
    for pattern in ("PyNUT scalar maps*", "optional sensor reads*"):
        run("moon", "test", "--frozen", *native, "client_wbtest.mbt", "--filter", pattern)
    run("moon", "test", "--frozen", *native, "cpp_members_test.mbt", "--filter",
        "C++ child equality uses parent handle identity*")
    run("moon", "test", "--frozen", *native, "session_wbtest.mbt", "--filter", "device snapshots *")
    run("moon", "test", "--frozen", *native, "examples/sample_services")
    binaries = target / "native/debug/build"
    status = binaries / "examples/status/status.exe"
    check_saved_examples(binaries / "examples/query/query.exe", status,
                         binaries / "examples/power_events/power_events.exe")
    check_battery_charge(status)
    expected = subprocess.check_output([status, "OL CHRG"], timeout=5)
    from_pipe = subprocess.check_output(
        [status, "--snapshot", "-"], input=b"ups.id: demo\nups.status: OL CHRG\n", timeout=5)
    if from_pipe != expected:
        raise SystemExit("Piped upsc listing produced different status flags")
    for rows, duration in (
        (b"battery.runtime: 90061\n", b"25:01:01"),
        (b"battery.runtime: 0\n", b"00:00:00"),
        (b"battery.runtime: unknown\n", None),
        (b"battery.runtime: 60\nbattery.runtime: 61\n", None),
    ):
        output = subprocess.check_output(
            [status, "--snapshot", "-"], input=b"ups.status: OL CHRG\n" + rows, timeout=5)
        lines = output.splitlines(keepends=True)
        runtime = [line for line in lines if line.startswith(b"battery_runtime=")]
        wanted = [] if duration is None else [b"battery_runtime=" + duration + b"\n"]
        if runtime != wanted or b"".join(line for line in lines if line not in runtime) != expected:
            raise SystemExit(f"Incorrect battery runtime or status flags for {rows!r}")
    sensors = (b"battery.temperature: -02.50\nambient.2.temperature: 018.125\n"
               b"ups.temperature: 042.70\nambient.temperature: 0.00\n"
               b"ambient.3.temperature: 4\nambient.3.temperature: 5\n"
               b"ambient.4.temperature: unknown\nambient.2.temperature.high: 40\n"
               b"ambient.humidity: 038.8\nambient.0.humidity: 038.8\nambient.2.humidity: 041.50\n"
               b"ambient.3.humidity: 3\nambient.3.humidity: 4\nambient.4.humidity: 0.00\n"
               b"ambient.5.humidity: unavailable\nambient.4.humidity.maximum: 60\n"
               b"ambient.2.name: Inlet A\nambient.2.present: yes\nambient.3.present: no\n"
               b"ambient.4.name: A\nambient.4.name: B\nambient.present: unknown\n")
    output = subprocess.check_output(
        [status, "--snapshot", "-"], input=b"ups.status: OL\n" + sensors, timeout=5).decode()
    displayed = [line for line in output.splitlines() if line.endswith(" °C")]
    if displayed != ["battery.temperature=-02.50 °C", "ambient.2.temperature=018.125 °C",
                     "ups.temperature=042.70 °C", "ambient.temperature=0.00 °C"]:
        raise SystemExit(f"Incorrect temperature sources, precision or order: {displayed!r}")
    humidity = [line for line in output.splitlines() if line.endswith(" %RH")]
    if humidity != ["ambient.humidity=038.8 %RH", "ambient.0.humidity=038.8 %RH",
                    "ambient.2.humidity=041.50 %RH", "ambient.4.humidity=0.00 %RH"]:
        raise SystemExit(f"Incorrect relative humidity sources, precision or order: {humidity!r}")
    details = [line for line in output.splitlines()
               if line.partition("=")[0].endswith((".name", ".present"))]
    if details != ["ambient.2.name=Inlet A", "ambient.2.present=yes",
                   "ambient.3.present=no", "ambient.present=unknown"]:
        raise SystemExit(f"Incorrect ambient probe details: {details!r}")
    power = (b"ups.realpower: 00300.50\nups.power: 00500\noutput.L1.power: 35700\n"
             b"outlet.1.realpower: 0.00\noutlet.4.power: 46.00\noutlet.4.realpower: 28.00\n"
             b"outlet.3.power: 1\noutlet.3.power: 2\noutlet.2.power: unknown\n"
             b"ups.realpower.nominal: 750\nups.load: 40\noutput.powerfactor: 0.82\n")
    output = subprocess.check_output([status, "--snapshot", "-"],
                                     input=b"ups.status: OL\n" + power, timeout=5).decode()
    measured = [line for line in output.splitlines() if line.endswith((" W", " VA"))]
    if measured != ["ups.realpower=00300.50 W", "ups.power=00500 VA", "output.L1.power=35700 VA",
                    "outlet.1.realpower=0.00 W", "outlet.4.power=46.00 VA", "outlet.4.realpower=28.00 W"]:
        raise SystemExit(f"Incorrect measured power or units: {measured!r}")
    for rows, wanted in (
        ("input.source: 02\ninput.transfer.reason: line voltage notch or spike\n",
         ["input.source=02", "input.transfer.reason=line voltage notch or spike"]),
        ("ups.test.result: 电池: OK\nups.test.date: 07/17/12\n",
         ["ups.test.result=电池: OK", "ups.test.date=07/17/12"]),
        ("ups.test.result: Done\nups.test.result: Pending\nups.test.date: 17.07.12\n",
         ["ups.test.date=17.07.12"]),
        ("ups.test.date: \nups.test.result: Test in progress\n", ["ups.test.result=Test in progress"]),
        ("ups.test.interval: 1209600\n", []),
        ("battery.date.maintenance: 11/13/24\nbattery.date: 11/14/20\nbattery.mfr.date: 2005/04/02\n",
         ["battery.date.maintenance=11/13/24", "battery.date=11/14/20", "battery.mfr.date=2005/04/02"]),
        ("battery.date: 11/14/20\nbattery.date: 11/15/20\nbattery.mfr.date: \n"
         "battery.date.maintenance: Q2: 2027\n", ["battery.date.maintenance=Q2: 2027"]),
        ("ups.mfr.date: 10/17/96\nups.test.date: 07/17/12\n", ["ups.test.date=07/17/12"]),
        ("battery.packs: 1\nbattery.packs.external: 02\nbattery.packs.bad: 0\n",
         ["battery.packs=1", "battery.packs.external=02", "battery.packs.bad=0"]),
        ("battery.packs: 1\nbattery.packs: 2\nbattery.packs.external: 02\n",
         ["battery.packs.external=02"]),
        ("battery.packs.bad: 1\n", ["battery.packs.bad=1"]),
        ("battery.status: 检查: A\nbattery.charge: 21\n", ["battery.status=检查: A"]),
        ("battery.status: 94%\nbattery.charger.status: resting\n", ["battery.status=94%"]),
        ("battery.status: ok\nbattery.status: service\n", []),
        ("battery.status: \n", []),
        ("input.frequency: 050.00\ninput.voltage: 0230.50\n",
         ["input.frequency=050.00 Hz", "input.voltage=0230.50 V"]),
        ("input.voltage: 230\ninput.voltage: 231\ninput.frequency: 60.00\n", ["input.frequency=60.00 Hz"]),
        ("input.voltage: 0.00\ninput.frequency: unavailable\n", ["input.voltage=0.00 V"]),
        ("input.L3-L1.voltage: 405.4\ninput.bypass.L1-L2.voltage: 398.3\n"
         "input.bypass.frequency: 050.00\ninput.bypass.L1-N.voltage.nominal: 230\n",
         ["input.L3-L1.voltage=405.4 V", "input.bypass.L1-L2.voltage=398.3 V", "input.bypass.frequency=050.00 Hz"]),
        ("input.voltage.nominal: 240\ninput.frequency.low: 47\n", []),
        ("input.frequency: 50.1\noutput.frequency: 59.9\noutput.inverter.L1-N.voltage: 0120.00\n",
         ["input.frequency=50.1 Hz", "output.frequency=59.9 Hz", "output.inverter.L1-N.voltage=0120.00 V"]),
        ("output.voltage: 120\noutput.voltage: 121\noutput.voltage.nominal: 120\n"
         "output.frequency.nominal: 60\noutput.bypass.frequency: 050.00\n", ["output.bypass.frequency=050.00 Hz"]),
        ("ups.load: 105.00\ninput.load: 025\ninput.L2.load: 0.00\nups.load.high: 90\n",
         ["ups.load=105.00 %", "input.load=025 %", "input.L2.load=0.00 %"]),
        ("ups.load: 25\nups.load: 28\ninput.L3.load: 021\n", ["input.L3.load=021 %"]),
        ("ups.load.high: 90\nups.power: 500\nups.power.nominal: 1000\n", []),
        ("input.source.preferred: 01\ninput.transfer.low: 91\n", []),
        ("input.source: 01\ninput.source: 02\ninput.transfer.reason: \n", []),
    ):
        output = subprocess.check_output([status, "--snapshot", "-"], text=True, timeout=5,
                                         input="ups.status: OL\n" + rows)
        prefixes = ("input.", "output.", "ups.test.", "ups.load", "battery.date", "battery.mfr.date",
                    "battery.packs", "battery.status=")
        observed = [line for line in output.splitlines() if line.startswith(prefixes)]
        if observed != wanted:
            raise SystemExit(f"Incorrect status snapshot detail: {observed!r}")
    for flags, rows, wanted in (
        ("OL ALARM", "ups.alarm: 温度: [A] [B]\n", ["alarm=true", "ups.alarm=温度: [A] [B]"]),
        ("OL ALARM", "ups.alarm: \n", ["alarm=true", "ups.alarm="]),
        ("OL ALARM", "", ["alarm=true"]),
        ("OL ALARM", "ups.alarm: A\nups.alarm: B\n", ["alarm=true"]),
        ("OL", "ups.alarm: Retained: check log\n", ["alarm=false", "ups.alarm=Retained: check log"]),
        ("OL XALARM", "", ["alarm=false"]),
        ("OB ALARM", "ups.beeper.status: muted\nups.alarm: Overheat\n",
         ["alarm=true", "ups.beeper.status=muted", "ups.alarm=Overheat"]),
        ("OL", "ups.beeper.status: enabled\n", ["alarm=false", "ups.beeper.status=enabled"]),
        ("OL", "ups.beeper.status: disabled\n", ["alarm=false", "ups.beeper.status=disabled"]),
        ("OL ALARM", "ups.beeper.status: muted\nups.beeper.status: enabled\n", ["alarm=true"]),
        ("OL", "ups.beeper.status: \n", ["alarm=false"]),
    ):
        sample = f"ups.status: {flags}\n" + rows
        output = subprocess.check_output([status, "--snapshot", "-"], input=sample, text=True, timeout=5)
        actual = [line for line in output.splitlines()
                  if line.startswith(("alarm=", "ups.alarm=", "ups.beeper.status="))]
        if actual != wanted:
            raise SystemExit(f"Incorrect alarm flag or detail: {actual!r}")
    for flags, reports, charging in (
        ("OL", ["charging"], "true"), ("OB", ["discharging"], "false"),
        ("OL CHRG", ["floating"], "false"), ("OL", ["resting"], "false"),
        ("OL", ["vendor-mode"], "unknown"), ("OL CHRG", [""], "unknown"),
        ("OL", ["charging", "resting"], "unknown"),
    ):
        sample = f"ups.status: {flags}\n" + "".join(f"battery.charger.status: {v}\n" for v in reports)
        output = subprocess.check_output([status, "--snapshot", "-"], input=sample,
                                         text=True, timeout=5).splitlines()
        actual = [s for s in output if s.startswith(("charging=", "battery.charger.status="))]
        wanted = [f"charging={charging}"]
        if len(reports) == 1 and reports[0]:
            wanted.append(f"battery.charger.status={reports[0]}")
        if actual != wanted:
            raise SystemExit(f"Incorrect charger state for {sample!r}: {actual!r}")
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        for script, tool, extra in (
            ("upsrw_options_integration.py", "upsrw", ["--query", binaries / "examples/query/query.exe"]),
            ("upslog_logfile_integration.py", "upslog", []),
            ("upslog_recovery_integration.py", "upslog", ["--scenario", "shared-file"]),
        ):
            run(sys.executable, "scripts/" + script, "--binary", binaries / "cmd" / tool / (tool + ".exe"),
                "--evidence", work / (script + ".json"), *extra)
        run(sys.executable, "scripts/cli_json_smoke.py",
            "--binary", binaries / "examples/query/query.exe")
        for sampler, modes in (
            ("sample_devices", [[], ["--refresh"]]),
            ("sample_services", [[], ["--partial-list"], ["--offline-at-start"],
                                 ["--pending-read"], ["--driver-unavailable"]]),
        ):
            executable = binaries / "examples" / sampler / (sampler + ".exe")
            for options in modes:
                run(sys.executable, f"scripts/{sampler}_integration.py", *options, executable)
        run(sys.executable, "scripts/power_events_integration.py",
            binaries / "examples/power_events/power_events.exe")
        if not args.skip_package:
            run(sys.executable, "scripts/packaged_snapshot_smoke.py", "--check-query")


if __name__ == "__main__":
    main()
