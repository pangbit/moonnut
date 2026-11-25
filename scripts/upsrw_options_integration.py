#!/usr/bin/env python3
"""Check the terminal output of read-only upsrw -l while option lists arrive."""

import argparse
from contextlib import ExitStack
import json
import os
from pathlib import Path
import select
import shlex
import socket
import subprocess
import tempfile
import time


# name, GET TYPE, current value, list rows and their expected terminal lines
CASES = [
    ('ups.mode', 'ENUM STRING:16', 'Eco mode', [
        ('"Eco mode"', 'Option: "Eco mode" SELECTED'),
        ('"Normal"', 'Option: "Normal"'),
    ]),
    ('input.transfer.low', 'RANGE NUMBER', '100', [
        ('90 100', 'Option: "90-100" SELECTED'),
        ('102 105', 'Option: "102-105"'),
    ]),
    ('ups.empty', 'ENUM', '', []),
]


# Discovery values differ from the later GET VAR readings.
LISTED = {'ups.mode': 'Normal', 'input.transfer.low': '101', 'ups.empty': ''}


def listed_reply(cases):
    rows = ''.join(f'RW demo {name} "{LISTED[name]}"\n' for name, *_ in cases)
    return 'BEGIN LIST RW demo\n' + rows + 'END LIST RW demo\n'


def observe(binary):
    with ExitStack() as stack:
        listener = stack.enter_context(socket.socket())
        listener.bind(('127.0.0.1', 0))
        listener.listen(1)
        listener.settimeout(5)
        master, slave = os.openpty()
        stack.callback(os.close, master)
        stack.callback(os.close, slave)
        stderr = stack.enter_context(tempfile.TemporaryFile())
        child = stack.enter_context(subprocess.Popen(
            [str(binary.resolve(strict=True)), '-l', f'demo@127.0.0.1:{listener.getsockname()[1]}'],
            stdin=subprocess.DEVNULL, stdout=slave, stderr=stderr,
            env={'PATH': '/usr/bin:/bin', 'LC_ALL': 'C'},
        ))
        conn, _ = listener.accept()
        stack.enter_context(conn)
        conn.settimeout(5)
        wire = stack.enter_context(conn.makefile('rb'))
        trace, checkpoints = [], []
        output = bytearray()
        expected = ''

        def receive(command):
            line = wire.readline().decode('ascii').rstrip('\n')
            trace.append(line)
            assert shlex.split(line) == command.split(), (line, command)

        def send(text):
            conn.sendall(text.encode('ascii'))

        def terminal_contains(line):
            deadline = time.monotonic() + 1
            while line.encode() not in output:
                wait = max(0, deadline - time.monotonic())
                if not select.select([master], [], [], wait)[0]:
                    return False
                output.extend(os.read(master, 8192))
            return True

        receive('STARTTLS')
        send('ERR FEATURE-NOT-SUPPORTED\n')
        receive('LIST RW demo')
        send(listed_reply(CASES))
        for name, flags, current, rows in CASES:
            for op, value in [('DESC', '"Fixture variable"'), ('TYPE', 'RW ' + flags), ('VAR', f'"{current}"')]:
                receive(f'GET {op} demo {name}')
                send(f'{op} demo {name} {value}\n')
            kind = flags.split()[0]
            query = f'{kind} demo {name}'
            receive('LIST ' + query)
            send(f'BEGIN LIST {query}\n')
            heading = 'Type: ENUM STRING\nMaximum length: 16' if flags.startswith('ENUM STRING:') else 'Type: ' + flags
            expected += f'[{name}]\nFixture variable\n{heading}\n'
            for fields, label in rows:
                send(f'{query} {fields}\n')
                # Do not release the next row or END until the terminal is checked.
                visible = terminal_contains(label + '\r\n')
                checkpoints.append({'name': name, 'line': label, 'visible_before_next_reply': visible})
                expected += label + '\n'
            send(f'END LIST {query}\n')
            expected += '\n'
        receive('LOGOUT')
        assert child.wait(timeout=5) == 0
        while select.select([master], [], [], 0)[0]:
            output.extend(os.read(master, 8192))
        stdout = output.decode().replace('\r\n', '\n')
        assert stdout == expected, (stdout, expected)
        stderr.seek(0)
        return {'stdout': stdout, 'stderr': stderr.read().decode(), 'exit': child.returncode,
                'checkpoints': checkpoints, 'requests': trace}


