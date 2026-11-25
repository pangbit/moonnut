# Client compatibility scope

| Public entry point | Scope covered by the read-only workflow |
| --- | --- |
| `upsrw -l` | Current values, enum choices, inclusive numeric ranges and incremental terminal output |
| `upslog -F` | Named shared output, local file errors, continued sampling of two synthetic targets and recovery after one temporary disconnect |
| `parse_upsc_snapshot` and `examples/power_events` | Importing saved rows, building an external native consumer, line-power transitions, low battery and repeated samples |

[Reproduce the checks](scenarios.md). [Fixed upstream references](comparison.md).

The SDK also provides device discovery, persistent sessions, variable reads
and metadata, C++-style client objects and explicit administrative operations.
Their public interfaces are in [the package interface](../pkg.generated.mbti).
The workflow above exercises only the listed read-only behavior. Hardware,
production deployment, complete CLI compatibility and ABI substitution are
outside this validation.

## Candidate verification matrix

Record the candidate commit (`git rev-parse HEAD`), platform, and the revision
used to build the executables. For each row, record the command, exit status and
observed output. If a prerequisite is unavailable, leave that row pending.
A run with a prebuilt executable provides evidence for its build revision.

| User task | Prerequisites | Expected observations |
| --- | --- | --- |
| Inspect one variable's current value and allowed choices | Native `upsrw` and `query`, Python 3, a pseudo-terminal and loopback TCP | `GET VAR` returns `Eco mode` and `100` for the two fixture variables. The terminal marks `Eco mode` and `90-100` as selected. The JSON record keeps `90..100` and `102..105` separate. |
| Follow two UPSes through a disconnect | Native `sample_services`, Python 3 and loopback TCP | Over four rounds the healthy service supplies four readings on one connection. Its peer reports `transport_closed`, then `disconnected`, and returns a reading after explicit retry. The fixture checks eight records. |
| Replay a power transition without duplicate notifications | Native `power_events` and the three supplied files | Five polls produce exactly three lines in order, `ONBATT`, `LOWBATT`, `ONLINE`. The repeated low-battery poll adds no line. |

From the checkout root, set `bin` to the directory containing the native
`cmd` and `examples` directories. The file replay can run independently:

```sh
bin=${MOONNUT_BIN_DIR:-_build/native/debug/build}
"$bin/examples/power_events/power_events.exe" --snapshots \
  samples/ups.txt samples/on-battery.txt samples/low-battery.txt \
  samples/low-battery.txt samples/ups.txt
```

Once candidate binaries and loopback listeners are available, run the two
process checks in the same shell. The first writes its terminal observations
and query records to a fresh directory.

```sh
results=$(mktemp -d)
python3 scripts/upsrw_options_integration.py --binary "$bin/cmd/upsrw/upsrw.exe" \
  --query "$bin/examples/query/query.exe" --evidence "$results/variable-options.json"
python3 scripts/sample_services_integration.py "$bin/examples/sample_services/sample_services.exe"
```

For a direct upstream comparison, the first command also accepts
`--reference /path/to/upsrw` from NUT 2.8.4. SDK callers currently receive
the value and the advertised intervals. A future SDK selection test should
check both a value on the boundary (`100`) and a value in the gap (`101`).
[SDK option records](discovery.md#read-the-options-for-one-variable) · [Native build and package checks](scenarios.md)

## 中文

本表列出可从本地合成数据复验的范围。SDK 的其他公开接口可查阅包接口文件；三项场景的结果仅对应表中行为。
