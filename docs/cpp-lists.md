# C++ name lists / C++ 名称列表

Client and Session expose four explicit C++ name-list getters, returning a
sorted unique `Array[String]` for the reference's `std::set<std::string>`:

| moonnut method | Fixed NUT 2.8.4 public C++ method | Request |
| --- | --- | --- |
| `get_ups_names_cpp()` | [`getDeviceNames`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L892) | `LIST UPS` |
| `get_var_names_cpp(ups)` | [`getDeviceVariableNames`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L913) | `LIST VAR <raw ups>` |
| `get_rw_var_names_cpp(ups)` | [`getDeviceRWVariableNames`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L926) | `LIST RW <raw ups>` |
| `get_command_names_cpp(ups)` | [`getDeviceCommandNames`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1031) | `LIST CMD <raw ups>` |

Each operation sends one LIST. UPS parameters retain their raw spelling after
control validation, using the construction already used by the explicit C++
GET path; an empty parameter omits the parameter space. Names are the first
field of each row, ordered lexicographically by UTF-8 bytes and deduplicated.
Only the UPS getter filters empty names; VAR, RW and CMD retain them. Additional
row fields are ignored, including current variable values. RW does not prove
SET permission, and listing commands never executes them.

The [fixed `parseList`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1224)
requires byte-exact `BEGIN LIST <request>` and `END LIST <request>` lines.
Case and CR bytes matter. Row prefixes are raw and case-sensitive, without a
required delimiter after the prefix. Remaining bytes use the same C++ `explode`
as the [explicit GET getters](cpp-values.md): UTF-8, empty fields, `#`, `=`, tabs,
quotes/backslashes and the upstream unusual escape addition keep that profile.
Existing C list methods and value-map/pipeline methods keep their C parser;
their parsers retain their own semantics.

```mbt nocheck
let client = Client::new("ups.example.invalid", security=Tls)
let devices = client.get_ups_names_cpp()
let variables = client.get_var_names_cpp("primary")
let writable = client.get_rw_var_names_cpp("primary")
let commands = client.get_command_names_cpp("primary")
```

The extra query example offers `--ups-names-cpp`, `--var-names-cpp UPS`,
`--rw-names-cpp UPS` and `--cmd-names-cpp UPS`. These print a JSON array in either
output mode. The adapter serializes the actual public C++ set in its iteration
order; JSON escaping differences are compared as parsed string arrays, and raw
stdout/stderr are retained. Generic example errors are not C++ exception text.

## Errors and remaining differences / 错误及保留差异

A canonical ERR or a complete-line frame/prefix failure raises the corresponding
error without a partial result, implicit LOGOUT or close. The subsequent
[single-LIST repair](cpp-list-recovery.md) directly compares persistent reference
reuse after these failures. The next read uses the current cursor; leftover rows
and END may shift replies, including returning an old matching row as a GET value.
IO/EOF/limits/decoding failures retain local cleanup.

A fully read row with no first field raises `Protocol("missing C++ LIST name")`
after END. This is a local native expectation only; the reference's unchecked
`row[0]` path was not executed. Controls in supplied names, invalid UTF-8 byte
values, malformed ERRs, limits/timeouts, cancellation, broad error reuse,
LIST/map/pipeline paths beyond these four name sets, key iteration of maps,
object wrappers/ownership/ABI and complete IO/TLS remain open in the compatibility scope. Raw quoted/empty-name mocks do not prove real upsd accepts those names.

Default TryTls still attempts unverified TLS and permits plaintext fallback on
STARTTLS refusal, including configured credentials. Explicit `Tls`/`--tls`
requires verification. These tests use plaintext loopback; no TLS parity claim.

## 中文

新增明确的四种 C++ 名称列表，Client/Session 均可读取 UPS、变量、可写变量和命令名称。
结果对应参考 `std::set`：按 UTF-8 字节序排序去重，只取首字段；仅 UPS 过滤空名，其他
三种保留空串。起止帧逐字节相等，行前缀不要求分隔符；复用既有 C++ 分词，C 列表及值
映射/流水线路径不变。RW 只读名称、不证明写权限；命令列表不执行命令。
