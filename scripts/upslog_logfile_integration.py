#!/usr/bin/env python3
"""Check first use of a shared upslog file against two loopback UPS targets."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import socket
import subprocess
import tempfile

from upslog_recovery_integration import BANNER, CHILD_ENV, accept_peer, read_request


def observe(binary, official):
    with tempfile.TemporaryDirectory(prefix='moonnut-logfile-') as tmp, socket.socket() as server:
        root = Path(tmp)
        logfile = root / 'logs' / 'shared samples.log'
        server.bind(('127.0.0.1', 0))
        server.listen(2)
        server.settimeout(5)
        targets = {name: f'{name}@127.0.0.1:{server.getsockname()[1]}' for name in ('alpha', 'beta')}
        args = [str(binary.resolve(strict=True)), '-F', '-N', '-i', '1', '-d', '1', '-f', '%VAR ups.status%']
        if official:
            args.extend(['-p', str(root / 'child.pid')])
        for target in targets.values():
            args.extend(['-m', f'{target},{logfile}'])
        values = {'alpha': 'OL CHRG', 'beta': 'OB DISCHRG'}

        def attempt(reason=None):
            requests = []
            child = subprocess.Popen(args, cwd=root, env=CHILD_ENV, stdin=subprocess.DEVNULL,
                                     stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                with ExitStack() as stack:
                    _, first = accept_peer(stack, server, 'alpha', requests)
                    if reason is not None:
                        # The file open fails before the first sampling round.
                        remaining = first.read()
                        assert remaining in (b'', b'LOGOUT\n'), remaining
                        requests.extend(remaining.decode('ascii').splitlines())
                    else:
                        _, second = accept_peer(stack, server, 'beta', requests)
                        peers = {'alpha': first, 'beta': second}
                        for name, stream in peers.items():
                            read_request(stream, name, f'GET VAR {name} ups.status', requests)
                            stream.write(f'VAR {name} ups.status "{values[name]}"\n'.encode())
                        for name, stream in peers.items():
                            read_request(stream, name, 'LOGOUT', requests)
                            assert stream.read(1) == b''
                    stdout, stderr = child.communicate(timeout=5)
            finally:
                if child.poll() is None:
                    child.kill()
                child.wait(timeout=5)

            names = ('alpha',) if reason is not None else tuple(targets)
            startup = ''.join(f'logging status of {targets[name]} to {logfile} (1s intervals)\n' for name in names)
            assert stdout == (BANNER if official else '') + startup, stdout
            assert child.returncode == (1 if reason is not None else 0)
            if reason is not None:
                detail = reason if official else f'OSError("open: {reason}")'
                matched = stderr == f'could not open logfile {logfile}: {detail}\n'
            else:
                if not official:
                    assert stderr == ''
                assert 'could not open logfile' not in stderr
                matched = True
            return dict(exit=child.returncode, stdout=stdout, stderr=stderr, requests=requests, matched=matched)

        missing = attempt('No such file or directory')
        assert not logfile.parent.exists()
        logfile.parent.mkdir()
        repaired = attempt()
        records = logfile.read_text()
        assert records == ''.join(f'{target}\t{values[name]}\n' for name, target in targets.items())
        logfile.rename(root / 'saved.log')
        logfile.mkdir()
        directory = attempt('Is a directory')
        assert logfile.is_dir() and not list(logfile.iterdir())
        return dict(missing_parent=missing, repaired=repaired, records=records, directory=directory)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', required=True, type=Path)
    parser.add_argument('--reference', type=Path)
    parser.add_argument('--evidence', required=True, type=Path)
    args = parser.parse_args()
    results = {}
    if args.reference:
        results['official'] = observe(args.reference, True)
    results['moonnut'] = observe(args.binary, False)
    args.evidence.write_text(json.dumps(results, indent=2) + '\n')
    for name, row in results.items():
        print(f'{name}: missing parent={row["missing_parent"]["matched"]}, repaired exit={row["repaired"]["exit"]}, directory={row["directory"]["matched"]}')
    raise SystemExit(0 if all(row['missing_parent']['matched'] and row['directory']['matched']
                              for row in results.values()) else 1)
