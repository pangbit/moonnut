#!/usr/bin/env python3
"""Check per-device sampling against one local read-only fixture."""

import argparse
import json
import socket
import subprocess
from pathlib import Path


def check(command, *, refresh=False):
    if refresh:
        rounds = [
            {"rack-a": ("OL", "95"), "rack-b": ("OL", "81")},
            {"rack-a": ("OL", "96"), "rack-b": ("OL", "82"), "rack-c": ("OB", "1")},
            {"rack-a": "UNKNOWN-UPS", "rack-b": ("OL", "83"), "rack-c": ("OB", "0")},
            {"rack-b": ("OL", "84")},
        ]
    else:
        rounds = [
            {"rack-a": ("OL", "95"), "rack-b": ("OL", "81")},
            {"rack-a": "DATA-STALE", "rack-b": ("OL", "82")},
            {"rack-a": "DRIVER-NOT-CONNECTED", "rack-b": ("OL", "83")},
            {"rack-a": "UNKNOWN-UPS", "rack-b": ("OL", "84")},
            {"rack-a": ("OB", "64"), "rack-b": ("OL", "85")},
        ]
    expected = []
    requests = []
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        listener.settimeout(5)
        port = listener.getsockname()[1]
        process = subprocess.Popen(
            [*command, str(port), str(len(rounds))],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True,
        )
        try:
            connection, _ = listener.accept()
            listener.close()
            with connection, connection.makefile("rb") as incoming:
                connection.settimeout(3)

                def exchange(request, reply):
                    received = incoming.readline()
                    assert received == (request + "\n").encode(), (request, received)
                    requests.append(request)
                    connection.sendall((reply + "\n").encode())

                for number, samples in enumerate(rounds, 1):
                    if number == 1 or refresh:
                        rows = [
                            f'UPS {name} "{name.replace("-", " ").title()}"' for name in samples
                        ]
                        exchange("LIST UPS", "\n".join(["BEGIN LIST UPS", *rows, "END LIST UPS"]))
                    for name, sample in samples.items():
                        record = {"round": number, "ups": name}
                        if isinstance(sample, str):
                            reply = "ERR " + sample
                            record["error"] = sample
                        else:
                            status, charge = sample
                            reply = "\n".join([
                                f"BEGIN LIST VAR {name}",
                                f'VAR {name} ups.status "{status}"',
                                f'VAR {name} battery.charge "{charge}"',
                                rf'VAR {name} ups.id "{name} \#1"',
                                f"END LIST VAR {name}",
                            ])
                            record["values"] = {"ups.status": [status], "battery.charge": [charge],
                                                "ups.id": [f"{name} #1"]}
                        exchange("LIST VAR " + name, reply)
                        expected.append(record)
                assert incoming.read(1) == b"", "unexpected request after the last round"
            stdout, stderr = process.communicate(timeout=5)
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
    assert process.returncode == 0, (process.returncode, stderr)
    assert not stderr, stderr
    records = [json.loads(line) for line in stdout.splitlines()]
    assert records == expected, (records, expected)
    return requests, records


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--refresh", action="store_true",
                        help="run the sampler with --refresh and a changing device list")
    parser.add_argument("sampler", type=Path, help="path to the sample_devices executable")
    args = parser.parse_args()
    command = [str(args.sampler.resolve(strict=True))]
    if args.refresh:
        command.append("--refresh")
    requests, records = check(command, refresh=args.refresh)
    print(f"Passed: {len(records)} results, {len(requests)} requests, one connection.")
