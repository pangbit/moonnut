#!/usr/bin/env python3
"""Verify machine-readable CLI output against loopback-only synthetic replies."""
import argparse
import json
import os
from pathlib import Path
import socket
import subprocess
import threading

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "_build/native/debug/build/examples/query/query.exe"


def run_case(command, response, args, expected=None, *, success=True, followups=()):
    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    listener.settimeout(5)
    port = listener.getsockname()[1]
    errors = []

    def serve():
        try:
            with listener:
                conn, _ = listener.accept()
                with conn:
                    conn.settimeout(5)
                    with conn.makefile("rb") as wire:
                        for request, reply in ((command, response), *followups):
                            observed = wire.readline(1025)
                            assert observed == request, (observed, request)
                            conn.sendall(reply.encode("utf-8"))
        except Exception as error:
            errors.append(error)

    worker = threading.Thread(target=serve, daemon=True)
    worker.start()
    env = {k: v for k, v in os.environ.items() if not k.startswith("MOONNUT_")}
    result = subprocess.run([str(BINARY), "127.0.0.1", str(port), "--plaintext",
                             "--json", *args], capture_output=True, text=True, env=env, timeout=8)
    worker.join(6)
    assert not worker.is_alive() and not errors, repr(errors)
    assert (result.returncode == 0) == success, result.stdout + result.stderr
    if success:
        assert json.loads(result.stdout) == expected, repr(result.stdout)
    else:
        assert result.stdout == "", repr(result.stdout)
        assert result.stderr, "missing diagnostic"
    return result


def check_query_port():
    # An empty device selection exercises argument parsing without opening a connection.
    env = {k: v for k, v in os.environ.items() if not k.startswith("MOONNUT_")}
    for port in ("not-a-port", "0", "65536", "1", "65535"):
        result = subprocess.run([str(BINARY), "127.0.0.1", port, "--plaintext", "--device-snapshots"],
                                capture_output=True, text=True, timeout=5, env=env)
        if port in ("1", "65535"):
            assert (result.returncode, result.stdout, result.stderr) == (0, "[]\n", "")
        else:
            assert (result.returncode, result.stdout, result.stderr) == (
                1, "", "Port must be an integer from 1 to 65535.\n")


def check_scalar_errors():
    request = b"GET VAR demo ups.contact\n"
    for flag, code in [("--get", "DATA-STALE"), ("--get-utf8", "VAR-NOT-SUPPORTED"),
                       ("--get", "UNKNOWN-UPS"), ("--get-utf8", "DRIVER-NOT-CONNECTED")]:
        result = run_case(request, f"ERR {code}\n", [flag, "demo", "ups.contact"], success=False)
        assert result.returncode == 1 and result.stderr == f"Could not read variable ({code}).\n"
    fallback = run_case(request, "ERR FEATURE-NOT-SUPPORTED\n",
                        ["--get", "demo", "ups.contact"], success=False)
    assert fallback.stderr == "Query failed. Check TLS trust, access and server availability.\n"
    run_case(request, 'VAR demo ups.contact ""\n', ["--get-utf8", "demo", "ups.contact"],
             {"ups": "demo", "name": "ups.contact", "value": ""})


def check_rw_utf8():
    response = ('BEGIN LIST RW demo\nRW demo ups.id "机房 A"\n'
                'RW demo device.note ""\nEND LIST RW demo\n')
    run_case(b'LIST RW "demo"\n', response, ["--rw-utf8", "demo"],
             [{"name": "ups.id", "value": "机房 A"}, {"name": "device.note", "value": ""}])


def check_enum_utf8():
    choices = ["市电模式", "电池模式", "Éco mode", ""]
    reply = "BEGIN LIST ENUM demo ups.mode\n" + "".join(
        f'ENUM demo ups.mode "{choice}"\n' for choice in choices
    ) + "END LIST ENUM demo ups.mode\n"
    run_case(b'LIST ENUM "demo" "ups.mode"\n', reply, ["--enum-utf8", "demo", "ups.mode"],
             {"ups": "demo", "name": "ups.mode", "values": choices})


