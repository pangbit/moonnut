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
        # The current values change between discovery and the individual reads.
        send('BEGIN LIST RW demo\nRW demo ups.mode "Normal"\n'
             'RW demo input.transfer.low "101"\nRW demo ups.empty ""\nEND LIST RW demo\n')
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


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--binary', required=True, type=Path)
    parser.add_argument('--reference', type=Path)
    parser.add_argument('--evidence', required=True, type=Path)
    args = parser.parse_args()
    results = {}
    if args.reference:
        version = subprocess.run([str(args.reference.resolve(strict=True)), '-V'],
                                 capture_output=True, text=True, check=True, timeout=5)
        assert 'upsrw 2.8.4' in version.stdout + version.stderr
        results['official'] = observe(args.reference)
    results['moonnut'] = observe(args.binary)
    args.evidence.write_text(json.dumps(results, indent=2) + '\n')
    for name, result in results.items():
        missing = [row['line'] for row in result['checkpoints'] if not row['visible_before_next_reply']]
        assert not missing, (name, missing)
    print('Verified incremental ENUM/RANGE display and complete output for ' + ', '.join(results))
