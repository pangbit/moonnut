"""Check live, saved and named power events using synthetic samples."""

import argparse
import json
from contextlib import ExitStack
from pathlib import Path
import subprocess
import tempfile

from sample_services_integration import accept, bind_endpoint


FRAMES = [
    ("OL", None),
    ("OL ALARM", "温度偏高"),
    ("OL ALARM", "温度偏高"),
    ("OL ALARM", "输入异常"),
    ("OL", None),
]
EXPECTED = "ALARM 温度偏高\nALARM 输入异常\nNOTALARM\n"


def check_alarm_events(binary, frames, expected):
    with tempfile.TemporaryDirectory() as tmp:
        files = []
        listings = []
        for index, (status, alarm) in enumerate(frames, 1):
            rows = [("ups.status", status)]
            if alarm is not None:
                rows.append(("ups.alarm", alarm))
            path = Path(tmp) / f"sample-{index}.txt"
            # The repeated alarm can arrive from a differently encoded saved file.
            encoding = "utf-16" if index == 3 else "utf-8-sig"
            path.write_bytes("".join(f"{key}: {value}\r\n" for key, value in rows).encode(encoding))
            files.append(path)
            listings.append("BEGIN LIST VAR demo\n" +
                            "".join(f'VAR demo {key} "{value}"\n' for key, value in rows) +
                            "END LIST VAR demo\n")

        saved = subprocess.run([binary, "--snapshots", *files], capture_output=True,
                               text=True, timeout=6, check=True)
        assert (saved.stdout, saved.stderr) == (expected, ""), (saved.stdout, saved.stderr)

        assert run_live(binary, listings) == (0, saved.stdout, "")
        with_gaps = [*listings[:2], "ERR DATA-STALE\n", listings[2],
                     "ERR DRIVER-NOT-CONNECTED\n", *listings[3:]]
        assert run_live(binary, with_gaps) == (
            1, saved.stdout, f"Sample 3 of {len(with_gaps)}: DATA-STALE\n"
                             f"Sample 5 of {len(with_gaps)}: DRIVER-NOT-CONNECTED\n")


def check_overload(binary):
    def sample(status):
        return ("BEGIN LIST VAR demo\n"
                f'VAR demo ups.status "{status}"\n'
                'VAR demo ups.load "105.00"\n'
                'VAR demo ups.load.high "90"\n'
                "END LIST VAR demo\n")

    normal, active = sample("OL"), sample("OL OVER")
    frames = [normal, active, "ERR DATA-STALE\n", active, normal, normal]
    assert run_live(binary, frames) == (1, "OVER\nNOTOVER\n", "Sample 3 of 6: DATA-STALE\n")


def check_regulation(binary):
    def sample(status, volts):
        return ("BEGIN LIST VAR demo\n"
                f'VAR demo ups.status "{status}"\nVAR demo input.voltage "{volts}"\n'
                "END LIST VAR demo\n")

    frames = [sample("OL", "260"), sample("OL BOOST", "198"), "ERR DATA-STALE\n",
              sample("OL BOOST", "199"), sample("OL TRIM", "253"), sample("OL TRIM", "254"),
              sample("OL BOOST", "201"), sample("OL", "230")]
    assert run_live(binary, frames) == (
        1, "BOOST\nNOTBOOST\nTRIM\nNOTTRIM\nBOOST\nNOTBOOST\n", "Sample 3 of 8: DATA-STALE\n")


def check_bypass(binary):
    def listing(status):
        return ("BEGIN LIST VAR demo\n"
                f'VAR demo ups.status "{status}"\n'
                'VAR demo input.bypass.voltage "230.0"\n'
                "END LIST VAR demo\n")

    active, normal = listing("OL BYPASS"), listing("OL")
    frames = [normal, active, "ERR DATA-STALE\n", active, normal, normal]
    assert run_live(binary, frames) == (
        1, "BYPASS\nNOTBYPASS\n", "Sample 3 of 6: DATA-STALE\n")


def named_events(binary, samples):
    with tempfile.TemporaryDirectory() as tmp:
        args = [binary, "--named-snapshots"]
        for index, (ups, snapshot) in enumerate(samples):
            path = Path(tmp) / f"sample-{index}.txt"
            path.write_text(snapshot, encoding="utf-8")
            args.extend((ups, path))
        result = subprocess.run(args, capture_output=True, text=True, timeout=6, check=True)
    assert result.stderr == ""
    return [json.loads(line) for line in result.stdout.splitlines()]