def check_device_snapshots():
    run_case(b'LIST VAR "rack"\n',
             'BEGIN LIST VAR rack\nVAR rack ups.status "OL CHRG"\n'
             'VAR rack ups.id "机房"\nEND LIST VAR rack\n',
             ["--device-snapshots", "rack", "absent", "stale", "idle", "rack"],
             [{"ups": "rack", "status": "ok", "variables": [
                 {"name": "ups.status", "value": "OL CHRG"}, {"name": "ups.id", "value": "机房"}]},
              {"ups": "absent", "status": "server_error", "code": "UNKNOWN-UPS"},
              {"ups": "stale", "status": "server_error", "code": "DATA-STALE"},
              {"ups": "idle", "status": "ok", "variables": []}],
             followups=[(b'LIST VAR "absent"\n', "ERR UNKNOWN-UPS\n"),
                        (b'LIST VAR "stale"\n', "ERR DATA-STALE\n"),
                        (b'LIST VAR "idle"\n', "BEGIN LIST VAR idle\nEND LIST VAR idle\n")])
    run_case(b'LIST VAR "first"\n', 'BEGIN LIST VAR first\nEND LIST VAR first\n',
             ["--device-snapshots", "first", "interrupted", "later"],
             [{"ups": "first", "status": "ok", "variables": []},
              {"ups": "interrupted", "status": "incomplete"},
              {"ups": "later", "status": "not_attempted"}],
             followups=[(b'LIST VAR "interrupted"\n',
                         'BEGIN LIST VAR interrupted\nVAR interrupted ups.status "OL"\n')])
    # A bound but non-listening port makes any attempted connection fail.
    with socket.socket() as unused:
        unused.bind(("127.0.0.1", 0))
        result = subprocess.run([str(BINARY), "127.0.0.1", str(unused.getsockname()[1]),
                                 "--plaintext", "--device-snapshots"],
                                capture_output=True, text=True, check=True, timeout=5)
    assert json.loads(result.stdout) == [] and not result.stderr


def check_variable_options():
    def read(name, types, value, *, enums=(), ranges=()):
        query = f"demo {name}"
        followups = [(f"GET VAR {query}\n".encode(), f'VAR {query} "{value}"\n')]
        for kind, rows in (("ENUM", [f'"{v}"' for v in enums]),
                           ("RANGE", [f"{low} {high}" for low, high in ranges])):
            if kind in types:
                body = "".join(f"{kind} {query} {row}\n" for row in rows)
                followups.append((f'LIST {kind} "demo" "{name}"\n'.encode(),
                                  f"BEGIN LIST {kind} {query}\n{body}END LIST {kind} {query}\n"))
        run_case(f"GET TYPE {query}\n".encode(), f"TYPE {query} {' '.join(types)}\n",
                 ["--options", "demo", name],
                 {"ups": "demo", "name": name, "value": value, "types": types,
                  "enum_values": list(enums), "ranges": [{"min": a, "max": b} for a, b in ranges]},
                 followups=followups)

    read("ups.mode", ["RW", "ENUM", "STRING:32"], "机房", enums=["机房", "备用"])
    read("input.transfer.low", ["RW", "RANGE", "NUMBER"], "100",
         ranges=[("90", "100"), ("102", "105")])
    read("battery.voltage", ["NUMBER"], "001.50")
    result = run_case(b"GET TYPE demo ups.mode\n", "TYPE demo ups.mode RW ENUM\n",
                      ["--options", "demo", "ups.mode"], success=False, followups=[
                          (b"GET VAR demo ups.mode\n", 'VAR demo ups.mode "eco"\n'),
                          (b'LIST ENUM "demo" "ups.mode"\n', "ERR DATA-STALE\n"),
                      ])
    assert result.returncode == 1 and result.stdout == ""
    assert result.stderr == "Could not read variable options.\n"


def check_inventory():
    run_case(
        b"LIST VAR rack\n",
        'BEGIN LIST VAR rack\nVAR rack vendor.note ""\nVAR rack battery.runtime "00120"\n'
        'VAR rack vendor.label "spare" "" "001.50"\n'
        r'VAR rack ups.id "Étage \#2 \"B\" C:\\UPS"' + '\nEND LIST VAR rack\n',
        ["--inventory", "rack"],
        {
            "battery.runtime": {"values": ["00120"], "description": "Battery runtime (seconds)", "types": ["NUMBER"]},
            "ups.id": {"values": [r'Étage #2 "B" C:\UPS'], "description": r'机房 #2 "B" C:\UPS', "types": ["RW", "STRING:64"]},
            "vendor.label": {"values": ["spare", "", "001.50"], "description": "", "types": ["STRING:32"]},
            "vendor.note": {"values": [""], "description": "Description unavailable", "types": ["RW", "STRING:32"]},
        },
        followups=[
            (b"GET DESC rack battery.runtime\n", 'DESC rack battery.runtime "Battery runtime (seconds)"\n'),
            (b"GET TYPE rack battery.runtime\n", "TYPE rack battery.runtime NUMBER\n"),
            (b"GET DESC rack ups.id\n", r'DESC rack ups.id "机房 \#2 \"B\" C:\\UPS"' + '\n'),
            (b"GET TYPE rack ups.id\n", "TYPE rack ups.id RW STRING:64\n"),
            (b"GET DESC rack vendor.label\n", 'DESC rack vendor.label ""\n'),
            (b"GET TYPE rack vendor.label\n", "TYPE rack vendor.label STRING:32\n"),
            (b"GET DESC rack vendor.note\n", 'DESC rack vendor.note "Description unavailable"\n'),
            (b"GET TYPE rack vendor.note\n", "TYPE rack vendor.note RW STRING:32\n"),
        ],
    )


