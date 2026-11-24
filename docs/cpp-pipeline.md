# C++ cross-UPS variable maps / C++ 跨 UPS 变量映射

`Client::get_multi_ups_var_values_cpp(devices)` and the corresponding `Session`
method return `Map[String, Map[String, Array[String]]]`: UPS → variable → values.
The fixed NUT 2.8.4 reference is the actual public C++
[`TcpClient::getDevicesVariableValues`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L966).
`libupsclient` does not provide this aggregate interface. The original
[get_multi_ups_var_values](pipeline-values.md) retains its C-profile parsing and
encoding; the explicit entry reuses the [C++ LIST/maps](cpp-maps.md).

1. Copy, sort by UTF-8 byte lexical order and deduplicate the selected names.
   Validate all names before sending; Client validates before connecting.
2. On one connection, send every `LIST VAR ` + raw name **before reading** any
   reply. One Session lock covers the whole operation. Unlike the single-UPS
   getter, the aggregate preserves the trailing space for an empty UPS name,
   following the reference's unconditional `"VAR " + name` construction.
3. Read results in request order with exact BEGIN/END frames, byte-sensitive row
   prefixes and independent C++ words. Retain UTF-8, `#`, `=`, tabs, quotes,
   backslashes, unusual upstream escape addition and a value's terminal CR.
4. Project each complete list to its map: case-sensitive and empty keys survive;
   the last duplicate key replaces the entire earlier array. Value order, empty
   and repeated values survive, and a name-only row maps to `[]`.
5. Omit a device with a canonical ERR or raw frame/prefix failure, then try the
   next device at the current cursor. [Semantic-error handling](cpp-recovery.md)
   does not scan for END or drain old replies. Successful empty maps count as data. If every
   device in a nonempty selection fails, raise `NoDeviceData` (reference
   `"Invalid device"`). Empty input returns `{}` without connecting or IO.

After complete replies, Session remains usable, including after all-error results.
The overall timeout covers the operation; existing row/response limits reset per
device. No atomic snapshot is implied. Map key iteration is unspecified, unlike
`std::map` sorted iteration; structural content comparisons do not close key order.

```mbt nocheck
let client = Client::new("ups.example.invalid", security=Tls)
let values = client.get_multi_ups_var_values_cpp(["backup", "primary", "backup"])
// values.get("primary") is that UPS's complete variable-to-values map.
```

The extra query example accepts final `--multi-values-cpp [UPS...]`, consuming all
remaining arguments as names and printing nested JSON in either output mode.
Put transport and `--json` options before it. This is an example API format.

```sh
moon run examples/query --target native -- ups.example.invalid 3493 --tls --json --multi-values-cpp backup primary
```

## Remaining differences / 保留差异

The reference catches every `NutException` per device and attempts to process the
queued responses. The subsequent [semantic-error batch](cpp-recovery.md) follows
that behavior for consumed canonical ERR and frame/prefix failures, retaining
the literal cursor and connection state. IO, limits, UTF-8 decoding/error-code
validation errors and missing row fields retain local cleanup; broader invalid-byte
and malformed-ERR behavior remains unverified. Subsequent [single-LIST handling](cpp-list-recovery.md)
shares consumed-error cursor preservation while propagating the individual error.

A missing first row field uses the shared local Protocol guard; the reference's
unchecked `row[0]` is not executed. Invalid byte strings, malformed ERR, full
resource/timeout/cancellation behavior, object wrappers/ownership/ABI, full IO/TLS
diagnostics and cleanup timing remain open. Raw/quoted/empty UPS mocks do not
establish that real upsd accepts those names. Key order remains unaligned.

Default TryTls still tries unverified TLS and accepts plaintext fallback on
STARTTLS refusal, including configured credentials. Explicit `Tls`/`--tls`
requires verification.
## 中文

跨设备流水线在同一连接上发送各设备的变量列表请求，然后按请求顺序收取回复。每个设备的结果分别保存。
