"""Run the same-named UPS example against two private loopback sockets."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import select
import socket
import subprocess


def bind_endpoint(stack):
    listener = stack.enter_context(socket.socket())
    listener.bind(("127.0.0.1", 0))
    listener.settimeout(4)
    return listener


def accept(stack, listener):
    conn, _ = listener.accept()
    stack.enter_context(conn)
    conn.settimeout(4)
    return conn, stack.enter_context(conn.makefile("rb"))


def reply(stream, status, charge):
    conn, reader = stream
    request = reader.readline()
    assert request == b"LIST VAR rack\n", request
    conn.sendall((
        "BEGIN LIST VAR rack\n"
        f'VAR rack ups.status "{status}"\n'
        f'VAR rack battery.charge "{charge}"\n'
        "END LIST VAR rack\n"
    ).encode())
    return {"values": {"ups.status": [status], "battery.charge": [charge]}}


def check(executable, offline_at_start=False):
    with ExitStack() as stack:
        a, b = bind_endpoint(stack), bind_endpoint(stack)
        listening = [b]
        b.listen(2)
        if not offline_at_start:
            a.listen(2)
            listening.append(a)
        ports = [s.getsockname()[1] for s in (a, b)]
        process = subprocess.Popen(
            [str(executable), *map(str, ports), "rack"], stdin=subprocess.PIPE,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0,
        )
        try:
            left = None if offline_at_start else accept(stack, a)
            right = accept(stack, b)
            if offline_at_start:
                actions = ("poll", "retry", "poll", "retry", "poll")
            else:
                actions = ("poll", "poll", "poll", "retry")
            for number, action in enumerate(actions, 1):
                process.stdin.write((action + "\n").encode())
                if offline_at_start and number < 4:
                    result = {"error": "connect_failed"}
                elif number == 1:
                    result = reply(left, "OL", "95")
                    left[0].shutdown(socket.SHUT_WR)
                    left[1].close()
                    left[0].close()
                elif number == 2:
                    result = {"error": "transport_closed"}
                elif number == 3:
                    result = {"error": "disconnected"}
                elif number == 4:
                    left = accept(stack, a)
                    result = reply(left, "OB", "64")
                else:
                    result = reply(left, "OL", "65")
                healthy = reply(right, "OB", str(85 - number))
                expected = [
                    {"host": "127.0.0.1", "port": port, "ups": "rack", **sample}
                    for port, sample in zip(ports, (result, healthy))
                ]
                assert select.select([process.stdout], [], [], 4)[0], "no round result"
                row = json.loads(process.stdout.readline())
                assert row == {"round": number, "samples": expected}, row
                assert not select.select(listening, [], [], 0)[0], "unscheduled connection"
                if offline_at_start and number == 2:
                    # The port has been reserved since startup. The next poll
                    # must leave A untouched even though it now accepts connections.
                    a.listen(2)
                    listening.append(a)
            out, err = process.communicate(timeout=4)
            assert (process.returncode, out, err) == (0, b"", b""), (out, err)
            assert left[1].read(1) == right[1].read(1) == b"", "extra request"
            assert not select.select([a, b], [], [], 0)[0], "extra connection"
        finally:
            if process.poll() is None:
                process.kill()
            process.communicate()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--offline-at-start", action="store_true",
                        help="bring the first service online between rounds")
    parser.add_argument("sampler", type=Path, help="path to the sample_services executable")
    args = parser.parse_args()
    check(args.sampler.resolve(strict=True), args.offline_at_start)
    if args.offline_at_start:
        print("Passed 5 rounds: 10 source-qualified records, 1 connection each to A and B.")
    else:
        print("Passed 4 rounds: 8 source-qualified records, 2 connections to A and 1 to B.")