def check_selected_inventory():
    listing = ('BEGIN LIST VAR rack\nVAR rack battery.runtime "60"\nVAR rack ups.status "OL CHRG"\n'
               'VAR rack ups.contact ""\nVAR rack input.L1-N.voltage "0230.50"\nEND LIST VAR rack\n')
    run_case(b"LIST VAR rack\n", listing,
             ["--inventory", "rack", "UPS.STATUS", "ups.contact", "input.l1-n.voltage", "Ups.Status"],
             {"input.L1-N.voltage": {"values": ["0230.50"], "description": "Phase 1", "types": ["NUMBER"]},
              "ups.contact": {"values": [""], "description": "Site contact", "types": ["RW", "STRING:64"]},
              "ups.status": {"values": ["OL CHRG"], "description": "UPS status", "types": ["STRING:32"]}},
             followups=[
                 (b"GET DESC rack input.L1-N.voltage\n", 'DESC rack input.L1-N.voltage "Phase 1"\n'),
                 (b"GET TYPE rack input.L1-N.voltage\n", "TYPE rack input.L1-N.voltage NUMBER\n"),
                 (b"GET DESC rack ups.contact\n", 'DESC rack ups.contact "Site contact"\n'),
                 (b"GET TYPE rack ups.contact\n", "TYPE rack ups.contact RW STRING:64\n"),
                 (b"GET DESC rack ups.status\n", 'DESC rack ups.status "UPS status"\n'),
                 (b"GET TYPE rack ups.status\n", "TYPE rack ups.status STRING:32\n"),
             ])
    missing = run_case(b"LIST VAR rack\n", listing, ["--inventory", "rack", "ups.status", "battery.voltage"],
                       success=False)
    assert missing.returncode == 1 and missing.stdout == ""
    assert missing.stderr == 'Variable "battery.voltage" was not listed for "rack".\n'


def check_inventory_case_collisions():
    listing = ('BEGIN LIST VAR rack\nVAR rack vendor.Label "A"\n'
               'VAR rack vendor.label "B"\nEND LIST VAR rack\n')
    ambiguous = run_case(b"LIST VAR rack\n", listing, ["--inventory", "rack", "VENDOR.LABEL"], success=False)
    assert ambiguous.stderr == 'Variable "VENDOR.LABEL" is ambiguous for "rack".\n'
    run_case(b"LIST VAR rack\n", listing, ["--inventory", "rack", "vendor.label"],
             {"vendor.label": {"values": ["B"], "description": "Label B", "types": ["STRING:8"]}},
             followups=[(b"GET DESC rack vendor.label\n", 'DESC rack vendor.label "Label B"\n'),
                        (b"GET TYPE rack vendor.label\n", "TYPE rack vendor.label STRING:8\n")])


def check_inventory_changes():
    for code in ("DATA-STALE", "UNKNOWN-UPS"):
        result = run_case(b"LIST VAR rack\n", f"ERR {code}\n", ["--inventory", "rack"], success=False)
        assert result.returncode == 1 and result.stdout == ""
        assert result.stderr == f'Inventory failed at LIST VAR for "rack": server error ({code})\n'
    listing = ('BEGIN LIST VAR rack\nVAR rack battery.runtime "00120"\n'
               'VAR rack ups.id "fixture"\nVAR rack vendor.note ""\nEND LIST VAR rack\n')
    for stage, reply, reason in [
        ("GET TYPE", "ERR VAR-NOT-SUPPORTED\n", "variable no longer supported (VAR-NOT-SUPPORTED)"),
        ("GET DESC", "ERR DATA-STALE\n", "server error (DATA-STALE)"),
        ("GET TYPE", "", "server disconnected"),
        ("GET DESC", "", "server disconnected"),
    ]:
        followups = [
            (b"GET DESC rack battery.runtime\n", 'DESC rack battery.runtime "Battery runtime (seconds)"\n'),
            (b"GET TYPE rack battery.runtime\n", "TYPE rack battery.runtime NUMBER\n"),
        ]
        if stage == "GET TYPE":
            followups.append((b"GET DESC rack ups.id\n", 'DESC rack ups.id "UPS system identifier"\n'))
        # An empty final reply closes the fixture socket before the client receives a line.
        followups.append((f"{stage} rack ups.id\n".encode(), reply))
        result = run_case(b"LIST VAR rack\n", listing, ["--inventory", "rack"], success=False, followups=followups)
        assert result.returncode == 1 and result.stdout == ""
        assert result.stderr == f'Inventory failed at {stage} for "ups.id": {reason}\n', result.stderr


