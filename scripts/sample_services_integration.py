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


def read_request(stream):
    request = stream[1].readline()
    assert request == b"LIST VAR rack\n", request


def send_values(stream, status, charge):
    stream[0].sendall((
        "BEGIN LIST VAR rack\n"
        f'VAR rack ups.status "{status}"\n'
        f'VAR rack battery.charge "{charge}"\n'
        r'VAR rack ups.id "机房 \#2"' + '\nEND LIST VAR rack\n'
    ).encode())
    return {"values": {"ups.status": [status], "battery.charge": [charge], "ups.id": ["机房 #2"]}}


def reply(stream, status, charge):
    read_request(stream)
    return send_values(stream, status, charge)


def check_pending_read(executable):
    with ExitStack() as stack:
        a, b = bind_endpoint(stack), bind_endpoint(stack)
        for endpoint in (a, b):
            endpoint.listen(1)
        ports = [s.getsockname()[1] for s in (a, b)]
        process = subprocess.Popen(
            [str(executable), "--stream", *map(str, ports), "rack"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0,
        )
        try:
            left, right = accept(stack, a), accept(stack, b)
            process.stdin.write(b"poll\n")
            read_request(left)

            def expect(number, port, values, *, timeout=4):
                assert select.select([process.stdout], [], [], timeout)[0], "no sample"
                row = json.loads(process.stdout.readline())
                assert row == {"round": number, "sample": {
                    "host": "127.0.0.1", "port": port, "ups": "rack", **values,
                }}, row

            expect(1, ports[1], reply(right, "OB", "84"))
            # Receipt of B's complete stdout record releases A's pending reply.
            expect(1, ports[0], send_values(left, "OL", "95"))

            process.stdin.write(b"poll\n")
            read_request(left)
            expect(2, ports[1], reply(right, "OB", "83"))
            # A stays connected but has no reply before the five-second read deadline.
            expect(2, ports[0], {"error": "read_timeout"}, timeout=10)
            assert left[1].readline() == b"LOGOUT\n", "expected timeout cleanup"
            out, err = process.communicate(timeout=4)
            assert (process.returncode, out, err) == (0, b"", b""), (out, err)
            assert left[1].read(1) == right[1].read(1) == b"", "extra request"
            assert not select.select([a, b], [], [], 0)[0], "extra connection"
        finally:
            if process.poll() is None:
                process.kill()
            process.communicate()


def disconnect(stream):
    stream[0].shutdown(socket.SHUT_WR)
    stream[1].close()
    stream[0].close()


def driver_sample(stream, number):
    if number == 1:
        return reply(stream, "OL", "95")
    read_request(stream)
    if number <= 4:
        code = ("DATA-STALE", "DRIVER-NOT-CONNECTED", "UNKNOWN-UPS")[number - 2]
        stream[0].sendall(f"ERR {code}\n".encode())
        return {"error": code}
    if number == 5:
        stream[0].sendall(b'BEGIN LIST VAR rack\nVAR rack ups.status "OB"\n'
                          b'VAR rack ups.contact ""\nEND LIST VAR rack\n')
        return {"values": {"ups.status": ["OB"], "ups.contact": [""]}}
    stream[0].sendall(b"BEGIN LIST VAR rack\nEND LIST VAR rack\n")
    return {"values": {}}


def check(executable, offline_at_start=False, driver_unavailable=False, partial_list=False):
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
            if driver_unavailable:
                actions = ("poll",) * 6
            elif offline_at_start:
                actions = ("poll", "retry", "poll", "retry", "poll")
            else:
                actions = ("poll", "poll", "poll", "retry")
            for number, action in enumerate(actions, 1):
                # Mix Unix and Windows lines in the same command stream.
                ending = "\r\n" if number % 2 == 0 else "\n"
                encoding = "utf-8-sig" if number == 1 else "utf-8"
                process.stdin.write((action + ending).encode(encoding))
                if driver_unavailable:
                    result = driver_sample(left, number)
                elif offline_at_start and number < 3:
                    result = {"error": "connect_failed"}
                elif number == 1:
                    result = reply(left, "OL", "95")
                    if not partial_list:
                        disconnect(left)
                elif number == 2:
                    if partial_list:
                        read_request(left)
                        left[0].sendall(b'BEGIN LIST VAR rack\nVAR rack battery.charge "63"\n')
                        disconnect(left)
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
    scenario = parser.add_mutually_exclusive_group()
    scenario.add_argument("--offline-at-start", action="store_true",
                          help="bring the first service online between rounds")
    scenario.add_argument("--pending-read", action="store_true",
                          help="hold A's first reply until B's sample reaches stdout")
    scenario.add_argument("--driver-unavailable", action="store_true",
                          help="keep both connections open while one driver's data is unavailable")
    scenario.add_argument("--partial-list", action="store_true",
                          help="disconnect the first service after one row of its second sample")
    parser.add_argument("sampler", type=Path, help="path to the sample_services executable")
    args = parser.parse_args()
    executable = args.sampler.resolve(strict=True)
    if args.pending_read:
        check_pending_read(executable)
        print("Passed 2 streaming rounds: B reported before A replied and before A timed out.")
    else:
        check(executable, args.offline_at_start, args.driver_unavailable, args.partial_list)
        if args.driver_unavailable:
            print("Passed 6 rounds: 3 device errors, recovery with an empty value, a complete empty list, 1 connection per service.")
        elif args.offline_at_start:
            print("Passed 5 rounds: 10 source-qualified records, 1 connection each to A and B.")
        else:
            print("Passed 4 rounds: 8 source-qualified records, 2 connections to A and 1 to B.")
