#!/usr/bin/env python3
"""Compare foreground sampling and log rotation on a directly spawned Linux child."""

import argparse
from collections import Counter
from contextlib import ExitStack
import json
import os
from pathlib import Path
import signal
import socketserver
import subprocess
import tempfile
import threading
import time


INTERVAL = 3
ROUNDS = 5


def file_records(pid, number):
    return f"{pid}|alpha.{number}\n{pid}|beta.{number}\n"


def sample_and_rotate(child, binary, logfile, stdout, stderr):
    pid = child.pid
    fd = os.pidfd_open(pid)

    def signal_child(sig):
        # Let the foreground child finish the current round and enter its wait.
        time.sleep(0.12)
        if child.poll() is not None or not os.path.samefile(f"/proc/{pid}/exe", binary):
            raise RuntimeError(f"foreground child identity changed before {sig.name}")
        signal.pidfd_send_signal(fd, sig)

    def wait_round(number, path, expected, timeout):
        deadline = time.monotonic() + timeout
        console = f"{pid}|console.{number}\n"
        while not (path.exists() and path.read_text() == expected and console in stdout.read_text()):
            if child.poll() is not None or time.monotonic() >= deadline:
                raise AssertionError(
                    f"round {number} incomplete, exit={child.poll()}, stderr={stderr.read_text()}"
                )
            time.sleep(0.02)
        return time.monotonic()

    archive = logfile.with_suffix(".1")
    second_archive = logfile.with_suffix(".2")
    first = file_records(pid, 1)
    second = file_records(pid, 2)
    third = file_records(pid, 3)
    marker = "existing replacement\n"
    try:
        started = wait_round(1, logfile, first, 6)
        logfile.rename(archive)
        signal_child(signal.SIGUSR1)
        immediate = wait_round(2, archive, first + second, INTERVAL - 1)
        assert immediate - started < INTERVAL - 1 and not logfile.exists()

        signal_child(signal.SIGHUP)
        wait_round(3, logfile, third, INTERVAL - 1)
        logfile.rename(second_archive)
        logfile.write_text(marker)
        signal_child(signal.SIGHUP)
        fourth = marker + file_records(pid, 4)
        rotated = wait_round(4, logfile, fourth, INTERVAL - 1)

        # Each early wake advances the scheduled poll time in the reference.
        resumed = wait_round(5, logfile, fourth + file_records(pid, 5), 4 * INTERVAL + 3)
        assert 4 * INTERVAL - 1.5 <= resumed - started <= 4 * INTERVAL + 3
        assert child.wait(timeout=4) == 0
        assert archive.read_text() == first + second and second_archive.read_text() == third
        return {
            "archives": [archive.read_text(), second_archive.read_text()],
            "current": logfile.read_text(),
            "first_to_immediate_seconds": round(immediate - started, 3),
            "last_signal_round_to_scheduled_seconds": round(resumed - rotated, 3),
        }
    finally:
        os.close(fd)


def observe(binary, official):
    binary = binary.resolve(strict=True)
    names = ("alpha", "beta", "console")
    reads = Counter()
    errors = []

    class Peer(socketserver.StreamRequestHandler):
        def handle(self):
            self.request.settimeout(20)
            for line in self.rfile:
                request = line.decode("ascii").rstrip("\n")
                if request == "STARTTLS":
                    reply = "ERR FEATURE-NOT-SUPPORTED"
                elif request == "LOGOUT":
                    return
                else:
                    tokens = request.split()
                    if not (len(tokens) == 4 and tokens[:2] == ["GET", "VAR"]
                            and tokens[2] in names and tokens[3] == "ups.status"):
                        errors.append(request)
                        return
                    name = tokens[2]
                    reads[name] += 1
                    reply = f"VAR {name} ups.status {name}.{reads[name]}"
                self.wfile.write((reply + "\n").encode("ascii"))

    with tempfile.TemporaryDirectory(prefix="moonnut-rotate-") as tmp, ExitStack() as stack:
        server = stack.enter_context(socketserver.ThreadingTCPServer(("127.0.0.1", 0), Peer))
        root = Path(tmp)
        logfile, stdout, stderr = (root / name for name in ("samples.log", "stdout", "stderr"))
        port = server.server_address[1]
        args = [str(binary), "-F", "-i", str(INTERVAL), "-d", str(ROUNDS), "-W", "1", "-f", "%PID%|%VAR ups.status%"]
        if official:
            args += ["-p", str(root / "child.pid")]
        for name in names:
            args += ["-m", f"{name}@127.0.0.1:{port}," + ("-" if name == "console" else str(logfile))]
        service = threading.Thread(target=server.serve_forever)
        service.start()
        try:
            with stdout.open("wb") as out, stderr.open("wb") as err:
                child = subprocess.Popen(
                    args, cwd=root, stdin=subprocess.DEVNULL, stdout=out, stderr=err,
                    env={"PATH": "/usr/bin:/bin", "LC_ALL": "C", "NUT_DEBUG_SYSLOG": "stderr"},
                )
            try:
                sampling = sample_and_rotate(child, binary, logfile, stdout, stderr)
            finally:
                # The foreground child has a finite round count even on assertion failure.
                child.wait(timeout=ROUNDS * INTERVAL + 6)
        finally:
            server.shutdown()
            service.join()
        startup = "".join(f"logging status of {name}@127.0.0.1:{port} to " +
                          ("stdout" if name == "console" else str(logfile)) + f" ({INTERVAL}s intervals)\n" for name in names)
        console = "".join(f"{child.pid}|console.{number}\n" for number in range(1, ROUNDS + 1))
        banner = "Network UPS Tools upslog 2.8.4 release\n" if official else ""
        assert stdout.read_text() == banner + startup + console
        assert reads == {name: ROUNDS for name in names} and not errors
        return {
            "child_pid": child.pid, "reads": dict(reads), **sampling,
            "stdout_records": console, "exit": child.returncode,
        }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", required=True, type=Path)
    parser.add_argument("--reference", type=Path)
    parser.add_argument("--evidence", required=True, type=Path)
    args = parser.parse_args()
    results = {}
    if args.reference:
        results["official"] = observe(args.reference, True)
    results["moonnut"] = observe(args.binary, False)
    args.evidence.write_text(json.dumps(results, indent=2) + "\n")
    print("Verified immediate sampling, two rotations and scheduled sampling for " + ", ".join(results))
