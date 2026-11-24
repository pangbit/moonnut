#!/usr/bin/env python3
"""Check foreground log timestamps, reconnection and Ctrl-C on Linux loopback."""

import argparse
from calendar import timegm
from contextlib import ExitStack
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import tempfile
import time

from upslog_recovery_integration import BANNER, CHILD_ENV


def observe(binary, official):
    binary = binary.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix='moonnut-upslog-') as tmp, ExitStack() as stack:
        root = Path(tmp)
        listener = stack.enter_context(socket.socket())
        listener.bind(('127.0.0.1', 0))
        listener.listen(2)
        listener.settimeout(7)
        target = f'demo@127.0.0.1:{listener.getsockname()[1]}'
        logfile = root / 'records'
        logfile.write_text('previous sample\n')
        fmt = '%PID%|%ETIME%|%VAR ups.status%|%VAR battery.charge%|%ETIME%|%TIME @Y-@m-@dT@H:@M:@S%'
        args = [str(binary), '-F', '-s', target, '-l', str(logfile), '-i', '3', '-d', '0', '-f', fmt]
        if official:
            args.extend(['-p', str(root / 'logger.pid')])
        child = subprocess.Popen(args, cwd=root, env={**CHILD_ENV, 'TZ': 'UTC0'},
                                 stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, text=True)
        requests = []

        def accept(connection):
            tcp, _ = listener.accept()
            connection.enter_context(tcp)
            tcp.settimeout(7)
            stream = connection.enter_context(tcp.makefile('rwb', buffering=0))
            read(stream, 'STARTTLS')
            stream.write(b'ERR FEATURE-NOT-SUPPORTED\n')
            return stream

        def read(stream, expected):
            request = stream.readline().decode('ascii').rstrip('\n')
            requests.append(request)
            assert request == expected, requests

        def sample(stream, status, charge, delay=0):
            read(stream, 'GET VAR demo ups.status')
            stream.write(f'VAR demo ups.status "{status}"\n'.encode())
            read(stream, 'GET VAR demo battery.charge')
            if charge is not None:
                time.sleep(delay)
                released = int(time.time())
                stream.write(f'VAR demo battery.charge "{charge}"\n'.encode())
                return released

        try:
            pidfd = os.pidfd_open(child.pid)
            stack.callback(os.close, pidfd)
            with ExitStack() as first:
                stream = accept(first)
                sample(stream, 'OL', 100)
                sample(stream, 'OB', None)  # Close while one field is outstanding.
            stream = accept(stack)
            released = sample(stream, 'OL CHRG', 91, delay=1.25)
            # Wait for the recovered record to reach disk before interrupting the wait.
            deadline = time.monotonic() + 2
            while len(logfile.read_text().splitlines()) < 4:
                assert child.poll() is None and time.monotonic() < deadline
                time.sleep(0.02)
            time.sleep(0.1)
            assert child.poll() is None and os.path.samefile(f'/proc/{child.pid}/exe', binary)
            signal.pidfd_send_signal(pidfd, signal.SIGINT)
            sample(stream, 'OL', 94)
            read(stream, 'LOGOUT')
            assert stream.read(1) == b''
            stdout, stderr = child.communicate(timeout=4)
        finally:
            if child.poll() is None:
                child.kill()
            child.wait(timeout=4)

        records = logfile.read_text().splitlines()
        assert records[0] == 'previous sample' and child.returncode == 0
        rows = [line.split('|') for line in records[1:]]
        assert [row[2:4] for row in rows] == [['OL', '100'], ['OB', 'NA'], ['OL CHRG', '91'], ['OL', '94']]
        assert all(int(row[0]) == child.pid for row in rows)
        recovered = rows[2]
        formatted = timegm(time.strptime(recovered[5], '%Y-%m-%dT%H:%M:%S'))
        assert int(recovered[1]) < released <= int(recovered[4]) <= formatted, recovered
        assert stdout == (BANNER if official else '') + f'logging status of {target} to {logfile} (3s intervals)\n'
        return dict(child_pid=child.pid, records=records, recovered_reply_time=released,
                    requests=requests, exit=child.returncode, stdout=stdout, stderr=stderr)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', type=Path, required=True)
    parser.add_argument('--reference', type=Path)
    parser.add_argument('--evidence', type=Path, required=True)
    args = parser.parse_args()
    results = {}
    if args.reference:
        results['official'] = observe(args.reference, True)
    results['moonnut'] = observe(args.binary, False)
    args.evidence.write_text(json.dumps(results, indent=2) + '\n')
    print('Verified foreground recovery, timestamps and Ctrl-C for ' + ', '.join(results))
