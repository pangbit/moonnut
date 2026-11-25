# All variable values for one UPS / 单 UPS 全变量多值

`Client::get_all_var_values(ups)` and `Session::get_all_var_values(ups)` return
`Map[String, Array[String]]` from **one LIST VAR**, without per-variable GETs.
This unreleased capability maps the single-device business operation in NUT 2.8.4
[`TcpClient::getDeviceVariableValues`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L949).
It uses moonnut's existing C-profile scoped LIST reader and error cleanup.
The subsequent explicit [get_all_var_values_cpp](cpp-maps.md) has separate
evidence for C++ raw encoding, word parsing and frames; this API keeps its C profile.

- Each key is the original variable name; keys are case sensitive. A repeated
  name replaces the entire earlier value array, as the reference map does.
- Each array preserves the row's value order, empty strings, duplicates and
  numeric spelling. A name without values maps to `[]`; an empty list maps to `{}`.
- The map is returned only after END LIST. Errors do not expose a partial map.
  A complete server error before BEGIN leaves an explicit Session usable;
  a read/row failure in the list attempts LOGOUT and closes it.
- A successful Session read permits the next query on the same connection.
  A successful fresh Client read closes locally. Existing deadlines and limits
  apply. A row without a variable name raises Protocol instead of indexing it.

The existing `list_vars` remains the strict, single-value array API; `get_var_values`
reads just one variable. The new method is a complete single-device collection,
not an atomic snapshot or the cross-device `getDevicesVariableValues` operation.

```mbt nocheck
let client = Client::new("ups.example.invalid", security=Tls)
let values = client.get_all_var_values("demo")
// values.get("ups.status") == Some(["OL CHRG", "", "OL"]), for example.
```

For UTF-8 device labels, `--all-values-utf8 UPS` reads the complete value map
with one `LIST VAR`. It decodes NUT escapes and preserves empty strings and
numeric spelling. A failed read exits with status 1 and leaves stdout empty.
The `--all-values UPS` option uses the C-compatible parser.

```sh
moon run examples/query --target native -- ups.example.invalid 3493 --tls --json --all-values-utf8 demo
```

JSON is the variable-to-array object. Text prints each name and its JSON array;
this is an example format, not an official CLI format. Map iteration/key output
order is unspecified, unlike C++ `std::map` lexical iteration. Values are not sorted.
The default transport still tries **unverified TLS** and permits plaintext on
STARTTLS refusal, including configured credentials; `--tls` above requires
verification. No default/TLS equivalence is inferred from the plaintext tests.

### Read scalar values by name

Use `client.get_ups_vars(ups)` for a single poll or the same method on an open
`Session` for successive polls. Each call sends one `LIST VAR` and returns a
fresh `Map[String, String]`, like PyNUT's `GetUPSVars` for ordinary scalar
readings. Names are case sensitive. An empty value stays present, an absent
variable has no key, and a repeated name keeps its last listed scalar. The SDK
decodes NUT escapes and UTF-8 text. A server error such as `DATA-STALE` propagates.

```mbt nocheck
let readings = session.get_ups_vars("demo")
let charge = readings.get("battery.charge") // Some("098") or None
```

## 中文

从 PyNUT 的 `GetUPSVars` 迁移时，`client.get_ups_vars(ups)` 或 `session.get_ups_vars(ups)` 每轮用一条 `LIST VAR` 返回全新的标量映射。例如读取 `battery.charge` 可得到 `Some("098")`，空值为 `Some("")`，缺少变量为 `None`。

新增 `Client`/`Session::get_all_var_values(ups)`，一次 `LIST VAR` 返回一个 UPS
的全部变量多值映射。变量名区分大小写，重复名称由最后一行覆盖；值数组保留顺序、
空串、重复与数字文本。只有名称的行对应空数组，空表对应空映射，缺变量名则报协议错误。
CLI 的 `--all-values-utf8 UPS --json` 可用一次请求读取包含中文和转义字符的完整映射。
只有完整读取后才返回映射，中途出错不会返回半成品；复用既有会话、错误和清理路径。
