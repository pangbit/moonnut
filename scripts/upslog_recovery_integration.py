#!/usr/bin/env python3
"""Compare bounded foreground upslog polling across an isolated target outage."""

import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import select
import socket
import subprocess
import tempfile
import threading


BANNER = 'Network UPS Tools upslog 2.8.4 release\n'
CHILD_ENV = {'PATH': '/usr/bin:/bin', 'LC_ALL': 'C', 'NUT_DEBUG_SYSLOG': 'stderr'}
WARNING_PREFIX = 'Warning: initial connect failed'
REFUSAL_WARNING = WARNING_PREFIX + ': Connection failure: Connection refused'
RECORDS = 'alpha\tNA\nbeta\tOL\nalpha\tOL\nbeta\tOB\nalpha\tOL CHRG\nbeta\tOB DISCHRG\n'
EXPECTED_READS = [
    'beta STARTTLS', 'beta GET VAR beta ups.status', 'alpha STARTTLS',
    'alpha GET VAR alpha ups.status', 'beta GET VAR beta ups.status',
    'alpha GET VAR alpha ups.status', 'beta GET VAR beta ups.status',
]
LABEL_HINT = 'NOTE: Consider adding %UPSHOST% to the log formatting string, e.g. pass -N on CLI'


def read_request(stream, name, expected, requests):
    line = stream.readline().decode('ascii').rstrip('\n')
    requests.append(f'{name} {line}')
    assert line == expected, requests


def accept_peer(stack, listener, name, requests):
    tcp, _ = listener.accept()
    stack.enter_context(tcp)
    tcp.settimeout(5)
    stream = stack.enter_context(tcp.makefile('rwb', buffering=0))
    read_request(stream, name, 'STARTTLS', requests)
    stream.write(b'ERR FEATURE-NOT-SUPPORTED\n')
    return tcp, stream


def observe(binary, official):
    requests, logout_batches, eof, errors = [], [], [], []
    with tempfile.TemporaryDirectory(prefix='moonnut-upslog-') as directory, ExitStack() as stack:
        listeners = {name: stack.enter_context(socket.socket()) for name in ('alpha', 'beta')}
        for listener in listeners.values():
            listener.bind(('127.0.0.1', 0))
            listener.settimeout(5)
        targets = {name: f'{name}@127.0.0.1:{listener.getsockname()[1]}'
                   for name, listener in listeners.items()}
        listeners['beta'].listen(1)
        # Alpha's port stays reserved without listening until beta's first read.
        args = ['-F', '-m', targets['alpha'] + ',-', '-m', targets['beta'] + ',-',
                '-i', '1', '-d', '3', '-W', '1', '-N', '-f', '%VAR ups.status%']
        if official:
            args = ['-p', str(Path(directory) / 'official.pid')] + args

        def serve():
            try:
                with ExitStack() as sockets:
                    connections = {}
                    streams = {}

                    def read(name, expected):
                        read_request(streams[name], name, expected, requests)

                    def accept(name):
                        connections[name], streams[name] = accept_peer(sockets, listeners[name], name, requests)

                    def value(name, status):
                        read(name, f'GET VAR {name} ups.status')
                        streams[name].write(f'VAR {name} ups.status "{status}"\n'.encode())

                    accept('beta')
                    read('beta', 'GET VAR beta ups.status')
                    listeners['alpha'].listen(1)
                    streams['beta'].write(b'VAR beta ups.status OL\n')
                    accept('alpha')
                    value('alpha', 'OL')
                    value('beta', 'OB')
                    value('alpha', 'OL CHRG')
                    value('beta', 'OB DISCHRG')
                    pending = {tcp: name for name, tcp in connections.items()}
                    # A readiness batch can contain both sockets without ordering them.
                    while pending:
                        ready, _, _ = select.select(list(pending), [], [], 5)
                        assert ready, pending
                        names = [pending.pop(tcp) for tcp in ready]
                        logout_batches.append(names)
                        for name in names:
                            read(name, 'LOGOUT')
                    for name, stream in streams.items():
                        assert stream.read(1) == b'', requests
                        eof.append(name)
            except Exception as error:
                errors.append(repr(error))

        thread = threading.Thread(target=serve, daemon=True)
        thread.start()
        try:
            result = subprocess.run(
                [str(binary.resolve(strict=True)), *args], cwd=directory,
                env=CHILD_ENV,
                stdin=subprocess.DEVNULL, capture_output=True, timeout=10,
            )
        finally:
            thread.join(6)
        assert not thread.is_alive(), requests

    stdout, stderr = result.stdout.decode(), result.stderr.decode()
    normalized = stdout.removeprefix(BANNER) if official else stdout
    startup = ''.join(f'logging status of {target} to stdout (1s intervals)\n'
                      for target in targets.values())
    records = normalized.removeprefix(startup)
    for name, target in targets.items():
        records = records.replace(target + '\t', name + '\t')
    warnings = [line for line in stderr.splitlines() if line.startswith(WARNING_PREFIX)]
    lifecycle = (result.returncode == 0 and not errors and normalized.startswith(startup)
                 and records == RECORDS and requests[:-2] == EXPECTED_READS
                 and sorted(requests[-2:]) == ['alpha LOGOUT', 'beta LOGOUT']
                 and sorted(eof) == ['alpha', 'beta'])
    return {
        'exit': result.returncode, 'stdout': stdout, 'stderr': stderr, 'warnings': warnings,
        'records': records, 'requests': requests, 'logout_ready_batches': logout_batches,
        'eof': eof, 'server_errors': errors,
        'lifecycle_matches': lifecycle, 'warning_matches': warnings == [REFUSAL_WARNING],
    }


