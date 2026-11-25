# Cross-UPS variable reads / 跨 UPS 变量流水线读取

`Client::get_multi_ups_var_values(devices)` and the corresponding `Session`
method return `Map[String, Map[String, Array[String]]]`: UPS → variable → values.
The actual aggregate reference is NUT 2.8.4's public C++
[`getDevicesVariableValues`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L966).
`libupsclient` has individual LIST/line interfaces, not this aggregate API; the
new comparison therefore calls C++ directly and makes no C aggregate claim.
The later [explicit C++ pipeline](cpp-pipeline.md) separately covers C++ raw
encoding, words and frames. This API retains
the C profile and close-on-failure policy. Subsequent explicit C++
[semantic recovery](cpp-recovery.md) is confined to that separate entry.

The selected normal and complete-error behavior is:

1. Copy, deduplicate and order selected names by UTF-8 byte lexical order,
   matching the reference `std::set<std::string>` order for these strings.
2. Send every `LIST VAR ups` on one connection **before reading the first reply**.
   The Session lock covers the whole pipeline; other queries cannot interleave.
3. Read each result in request order. A complete canonical server ERR before
   BEGIN omits that UPS and continues with the queued responses. A successful
   empty list still contributes `ups: {}`.
4. Return all successful device maps. If a nonempty selection has no successful
   device, raise `NutError::NoDeviceData`, mapping C++'s `NutException("Invalid device")`.
   Every complete response has been consumed, so an explicit Session remains usable.
5. An empty selection returns `{}` without connecting or sending anything.

Variable arrays and duplicate variable-name replacement use the single-device collector. Empty values, duplicates, spelling and value
order survive; map key iteration order remains unspecified rather than C++ sorted
iteration. Names are encoded by the existing C-profile LIST encoder. Controls are
rejected before any request; Client validates before connecting. The whole-operation
deadline applies to the pipeline, while existing row/response limits reset per
device. Per-read timeouts and cleanup policy are unchanged.

```mbt nocheck
let client = Client::new("ups.example.invalid", security=Tls)
let values = client.get_multi_ups_var_values(["backup", "primary", "backup"])
// One LIST for each distinct UPS; values.get("primary") is its variable map.
```

The read-only example adds a final `--multi-values [UPS...]` option. Put transport
and `--json` options before it; the remaining arguments are all device names.
It prints the nested JSON object in either output mode. An aggregate failure
prints `Error: Invalid device` to stderr and exits 1, as the reference adapter does.

```sh
moon run examples/query --target native -- ups.example.invalid 3493 --tls --json --multi-values backup primary
```

This is an extra example format, not an official CLI. Default transport still
tries **unverified TLS** and accepts plaintext on STARTTLS refusal, including
configured credentials; explicit `--tls` above requires certificate verification.
The tests below use plaintext only and do not establish TLS/default-policy parity.

## Ordered device snapshots

`Client::read_device_snapshots(devices)` and `Session::read_device_snapshots(devices)`
return one `DeviceSnapshot` per distinct name, in first-requested order. Each read
finishes before the next request on the same connection. Variable rows keep
their wire order, UTF-8 text and numeric spelling. Values may change between reads.

| `SnapshotReading` | Meaning |
| --- | --- |
| `Variables(rows)` | Complete response. An empty array means the server listed no variables. |
| `ServerError(code)` | The server reported this code before listing any variables. The next UPS is still queried. |
| `Incomplete` | EOF or an OS I/O failure interrupted this read. Partial rows are discarded. |
| `ReadTimedOut` | The per-read deadline expired. The session was closed and earlier complete results are retained. |
| `NotAttempted` | The session closed during an earlier read, so this UPS was never queried. |

The query example accepts `--device-snapshots UPS...` as its final option and
prints a JSON array with `ups`, `status`, and either `variables` or `code` when
available. A completed report exits successfully even if it contains device
errors. An empty selection returns `[]` offline. Connection setup, whole-operation deadlines,
TLS errors, protocol errors and configured limit errors propagate; the CLI exits nonzero
for these failures. This interface sends no automatic retry.

Run `python3 scripts/packaged_snapshot_smoke.py --archive PATH_TO_ZIP --check-query` to build
independent native consumers and exercise the empty selection and saved notification
frames offline. For live synthetic replies, run `python3 scripts/check_readonly.py` on Linux.

## Replay a saved query export

To inspect one UPS from a saved `query --device-snapshots` JSON array, select
its recorded name. From the repository root, the supplied export prints
`ups.status: OL CHRG` and `battery.voltage: 001.50` in that order.

```sh
python3 scripts/export_upsc_snapshot.py --ups zeta samples/device-snapshots.json
```

To read the result with a native example, check the export succeeded before
opening its output. For example, in a fresh temporary file:

```sh
listing=$(mktemp)
python3 scripts/export_upsc_snapshot.py --ups zeta samples/device-snapshots.json > "$listing" &&
  _build/native/debug/build/examples/status/status.exe --snapshot "$listing"
```

Selection matches the recorded UPS name exactly within this single-service
export. The file carries no host or port. A completed read with zero variables
produces an empty listing and exits zero. A missing device, server
error, interrupted read, timeout or unattempted read exits nonzero with empty
stdout and a reason on stderr.

For the ordered `{name,value}` array from `query --vars-utf8 UPS --json` or
`query --snapshot FILE --json`, omit `--ups`. These rows carry no source name.
Use `-` for stdin or `./-` for a file named `-`. Files and pipes both accept
UTF-8 and BOM-marked UTF-16. Row order, repeated names, empty values, text and
numeric spelling survive conversion. Check the producing query's exit status
when saving an export.

## 中文

新增 Client/Session 跨 UPS 变量读取：设备名复制、按 UTF-8 字节词典序排序并去重；
同一连接先发全部 LIST，再按序读回复，返回 UPS → 变量 → 值数组。完整的 BEGIN 前
ERR 只省略对应 UPS；成功空表仍计入结果。非空选择全部失败时抛 NoDeviceData，
对应参考的 “Invalid device”；已读完完整回复，可继续使用显式会话。空选择不连接。