def read_json_record(stream):
    deadline = time.monotonic() + 5
    data = bytearray()
    while not data.endswith(b'\n'):
        assert select.select([stream], [], [], max(0, deadline - time.monotonic()))[0], 'late record'
        chunk = os.read(stream.fileno(), 4096)
        assert chunk, 'incomplete record'
        data.extend(chunk)
    return json.loads(data)


def observe_query(binary, cases, *, stale=None):
    rows = []
    trace = []
    with ExitStack() as stack:
        listener = stack.enter_context(socket.socket())
        listener.bind(('127.0.0.1', 0))
        listener.listen(1)
        listener.settimeout(5)
        child = stack.enter_context(subprocess.Popen(
            [str(binary.resolve(strict=True)), '127.0.0.1', str(listener.getsockname()[1]),
             '--plaintext', '--rw-options-jsonl', 'demo'],
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            env={'PATH': '/usr/bin:/bin', 'LC_ALL': 'C'}, bufsize=0,
        ))
        stack.callback(lambda: child.kill() if child.poll() is None else None)
        conn, _ = listener.accept()
        stack.enter_context(conn)
        conn.settimeout(5)
        wire = stack.enter_context(conn.makefile('rb'))

        def reply(command, value):
            line = wire.readline().decode().rstrip('\n')
            assert shlex.split(line) == command.split(), (line, command)
            trace.append(line)
            conn.sendall(value.encode())

        reply('LIST RW demo', listed_reply(cases))
        for name, flags, current, choices in cases:
            if name == stale:
                reply(f'GET TYPE demo {name}', 'ERR DATA-STALE\n')
                break
            reply(f'GET TYPE demo {name}', f'TYPE demo {name} RW {flags}\n')
            reply(f'GET VAR demo {name}', f'VAR demo {name} "{current}"\n')
            kind = flags.split()[0]
            query = f'{kind} demo {name}'
            body = ''.join(f'{query} {fields}\n' for fields, _ in choices)
            reply('LIST ' + query, f'BEGIN LIST {query}\n{body}END LIST {query}\n')
            # Demand a complete JSON record before replying to the next variable.
            record = read_json_record(child.stdout)
            fields = [shlex.split(raw) for raw, _ in choices]
            assert record == dict(ups='demo', name=name, value=current, types=['RW', *flags.split()],
                                  enum_values=[f[0] for f in fields] if kind == 'ENUM' else [],
                                  ranges=[dict(min=a, max=b) for a, b in fields] if kind == 'RANGE' else [])
            rows.append(record)
        assert wire.readline() == b''
        remaining, error = child.communicate(timeout=5)
        assert not remaining and child.returncode == (1 if stale else 0), (remaining, error)
        assert error == (b'Could not finish reading variable options.\n' if stale else b''), error
    return dict(records=rows, requests=trace, exit=child.returncode)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', required=True, type=Path)
    parser.add_argument('--reference', type=Path)
    parser.add_argument('--query', type=Path, help='also check the ordered JSON Lines query example')
    parser.add_argument('--evidence', required=True, type=Path)
    args = parser.parse_args()
    results = {}
    if args.reference:
        version = subprocess.run([str(args.reference.resolve(strict=True)), '-V'],
                                 capture_output=True, text=True, check=True, timeout=5)
        assert 'upsrw 2.8.4' in version.stdout + version.stderr
        results['official'] = observe(args.reference)
    results['moonnut'] = observe(args.binary)
    for name, result in results.items():
        missing = [row['line'] for row in result['checkpoints'] if not row['visible_before_next_reply']]
        assert not missing, (name, missing)
    print('Verified incremental ENUM/RANGE display and complete output for ' + ', '.join(results))
    if args.query:
        results['query'] = {
            'complete': observe_query(args.query, CASES),
            'empty': observe_query(args.query, []),
            'stale': observe_query(args.query, CASES, stale='input.transfer.low'),
        }
        print('Verified refreshed JSON Lines in discovery order, an empty list and a partial stream')
    args.evidence.write_text(json.dumps(results, indent=2) + '\n')
