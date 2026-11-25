#!/usr/bin/env python3
"""Scripted loopback replies, compared with pinned official upsc or upsrw.

No upsd, device, credentials, LOGIN or control request is used. The fixture only
accepts STARTTLS, the scripted reads and optional LOGOUT. Raw wire requests and
both CLI outputs are retained; NSS diagnostic differences remain explicit.
"""
import argparse
import json
import os
from pathlib import Path
import shlex
import socket
import subprocess
import threading
import time

from cli_reference import semantic_stderr

ROOT = Path(__file__).resolve().parents[1]

# kind, complete reply bytes (possibly truncated), exit, stdout, semantic stderr
CASES = [
    ('ups-complete', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\nUPS b Beta\nEND LIST UPS\n', 0, 'a: Alpha\nb: Beta\n', ''),
    ('ups-empty', 'UPS', b'BEGIN LIST UPS\nEND LIST UPS\n', 0, '', ''),
    ('start-extra', 'UPS', b'BEGIN LIST UPS extra\nUPS a Alpha\nEND LIST UPS\n', 0, 'a: Alpha\n', ''),
    ('echo-case', 'UPS', b'begin list ups\nups a Alpha\nEND LIST UPS\n', 0, 'a: Alpha\n', ''),
    ('start-wrong-query', 'UPS', b'BEGIN LIST OTHER\n', 1, '', 'Error: Protocol error\n'),
    ('start-wrong-prefix', 'UPS', b'WRONG LIST UPS\n', 1, '', 'Error: Protocol error\n'),
    ('start-server-error', 'UPS', b'ERR ACCESS-DENIED\n', 1, '', 'Error: Access denied\n'),
    ('start-old-server', 'UPS', b'ERR UNKNOWN-COMMAND\n', 1, '', 'Error: upsd is too old to support this query\n'),
    ('start-eof', 'UPS', b'', 1, '', 'Error: Server disconnected\n'),
    ('row-extra', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha extra\nEND LIST UPS\n', 0, 'a: Alpha\n', ''),
    ('row-short', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\nUPS b\n', 1, 'a: Alpha\n', 'Error: insufficient data (got 2 args, need at least 3)\n'),
    ('row-wrong-prefix', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\nWRONG b Beta\n', 0, 'a: Alpha\n', ''),
    ('row-server-error', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\nERR DATA-STALE\n', 0, 'a: Alpha\n', ''),
    ('row-empty', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\n\n', 0, 'a: Alpha\n', ''),
    ('row-eof', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\n', 0, 'a: Alpha\n', ''),
    ('row-truncated', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\nUPS b Bet', 0, 'a: Alpha\n', ''),
    ('end-bare', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\nEND LIST\n', 0, 'a: Alpha\n', ''),
    ('end-wrong-query', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\nEND LIST VAR other extra\n', 0, 'a: Alpha\n', ''),
    ('end-lowercase', 'UPS', b'BEGIN LIST UPS\nUPS a Alpha\nend list ups\n', 0, 'a: Alpha\n', ''),
    ('empty-description', 'UPS', b'BEGIN LIST UPS\nUPS a ""\nEND LIST UPS\n', 0, 'a: \n', ''),
    ('unicode-description', 'UPS', 'BEGIN LIST UPS\nUPS a "测试 UPS"\nEND LIST UPS\n'.encode(), 0, 'a:  UPS\n',
     ''.join(f'addchar: discarding invalid character (0x{byte | 0xffffff00:02x})!\n'
             for byte in '测试'.encode('utf-8'))),
    ('invalid-byte', 'UPS', b'BEGIN LIST UPS\nUPS a "a\xffb"\nEND LIST UPS\n', 0, 'a: ab\n', 'addchar: discarding invalid character (0xffffffff)!\n'),
    ('quoted-comment', 'UPS', b'BEGIN LIST UPS\nUPS a "text#ignored"\nEND LIST UPS\n', 0, 'a: text\n', ''),
    ('vars-extra', 'VAR', b'BEGIN LIST VAR demo\nVAR demo ups.status "OL CHRG" extra\nEND LIST VAR demo\n', 0, 'ups.status: OL CHRG\n', ''),
    ('vars-partial-error', 'VAR', b'BEGIN LIST VAR demo\nVAR demo ups.status OL\nERR DATA-STALE\n', 0, 'ups.status: OL\n', ''),
    ('vars-short', 'VAR', b'BEGIN LIST VAR demo\nVAR demo ups.status OL\nVAR demo ups.model\n', 1, 'ups.status: OL\n', 'Error: insufficient data (got 3 args, need at least 4)\n'),
    ('vars-wrong-device', 'VAR', b'BEGIN LIST VAR demo\nVAR demo ups.status OL\nVAR other ups.model X\n', 0, 'ups.status: OL\n', ''),
    ('clients-partial-eof', 'CLIENT', b'BEGIN LIST CLIENT demo\nCLIENT demo 127.0.0.1\nCLIENT demo 127.0.0.1\n', 0, '127.0.0.1\n127.0.0.1\n', ''),
    ('clients-short', 'CLIENT', b'BEGIN LIST CLIENT demo\nCLIENT demo\n', 1, '', 'Error: insufficient data (got 2 args, need at least 3)\n'),
    ('fragmented-crlf', 'UPS', b'BEGIN LIST UPS\r\nUPS a Alpha\r\nEND LIST UPS\r\n', 0, 'a: Alpha\n', ''),
]

# The fixed clients/upsclient.c upsd_errlist recognizes these 25 canonical codes.
# These synthetic replies test client classification, not GET reachability of
# each error in a real upsd dispatcher.
SCALAR_ERRORS = [
    ('VAR-NOT-SUPPORTED', 'Variable not supported by UPS'),
    ('UNKNOWN-UPS', 'Unknown UPS'),
    ('ACCESS-DENIED', 'Access denied'),
    ('PASSWORD-REQUIRED', 'Password required'),
    ('PASSWORD-INCORRECT', 'Password incorrect'),
    ('MISSING-ARGUMENT', 'Missing argument'),
    ('DATA-STALE', 'Data stale'),
    ('VAR-UNKNOWN', 'Variable unknown'),
    ('ALREADY-LOGGED-IN', 'Already logged in'),
    ('ALREADY-SET-PASSWORD', 'Already set password'),
    ('UNKNOWN-TYPE', 'Unknown variable type'),
    ('UNKNOWN-VAR', 'Unknown variable'),
    ('READONLY', 'Read-only variable'),
    ('TOO-LONG', 'New value is too long'),
    ('INVALID-VALUE', 'Invalid value for variable'),
    ('SET-FAILED', 'Set command failed'),
    ('UNKNOWN-INSTCMD', 'Unknown instant command'),
    ('INSTCMD-FAILED', 'Instant command failed'),
    ('CMD-NOT-SUPPORTED', 'Instant command not supported'),
    ('INVALID-USERNAME', 'Invalid username'),
    ('ALREADY-SET-USERNAME', 'Already set username'),
    ('UNKNOWN-COMMAND', 'variable unknown (old upsd detected)'),
    ('INVALID-PASSWORD', 'Invalid password'),
    ('USERNAME-REQUIRED', 'Username required'),
    ('DRIVER-NOT-CONNECTED', 'Driver not connected'),
]
SCALAR_CASES = [
    ('scalar-empty', 'GET', b'\n', 1, '', 'Error: Protocol error\n'),
    ('scalar-value', 'GET', b'VAR demo ups.status "OL CHRG"\n', 0, 'OL CHRG\n', ''),
    ('scalar-short', 'GET', b'VAR demo\n', 1, '', 'Error: Protocol error\n'),
    ('scalar-wrong-prefix', 'GET', b'DESC demo ups.status OL\n', 1, '', 'Error: Protocol error\n'),
    ('scalar-wrong-device', 'GET', b'VAR other ups.status OL\n', 1, '', 'Error: Protocol error\n'),
    ('scalar-wrong-variable', 'GET', b'VAR demo ups.model OL\n', 1, '', 'Error: Protocol error\n'),
    ('scalar-discarded-only', 'GET', b'\xff\n', 1, '', 'addchar: discarding invalid character (0xffffffff)!\nError: Protocol error\n'),
    ('scalar-eof', 'GET', b'', 1, '', 'Error: Server disconnected\n'),
    ('scalar-truncated', 'GET', b'VAR demo ups.status "OL', 1, '', 'Error: Server disconnected\n'),
    ('scalar-unknown-error', 'GET', b'ERR FEATURE-NOT-SUPPORTED\n', 1, '', 'Error: Unknown error\n'),
] + [('scalar-' + code.lower(), 'GET', ('ERR ' + code + '\n').encode(),
      1, '', 'Error: ' + message + '\n') for code, message in SCALAR_ERRORS]

# Explicit requests follow libupsclient build_cmd/pconf_encode, not shlex's
# quoting convention. These are normal GET VAR reads, not malformed ERR probes.
# The optional final tuple is (UPS name, variable, exact encoded GET request).
GET_CASES = [
    ('get-extra-values', 'GET', b'VAR demo ups.status "OL CHRG" ignored "also ignored"\n', 0, 'OL CHRG\n', ''),
    ('get-plain', 'GET', b'VAR demo ups.status OL\n', 0, 'OL\n', ''),
    ('get-empty-value', 'GET', b'VAR demo ups.status ""\n', 0, '\n', ''),
    ('get-value-spaces', 'GET', b'VAR demo ups.status "  OL CHRG  "\n', 0, '  OL CHRG  \n', ''),
    ('get-value-escapes', 'GET', b'VAR demo ups.status "Desk \\"A\\" \\\\ \\#1"\n', 0, 'Desk "A" \\ #1\n', ''),
    ('get-value-number', 'GET', b'VAR demo ups.status "001.50"\n', 0, '001.50\n', ''),
    ('get-echo-case', 'GET', b'var DEMO UPS.STATUS OL\n', 0, 'OL\n', ''),
    ('get-ups-space', 'GET', b'VAR "lab UPS" ups.status OL\n', 0, 'OL\n', '',
     ('lab UPS', 'ups.status', 'GET VAR "lab UPS" ups.status\n')),
    ('get-variable-space', 'GET', b'VAR demo "ups.custom label" "with space"\n', 0, 'with space\n', '',
     ('demo', 'ups.custom label', 'GET VAR demo "ups.custom label"\n')),
    ('get-hash', 'GET', b'VAR lab\\#1 ups.custom\\#1 "hash \\#1"\n', 0, 'hash #1\n', '',
     ('lab#1', 'ups.custom#1', 'GET VAR lab\\#1 ups.custom\\#1\n')),
    ('get-double-quote', 'GET', b'VAR lab\\"1 ups.custom\\"1 "quote \\"1"\n', 0, 'quote "1\n', '',
     ('lab"1', 'ups.custom"1', 'GET VAR lab\\"1 ups.custom\\"1\n')),
    ('get-backslash', 'GET', b'VAR lab\\\\1 ups.custom\\\\1 "path C:\\\\UPS"\n', 0, 'path C:\\UPS\n', '',
     ('lab\\1', 'ups.custom\\1', 'GET VAR lab\\\\1 ups.custom\\\\1\n')),
    ('get-combined', 'GET', b'VAR "lab \\#\\"\\\\1" "ups.custom \\#\\"\\\\1" "combined"\n', 0, 'combined\n', '',
     ('lab #"\\1', 'ups.custom #"\\1', 'GET VAR "lab \\#\\"\\\\1" "ups.custom \\#\\"\\\\1"\n')),
]


GET_BOUNDARY_CASES = [
    ('scalar-fragmented-crlf', 'GET', b'VAR demo ups.status "OL CHRG"\r\n',
     0, 'OL CHRG\n', ''),
    ('get-connection-refused', 'REFUSED', b'', 1, '',
     'Error: Connection failure: Connection refused\n'),
]


def rw_case(label, name, description, flags, listed_value, current_reply, expected, *, options_reply=None):
    reply = f'BEGIN LIST RW demo\nRW demo {name} "{listed_value}"\nEND LIST RW demo\n'.encode()
    reads = (
        (f'GET DESC demo {name}\n', f'DESC demo {name} "{description}"\n'.encode()),
        (f'GET TYPE demo {name}\n', f'TYPE demo {name} RW {flags}\n'.encode()),
        (f'GET VAR demo {name}\n', current_reply),
    )
    if options_reply is not None:
        kind = flags.split()[0]
        reads += ((f'LIST {kind} demo {name}\n', options_reply),)
    code, details, stderr = expected
    return label, 'RW', reply, code, f'[{name}]\n{description}\n{details}', stderr, reads


# GET VAR can report stale data or reach EOF before returning the current value.
RW_LIST_CASES = [
    rw_case('rw-string', 'ups.id', 'Unit identifier', 'STRING:16', 'Test unit',
            b'VAR demo ups.id "Test unit"\n',
            (0, 'Type: STRING\nMaximum length: 16\nValue: Test unit\n\n', '')),
] + [
    rw_case(f'rw-{failure}-{kind}', name, description, flags, value, reply,
            (1, '', f"do_{kind}: can't get current value of {name}\n"))
    for kind, name, description, flags, value in (
        ('string', 'ups.id', 'Unit identifier', 'STRING:16', 'Test unit'),
        ('number', 'battery.charge.low', 'Low battery charge', 'NUMBER', '20'),
        ('enum', 'ups.beeper.status', 'Beeper status', 'ENUM STRING:16', 'enabled'),
        ('range', 'input.transfer.low', 'Low transfer voltage', 'RANGE NUMBER', '95'),
    )
    for failure, reply in [('stale', b'ERR DATA-STALE\n'), ('current-value-eof', b'')]
]

# The variable or the connection can disappear after GET TYPE and GET VAR.
for name, flags, value in (
    ('ups.mode', 'ENUM STRING:16', 'Eco mode'),
    ('input.transfer.low', 'RANGE NUMBER', '100'),
):
    for label, reply, message in (
        ('withdrawn', b'ERR VAR-NOT-SUPPORTED\n', 'Variable not supported by UPS'),
        ('before-begin-eof', b'', 'Server disconnected'),
    ):
        RW_LIST_CASES.append(rw_case(
            f'rw-{name}-{label}', name, 'Fixture variable', flags, value,
            f'VAR demo {name} "{value}"\n'.encode(),
            (1, '', f'Error: {message}\n'), options_reply=reply,
        ))


GROUPS = {
    'list': (CASES, 'list-stream.json'),
    'scalar': (SCALAR_CASES, 'scalar-cli.json'),
    'get': (GET_CASES, 'get-values.json'),
    'get-boundaries': (GET_BOUNDARY_CASES, 'get-boundaries.json'),
    'rw-list': (RW_LIST_CASES, 'rw-list.json'),
}


def observe(program, case):
    label, kind, reply, *_ = case
    ups, variable = case[6][:2] if kind == 'GET' and len(case) > 6 else ('demo', 'ups.status')
    listener = socket.socket()
    listener.bind(('127.0.0.1', 0))
    port = listener.getsockname()[1]
    requests, errors = [], []
    endpoint = f'127.0.0.1:{port}'
    args = ([ups + '@' + endpoint, variable] if kind in ('GET', 'REFUSED') else
            ['-L', endpoint] if kind == 'UPS' else
            ['-c', 'demo@' + endpoint] if kind == 'CLIENT' else ['demo@' + endpoint])
    env = {k: v for k, v in os.environ.items() if not k.startswith(('NUT_', 'MOONNUT_'))}

    def invoke():
        result = subprocess.run([str(program), *args], env=env, capture_output=True, timeout=10)
        return {'exit': result.returncode, 'stdout': result.stdout.decode('utf-8'),
                'stderr': result.stderr.decode('utf-8'), 'requests': requests}

    if kind == 'REFUSED':
        # Keep the port reserved without listening so no other listener can take it.
        with listener:
            return invoke()

    listener.listen(1)
    listener.settimeout(8)

    def serve():
        try:
            with listener:
                conn, _ = listener.accept()
                with conn, conn.makefile('rwb', buffering=0) as stream:
                    conn.settimeout(6)
                    line = stream.readline()
                    requests.append(line.decode())
                    assert line == b'STARTTLS\n', requests
                    stream.write(b'ERR FEATURE-NOT-SUPPORTED\n')
                    line = stream.readline()
                    requests.append(line.decode())
                    if kind == 'GET':
                        # Exact GET bytes are checked with the resulting output
                        # below. Keep old-binary failures observable as well.
                        assert line.startswith(b'GET VAR '), requests
                    else:
                        expected = ['LIST', kind] + ([] if kind == 'UPS' else ['demo'])
                        assert shlex.split(line.decode()) == expected, requests
                    if label.endswith('fragmented-crlf'):
                        conn.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                        for byte in reply:
                            stream.write(bytes([byte]))
                            time.sleep(0.002)
                    else:
                        stream.write(reply)
                    if kind == 'RW':
                        for request, response in case[6]:
                            line = stream.readline()
                            requests.append(line.decode())
                            assert line == request.encode(), requests
                            if response:
                                stream.write(response)
                            else:
                                conn.shutdown(socket.SHUT_WR)
                    # Other cases keep the socket open without replying to LOGOUT.
                    # This detects clients that incorrectly wait for Goodbye.
                    if label in ('start-eof', 'row-eof', 'row-truncated', 'clients-partial-eof', 'scalar-eof', 'scalar-truncated'):
                        conn.shutdown(socket.SHUT_WR)
                    while True:
                        line = stream.readline()
                        if not line:
                            break
                        requests.append(line.decode())
                        assert line == b'LOGOUT\n', requests
        except (ConnectionResetError, BrokenPipeError):
            pass  # Client may close immediately on a protocol error.
        except Exception as error:
            errors.append(repr(error))

    thread = threading.Thread(target=serve, daemon=True)
    thread.start()
    try:
        result = invoke()
    finally:
        thread.join(8)
        listener.close()
    assert not thread.is_alive() and not errors, (label, errors)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reference', type=Path, help='pinned official CLI executable')
    parser.add_argument('--binary', type=Path, help='candidate CLI executable')
    parser.add_argument('--group', choices=GROUPS, default='list')
    parser.add_argument('--evidence-dir', type=Path)
    args = parser.parse_args()
    cli = 'upsrw' if args.group == 'rw-list' else 'upsc'
    binary = args.binary or ROOT / f'_build/native/debug/build/cmd/{cli}/{cli}.exe'
    assert binary.is_file(), 'run moon build --target native'
    if args.reference:
        version = subprocess.run([str(args.reference), '-V'], capture_output=True, text=True, check=True)
        assert '2.8.4' in version.stdout + version.stderr
    cases, filename = GROUPS[args.group]
    evidence = {'reference': f'NUT 2.8.4 {cli} / libupsclient', 'group': args.group,
                'binary': str(binary), 'cases': [], 'known_differences': [],
                'known_request_differences': []}
    try:
        for case in cases:
            label, kind, reply, code, stdout, stderr = case[:6]
            row = {'case': label, 'query': kind, 'reply_hex': reply.hex(),
                   'expected': {'exit': code, 'stdout': stdout, 'stderr': stderr}}
            if kind == 'RW':
                row['followups'] = [{'request': request, 'reply': response.decode()}
                                    for request, response in case[6]]
            evidence['cases'].append(row)
            programs = [('moonnut', binary)]
            if args.reference:
                programs.insert(0, ('official', args.reference))
            for name, program in programs:
                actual = row[name] = observe(program, case)
                comparable = {key: actual[key] for key in ('exit', 'stdout', 'stderr')}
                comparable['stderr'] = semantic_stderr(comparable['stderr'])
                assert comparable == row['expected'], row
                if kind == 'GET':
                    # parseconf escapes # inside quotes; POSIX shlex does not.
                    request = case[6][2] if len(case) > 6 else 'GET VAR demo ups.status\n'
                    assert actual['requests'] == ['STARTTLS\n', request, 'LOGOUT\n'], row
                if kind == 'RW':
                    requests = actual['requests']
                    # Both spellings are valid; keep the full wire traces.
                    assert requests[1:2] in (['LIST RW demo\n'], ['LIST RW "demo"\n']), row
                    assert requests[:1] + requests[2:] == [
                        'STARTTLS\n',
                        *(request for request, _ in case[6]), 'LOGOUT\n',
                    ], row
        if args.reference:
            for row in evidence['cases']:
                if row['official']['requests'] != row['moonnut']['requests']:
                    assert row['query'] == 'RW', row
                    evidence['known_request_differences'].append(row['case'])
                if row['query'] == 'REFUSED':
                    assert not row['moonnut']['requests'], row
                else:
                    assert row['moonnut']['requests'].count('LOGOUT\n') == 1, row
            print(f"PASS: {len(cases)} {args.group} {cli} cases match official stdout, semantic stderr and exit status")
            if evidence['known_request_differences']:
                print('Known request difference: LIST RW name quoting retained in raw traces')
        else:
            print(f"PASS: {len(cases)} local {args.group} expectations; official comparison NOT RUN")
    finally:
        if args.evidence_dir:
            args.evidence_dir.mkdir(parents=True, exist_ok=True)
            (args.evidence_dir / filename).write_text(json.dumps(evidence, indent=2) + '\n')


if __name__ == '__main__':
    main()
