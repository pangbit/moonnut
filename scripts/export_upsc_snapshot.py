"""Convert a saved MoonNUT query JSON export to one UTF-8 upsc variable listing."""

import argparse
import json
import sys


def device_variables(devices, ups):
    if not all(isinstance(item, dict) and isinstance(item.get("ups"), str) for item in devices):
        raise ValueError("--ups requires a --device-snapshots export with recorded UPS names")
    matches = [item for item in devices if item["ups"] == ups]
    if not matches:
        raise ValueError(f"UPS {ups!r} is absent from the export")
    if len(matches) != 1:
        raise ValueError(f"UPS {ups!r} occurs more than once in the export")
    reading = matches[0]
    status = reading.get("status")
    if status == "server_error" and isinstance(reading.get("code"), str):
        raise ValueError(f"UPS {ups!r}: server_error ({reading['code']})")
    if status != "ok":
        raise ValueError(f"UPS {ups!r}: {status or 'missing status'}")
    if not isinstance(reading.get("variables"), list):
        raise ValueError(f"UPS {ups!r} has no complete variable list")
    return reading["variables"]


def upsc_listing(rows):
    lines = []
    for row in rows:
        if not isinstance(row, dict):
            raise ValueError("expected a variable row")
        if "ups" in row and "status" in row:
            raise ValueError("select a device from this export with --ups NAME")
        name, value = row.get("name"), row.get("value")
        if not isinstance(name, str) or not name or not isinstance(value, str):
            raise ValueError("expected a variable name and string value")
        line = f"{name}: {value}"
        if ": " in name or "\r" in line or "\n" in line:
            raise ValueError("a variable cannot be represented as a single upsc listing row")
        lines.append(line + "\n")
    return "".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("export", metavar="FILE", help="query JSON file or - for stdin")
    parser.add_argument("--ups", help="exact UPS name recorded by --device-snapshots")
    args = parser.parse_args()
    try:
        stream = sys.stdin.buffer if args.export == "-" else open(args.export, "rb")
        with stream:
            rows = json.load(stream)
        if not isinstance(rows, list):
            raise ValueError("expected a JSON array from the query example")
        if args.ups is not None:
            rows = device_variables(rows, args.ups)
        listing = upsc_listing(rows)
        sys.stdout.buffer.write(listing.encode("utf-8"))
    except (ValueError, OSError) as error:
        sys.exit(str(error))


if __name__ == "__main__":
    main()
