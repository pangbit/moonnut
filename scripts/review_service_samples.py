"""Review a sample_devices or sample_services JSONL capture for per-UPS read availability and identity."""

import argparse
import json
import sys


REPORT_FIELDS = (
    "ups.id", "device.mfr", "device.model", "device.serial",
    "ups.mfr", "ups.model", "ups.serial", "ups.status",
)


def review_sample(number, sample, history, *, device_record):
    if not isinstance(sample, dict):
        raise ValueError("expected a sample object")
    host, port, ups = (sample.get(key) for key in ("host", "port", "ups"))
    if not isinstance(ups, str):
        raise ValueError("expected a UPS name")
    row = {"round": number}
    if device_record:
        if "host" in sample or "port" in sample:
            raise ValueError("sample_devices rows do not carry an endpoint")
    else:
        if not isinstance(host, str) or type(port) is not int:
            raise ValueError("expected host and port for a service sample")
        row.update(host=host, port=port)
    row["ups"] = ups
    source = (host, port, ups)
    last_seen, last_readable = history.get(source, (0, None))
    if number <= last_seen:
        raise ValueError("expected one observation per source per round in increasing order")
    if ("error" in sample) == ("values" in sample):
        raise ValueError("expected exactly one of error and values")

    if "error" in sample:
        if not isinstance(sample["error"], str):
            raise ValueError("expected a sample error string")
        row.update(availability="unavailable", error=sample["error"])
        if last_readable is not None:
            row["last_readable_round"] = last_readable
    else:
        values = sample["values"]
        if not isinstance(values, dict) or not all(
            isinstance(entries, list) and all(isinstance(value, str) for value in entries)
            for entries in values.values()
        ):
            raise ValueError("expected a map of variable names to lists of strings")
        if last_readable is None:
            availability = "first_readable"
        elif last_seen != last_readable:
            availability = "recovered"
        else:
            availability = "readable"
        row.update(availability=availability, variable_count=len(values),
                   reported={key: values[key] for key in REPORT_FIELDS if key in values})
        last_readable = number
    history[source] = (number, last_readable)
    return row


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("capture", type=argparse.FileType("r", encoding="utf-8"),
                        help="one sampler capture, or - for stdin")
    args = parser.parse_args()
    history = {}
    with args.capture as stream:
        for line_number, line in enumerate(stream, 1):
            try:
                record = json.loads(line)
                if not isinstance(record, dict) or type(record.get("round")) is not int:
                    raise ValueError("expected a record with an integer round")
                device_record = "sample" not in record and "samples" not in record
                if device_record:
                    samples = [record]
                elif "sample" in record and "samples" in record:
                    raise ValueError("expected either sample or samples")
                else:
                    samples = [record["sample"]] if "sample" in record else record["samples"]
                if not isinstance(samples, list) or not samples:
                    raise ValueError("expected a nonempty sample list")
                for sample in samples:
                    row = review_sample(record["round"], sample, history, device_record=device_record)
                    print(json.dumps(row, ensure_ascii=False), flush=True)
            except ValueError as error:
                sys.exit(f"{stream.name}, line {line_number}: {error}")


if __name__ == "__main__":
    main()
