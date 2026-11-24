# C++ single-variable values / C++ 单变量读取

`Client::get_var_values_cpp(ups, name)` and the corresponding `Session` method
return `Array[String]` using the wire/value behavior of the fixed NUT 2.8.4
[`TcpClient::getDeviceVariableValue`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L944),
its [`get`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1192)
and independent byte-state `explode` implementation. This explicit method leaves
`get`, `get_var_values`, existing CLI operations and LIST maps on their reviewed C profile.
It does not switch the connection to a global C++ mode.

The normal read path preserves UTF-8, `#`, `=`, tabs, empty/duplicate values and
their order. The initial loopback probe exposed a real profile difference: for
`VAR demo ups.model "电源 #1=A" A=B A#B A<TAB>B`, the existing C-profile getter
returned `[" "]` with parseconf diagnostics; C++ returned
`["电源 #1=A", "A=B", "A#B", "A\tB"]`. Both behaviors now have distinct APIs.

- The request is `GET VAR ` + ups + ` ` + name, concatenated verbatim as C++ does.
  Client and Session reject control characters before connecting/sending; no
  quoting or escaping is added. In particular, this does not fix upstream's raw
  construction for names containing spaces or quote characters.
- Reply validation compares the exact raw UTF-8 byte prefix, including case.
  Like C++, it does not require a delimiter after the prefix. A prefix-only reply
  returns `[]`; a suffix immediately after the prefix becomes value data.
- Only ASCII space separates unquoted words. Quotes and backslashes follow C++
  state transitions, including adjacent quoted/unquoted word splitting and its
  unusual integer-addition escape branch (`"X\ Y"` becomes `X|Y`). CR before LF
  is retained as value data. We do not silently correct reference behavior.
- A complete canonical ERR maps to `Server(code)`; a wrong echoed prefix maps to
  `Protocol`. Since the whole line has been consumed, the explicit Session can
  continue. Limits, locking, deadlines and incomplete-read disconnect cleanup
  use the existing connection policy. No automatic reconnect or replay.

```mbt nocheck
let client = Client::new("ups.example.invalid", security=Tls)
let values = client.get_var_values_cpp("demo", "ups.model")
// Example value: ["电源 #1=A"]
```

The extra query example exposes `--get-values-cpp UPS VARIABLE`, printing the
value array as JSON in either output mode. Its generic error text is deliberately
recorded separately from the native C++ adapter's exception text; no CLI text
equivalence is claimed.

```sh
moon run examples/query --target native -- ups.example.invalid 3493 --tls --get-values-cpp demo ups.model
```

Default transport still tries unverified TLS and permits plaintext on STARTTLS
refusal, including configured credentials. Explicit `--tls` requires verification.

## 中文

新增明确的 `get_var_values_cpp`，对照固定 C++ 单变量 getter 的正常读取：原样拼接名称，
按字节和大小写校验回复前缀，独立分词保留 UTF-8、井号、等号、制表符、空值及重复顺序。
保留参考的前缀无分隔符检查、CR 值数据及特殊转义行为；控制字符仍在发送前拒绝。
完整规范 ERR 或错前缀后可复用 Session。现有 C 接口、默认 TLS 及通用清理策略不改。