def observe_shared(binary, official, shared_file):
    # Only alpha loses a connection. Both targets keep their configured position.
    rounds = [('OL', 'OB'), (None, 'OL CHRG'), ('OL CHRG', 'OL'), ('OL', 'OB DISCHRG')]
    if not shared_file:
        rounds = rounds[:1]  # Just check the identification hint for piped output.
    requests = []
    with tempfile.TemporaryDirectory(prefix='moonnut-upslog-') as tmp, ExitStack() as stack:
        path = Path(tmp) / 'shared.log'
        filename = str(path) if shared_file else '-'
        if shared_file:
            path.write_text('existing\n')
        targets, listeners = {}, {}
        args = [str(binary.resolve(strict=True)), '-F', '-i', '1', '-d', str(len(rounds)),
                '-W', '1', '-f', '%PID%|%VAR ups.status%']
        if official:
            args.extend(['-p', str(Path(tmp) / 'child.pid')])
        if shared_file:
            args.append('-N')
        for name in ('alpha', 'beta'):
            server = stack.enter_context(socket.socket())
            server.bind(('127.0.0.1', 0))
            server.listen(2)
            server.settimeout(5)
            listeners[name] = server
            targets[name] = f'{name}@127.0.0.1:{server.getsockname()[1]}'
            args.extend(['-m', targets[name] + ',' + filename])

        child = subprocess.Popen(args, cwd=tmp, env=CHILD_ENV, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        try:
            peers = {name: accept_peer(stack, listeners[name], name, requests) for name in targets}
            expected = []
            for statuses in rounds:
                for name, status in zip(targets, statuses):
                    if name not in peers:
                        peers[name] = accept_peer(stack, listeners[name], name, requests)
                    tcp, stream = peers[name]
                    ready, _, _ = select.select([sock for sock, _ in peers.values()], [], [], 5)
                    assert ready == [tcp], (name, requests)
                    read_request(stream, name, f'GET VAR {name} ups.status', requests)
                    if status is None:
                        stream.close()
                        tcp.close()
                        del peers[name]
                    else:
                        stream.write(f'VAR {name} ups.status "{status}"\n'.encode())
                    label = targets[name] + '\t' if shared_file else ''
                    expected.append(f'{label}{child.pid}|{status or "NA"}\n')
            for name, (_, stream) in peers.items():
                read_request(stream, name, 'LOGOUT', requests)
                assert stream.read(1) == b'', requests
            stdout, stderr = child.communicate(timeout=5)
            assert child.returncode == 0
            assert not select.select(list(listeners.values()), [], [], 0)[0]
        finally:
            if child.poll() is None:
                child.kill()
            child.wait(timeout=5)

        startup = ''.join(f'logging status of {target} to {path if shared_file else "stdout"} (1s intervals)\n'
                          for target in targets.values())
        expected_stdout = (BANNER if official else '') + startup
        if shared_file:
            records = path.read_text()
            assert records == 'existing\n' + ''.join(expected) and stdout == expected_stdout
        else:
            records = stdout.removeprefix(expected_stdout)
            assert stdout == expected_stdout + ''.join(expected)
        notes = [line for line in stderr.splitlines() if line.startswith('NOTE:')]
        return dict(pid=child.pid, exit=child.returncode, records=records, requests=requests,
                    notes=notes, stdout=stdout, stderr=stderr,
                    hint_matches=notes == ([] if shared_file else [LABEL_HINT]))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', type=Path, required=True)
    parser.add_argument('--reference', type=Path)
    parser.add_argument('--evidence', type=Path, required=True)
    parser.add_argument('--scenario', choices=('startup', 'shared-file', 'shared-stdout'), default='startup')
    args = parser.parse_args()
    programs = [('moonnut', args.binary)]
    if args.reference:
        version = subprocess.run([str(args.reference.resolve(strict=True)), '-V'],
                                 env=CHILD_ENV, capture_output=True, text=True,
                                 timeout=5, check=True)
        assert 'upslog 2.8.4' in version.stdout + version.stderr
        programs.insert(0, ('official', args.reference))
    if args.scenario != 'startup':
        observations = {name: observe_shared(binary, name == 'official', args.scenario == 'shared-file')
                        for name, binary in programs}
        args.evidence.write_text(json.dumps(observations, indent=2) + '\n')
        for name, row in observations.items():
            print(f'{name}: records and requests matched, hint={row["hint_matches"]}')
        return 0 if all(row['hint_matches'] for row in observations.values()) else 1
    observations = {name: observe(binary, name == 'official') for name, binary in programs}
    args.evidence.write_text(json.dumps(observations, indent=2) + '\n')
    for name, result in observations.items():
        print(f'{name}: lifecycle={result["lifecycle_matches"]}, warning={result["warning_matches"]}')
        if not result['lifecycle_matches']:
            print(result['records'], result['requests'], result['server_errors'])
        print(result['warnings'], result['logout_ready_batches'])
    return 0 if all(row['lifecycle_matches'] and row['warning_matches']
                    for row in observations.values()) else 1


if __name__ == '__main__':
    raise SystemExit(main())