def main():
    assert BINARY.is_file(), "run moon build --target native first"
    description = 'Desk "A"\t#3\\电源'
    expected_description = 'Desk "A"#3\\'
    encoded = description.replace("\\", "\\\\").replace('"', '\\"').replace("#", "\\#")
    run_case(b"LIST UPS\n", f'BEGIN LIST UPS\nUPS demo "{encoded}"\nEND LIST UPS\n', [],
             [{"name": "demo", "description": expected_description}])
    run_case(b"LIST UPS\n", f'BEGIN LIST UPS\nUPS rack-z "{encoded}"\nUPS bench-a ""\nEND LIST UPS\n',
             ["--ups-utf8"], [{"name": "rack-z", "description": description},
                              {"name": "bench-a", "description": ""}])
    run_case(b'LIST VAR "demo"\n',
             'BEGIN LIST VAR demo\nVAR demo ups.status "OL CHRG"\nVAR demo battery.charge "100"\nEND LIST VAR demo\n',
             ["--vars", "demo"], [{"name": "ups.status", "value": "OL CHRG"},
                                     {"name": "battery.charge", "value": "100"}])
    run_case(b'GET VAR demo ups.status\n', 'VAR demo ups.status "OL CHRG"\n',
             ["--get", "demo", "ups.status"], {"ups": "demo", "name": "ups.status", "value": "OL CHRG"})
    run_case(b'GET UPSDESC demo\n', f'UPSDESC demo "{encoded}"\n',
             ["--ups-desc", "demo"], {"ups": "demo", "description": description})
    run_case(b'GET DESC demo ups.status\n', f'DESC demo ups.status "{encoded}"\n',
             ["--desc", "demo", "ups.status"],
             {"ups": "demo", "name": "ups.status", "description": description})
    run_case(b'GET TYPE demo ups.model\n', 'TYPE demo ups.model RW STRING:32\n',
             ["--type", "demo", "ups.model"],
             {"ups": "demo", "name": "ups.model", "types": ["RW", "STRING:32"]})
    run_case(b'GET TYPE demo battery.charge\n', 'TYPE demo battery.charge\n',
             ["--type", "demo", "battery.charge"],
             {"ups": "demo", "name": "battery.charge", "types": []})
    run_case(b'LIST RW "demo"\n',
             'BEGIN LIST RW demo\nRW demo ups.id "020"\nEND LIST RW demo\n',
             ["--rw", "demo"], [{"name": "ups.id", "value": "020"}])
    run_case(b'LIST ENUM "demo" "ups.mode"\n',
             'BEGIN LIST ENUM demo ups.mode\nENUM demo ups.mode "Eco mode"\nENUM demo ups.mode ""\nEND LIST ENUM demo ups.mode\n',
             ["--enum", "demo", "ups.mode"], {"ups": "demo", "name": "ups.mode", "values": ["Eco mode", ""]})
    run_case(b'LIST RANGE "demo" "input.transfer.low"\n',
             'BEGIN LIST RANGE demo input.transfer.low\nRANGE demo input.transfer.low "90" "100"\nRANGE demo input.transfer.low "102" "105"\nEND LIST RANGE demo input.transfer.low\n',
             ["--range", "demo", "input.transfer.low"],
             {"ups": "demo", "name": "input.transfer.low", "ranges": [{"min": "90", "max": "100"}, {"min": "102", "max": "105"}]})
    run_case(b'LIST CMD "demo"\n', 'BEGIN LIST CMD demo\nCMD demo load.off\nEND LIST CMD demo\n',
             ["--commands", "demo"], ["load.off"])
    run_case(b'GET CMDDESC demo load.off\n', 'CMDDESC demo load.off "Turn off the load immediately"\n',
             ["--cmd-desc", "demo", "load.off"],
             {"ups": "demo", "command": "load.off", "description": "Turn off the load immediately"})
    run_case(b"LIST UPS\n", "BEGIN LIST UPS\nEND LIST UPS\n", [], [])
    run_case(b"LIST UPS\n", "ERR ACCESS-DENIED\n", [], success=False)
    run_case(b'GET NUMLOGINS demo\n', 'NUMLOGINS demo 0\n',
             ["--num-logins", "demo"], {"ups": "demo", "num_logins": 0})
    run_case(b'LIST CLIENT "demo"\n',
             'BEGIN LIST CLIENT demo\nCLIENT demo ::1\nCLIENT demo ::1\nEND LIST CLIENT demo\n',
             ["--clients", "demo"], ["::1", "::1"])
    for command, flag, value in [("VER", "server-version", 'Network UPS Tools  upsd "2.8.4" # fixture'),
                                  ("NETVER", "net-version", "1.3"), ("PROTVER", "protocol-version", "1.3"),
                                  ("HELP", "server-help", "Commands: HELP VER")]:
        run_case((command + "\n").encode(), value + "\n", ["--" + flag], value)
    run_case(b"LIST UPS\n", "BEGIN LIST UPS\nUPS rack Rack\nUPS desk Desk\nEND LIST UPS\n",
             ["--all-clients"], {"rack": ["192.0.2.7", "192.0.2.7"]}, followups=[
                 (b"LIST CLIENT rack\n", "BEGIN LIST CLIENT rack\nCLIENT rack 192.0.2.7\n"
                                          "CLIENT rack 192.0.2.7\nEND LIST CLIENT rack\n"),
                 (b"LIST CLIENT desk\n", "BEGIN LIST CLIENT desk\nEND LIST CLIENT desk\n"),
             ])
    run_case(b"GET VAR demo ups.id\n",
             r'VAR demo ups.id "机房 \#2 \"A\" C:\\UPS"' + "\n",
             ["--get-utf8", "demo", "ups.id"],
             {"ups": "demo", "name": "ups.id", "value": r'机房 #2 "A" C:\UPS'})
    run_case(b"LIST UPS\n", 'BEGIN LIST UPS\nUPS rack-z "Rack Z"\nUPS bench-a "Bench A"\n'
             'UPS rack-z "Rack Z"\nUPS rack-m "Rack M"\nEND LIST UPS\n',
             ["--ups-names"], ["rack-z", "bench-a", "rack-m"])
    run_case(b"LIST UPS\n", "BEGIN LIST UPS\nEND LIST UPS\n", ["--ups-names"], [])
    run_case(b'LIST VAR "demo"\n',
             'BEGIN LIST VAR demo\nVAR demo ups.status "OL CHRG"\n'
             r'VAR demo device.note "机房 \#2"' + '\nVAR demo battery.voltage "001.50"\n'
             'VAR demo ups.contact ""\nEND LIST VAR demo\n', ["--vars-utf8", "demo"],
             [{"name": "ups.status", "value": "OL CHRG"}, {"name": "device.note", "value": "机房 #2"},
              {"name": "battery.voltage", "value": "001.50"}, {"name": "ups.contact", "value": ""}])
    run_case(b'LIST VAR "demo"\n', 'BEGIN LIST VAR demo\nEND LIST VAR demo\n',
             ["--vars-utf8", "demo"], [])
    run_case(b"LIST VAR demo\n",
             'BEGIN LIST VAR demo\nVAR demo ups.id "old"\n'
             r'VAR demo ups.id "机房 \#2" "" "001.50"' + '\nEND LIST VAR demo\n',
             ["--all-values-utf8", "demo"], {"ups.id": ["机房 #2", "", "001.50"]})
    result = run_case(b"LIST VAR demo\n", "ERR DATA-STALE\n",
                      ["--all-values-utf8", "demo"], success=False)
    assert result.returncode == 1 and result.stdout == ""
    assert result.stderr == "Could not read variable values (DATA-STALE).\n"
    check_rw_utf8()
    check_enum_utf8()
    check_variable_options()
    check_device_snapshots()
    check_query_port()
    check_scalar_errors()
    check_inventory()
    check_selected_inventory()
    check_inventory_case_collisions()
    check_inventory_changes()
    print("CLI JSON smoke: escaped UTF-8, lists, scalar read, metadata, inventory, discovery, empty result and failure exit passed (60 cases)")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=BINARY,
                        help="path to the native examples/query executable")
    BINARY = parser.parse_args().binary.resolve()
    main()