def check_named_regulation(binary):
    samples = [
        ("a", "ups.status: OL BOOST\ninput.voltage: 0198.50\n"),
        ("b", "ups.status: OL TRIM\ninput.voltage.nominal: 240\n"),
        ("a", "ups.status: OL BOOST\ninput.voltage: 199\n"),
        ("b", "ups.status: OL\ninput.voltage: 225\ninput.voltage: 230\n"),
        ("a", "ups.status: OL TRIM\ninput.voltage: 253.00\n"),
        ("a", "ups.status: OL\ninput.voltage: unavailable\n"),
    ]
    assert named_events(binary, samples) == [
        {"ups": "a", "event": "BOOST", "input.voltage": "0198.50"},
        {"ups": "b", "event": "TRIM"}, {"ups": "b", "event": "NOTTRIM"},
        {"ups": "a", "event": "NOTBOOST", "input.voltage": "253.00"},
        {"ups": "a", "event": "TRIM", "input.voltage": "253.00"},
        {"ups": "a", "event": "NOTTRIM"},
    ]


def check_named_transfers(binary):
    reason = '输入: "A"'
    frames = [
        ("a", "OL", ["last transfer"]), ("b", "OL", []),
        ("a", "OB", [reason]), ("b", "OB", []),
        ("a", "OB", ["updated reason"]), ("a", "OL", [reason]),
        ("b", "OL", []), ("a", "OB LB", ["first", "second"]), ("b", "OB", [""]),
    ]
    samples = [(ups, f"ups.status: {status}\n" + "".join(f"input.transfer.reason: {v}\n" for v in reasons))
               for ups, status, reasons in frames]
    assert named_events(binary, samples) == [
        {"ups": "a", "event": "ONBATT", "input.transfer.reason": reason},
        {"ups": "b", "event": "ONBATT"}, {"ups": "a", "event": "ONLINE"},
        {"ups": "b", "event": "ONLINE"}, {"ups": "a", "event": "ONBATT"},
        {"ups": "a", "event": "LOWBATT"}, {"ups": "b", "event": "ONBATT"},
    ]


def run_live(binary, listings):
    with ExitStack() as stack:
        listener = bind_endpoint(stack)
        listener.listen(1)
        address = f"127.0.0.1:{listener.getsockname()[1]}"
        process = subprocess.Popen([binary, "--live", address, "demo", str(len(listings))],
                                   stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, text=True)
        try:
            conn, stream = accept(stack, listener)
            assert stream.readline() == b"STARTTLS\n"
            conn.sendall(b"ERR FEATURE-NOT-SUPPORTED\n")
            for listing in listings:
                request = stream.readline()
                assert request == b'LIST VAR "demo"\n', request
                conn.sendall(listing.encode("utf-8"))
            assert stream.read(1) == b"", "unexpected request after last sample"
            out, err = process.communicate(timeout=6)
            return process.returncode, out, err
        finally:
            if process.poll() is None:
                process.kill()
            process.communicate()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path, help="path to the native power_events executable")
    binary = parser.parse_args().binary.resolve(strict=True)
    check_alarm_events(binary, FRAMES, EXPECTED)
    check_alarm_events(binary, [
        ("OL", None), ("OB OVER ALARM", "High load"), ("OB OVER ALARM", "High load"),
        ("OL", None), ("OL ALARM OVER", "Check load"), ("OL", None),
        ("OL OVER ALARM", "New event"), ("OL OVER ALARM", "Check cable"),
    ], "ONBATT\nOVER\nALARM High load\nNOTALARM\nNOTOVER\nONLINE\nALARM Check load\n"
       "OVER\nNOTALARM\nNOTOVER\nOVER\nALARM New event\nALARM Check cable\n")
    check_alarm_events(binary, [
        ("OL", None), ("OL ALARM", None), ("OL ALARM", ""), ("OL ALARM", ""),
        ("OL ALARM", "Input: low"), ("OL ALARM", None), ("OL ALARM", "Input: low"),
        ("OL ALARM", ""), ("OL", None),
    ], "ALARM n/a\nALARM Input: low\nALARM \nNOTALARM\n")
    check_named_transfers(binary)
    check_named_regulation(binary)
    check_overload(binary)
    check_bypass(binary)
    check_regulation(binary)
    print("Passed: named regulation events retain only their own sample's measured input voltage.")
    print("Passed: regulation changes, direct switches and repeats across a stale sample.")
    print("Passed: bypass transitions survived a stale sample and ignored voltage alone.")
    print("Passed: one reported overload and one clear across repeated and stale samples.")
    print("Passed: missing then empty alarm text stayed silent until a detail changed.")
    print("Passed: named ONBATT events used only their own sample's transfer reason.")
    print("Passed: live and saved readings produced the same three alarm events in five samples.")
    print("Passed: two unavailable samples were reported and later events used the same session.")
