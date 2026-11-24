# C++ single-UPS variable maps / C++ 单 UPS 变量映射

`Client::get_all_var_values_cpp(ups)` and `Session::get_all_var_values_cpp(ups)`
return `Map[String, Array[String]]` with the content of the fixed NUT 2.8.4 public
[`TcpClient::getDeviceVariableValues`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L949).
They issue **one LIST VAR**, reuse the [C++ LIST reader](cpp-lists.md)
and its independent word parser, and return only after END LIST.

- The first row field becomes the original, case-sensitive key. Empty keys are
  retained; repeated keys replace the complete earlier array with the last row.
- Remaining fields form the value array in server order, preserving empty and
  repeated strings and numeric spelling. A name-only row maps to `[]`; an empty
  list returns `{}`. Values are not sorted or deduplicated.
- Names are concatenated raw after control validation. An empty UPS parameter
  sends `LIST VAR` without a trailing parameter space. Byte-sensitive row
  prefixes and exact BEGIN/END frames use C++ semantics; UTF-8, `#`, `=`, tabs,
  quotes, backslashes and upstream's unusual escape addition use C++ `explode`.

```mbt nocheck
let client = Client::new("ups.example.invalid", security=Tls)
let values = client.get_all_var_values_cpp("primary")
// values.get("ups.model") may be Some(["电源 #1=A", ""]).
```

The existing [get_all_var_values](batch-values.md) remains the C-profile map
operation. This explicit entry avoids changing previously compared C behavior:

| Behavior | Existing C-profile map | Explicit C++ map |
| --- | --- | --- |
| UPS construction | C-profile quoting/escaping | raw parameter, controls rejected |
| Start/row echo | ASCII case-insensitive token prefix | case-sensitive byte prefix |
| End frame | uppercase END LIST, existing trailing-token rules | exact whole END line |
| Row words | C parseconf | independent C++ explode |
| Keys/values | last-row-wins map, ordered value arrays | same projection after C++ parsing |

One recorded same-input local contrast returns `{"ups.status":["OL"]}` through
the existing C-profile API for `begin LIST VAR demo`, while the explicit C++ API
and fixed C++ reference reject that frame. This is one local C-profile observation,
not a new official C comparison. The extra query flag `--all-values-cpp UPS`
prints the map as a JSON object in either output mode; error output remains the
example's generic text, distinct from the reference adapter's exception text.

## Boundaries / 保留边界

This API covers a single UPS's map content. MoonBit map key iteration remains
unspecified, unlike `std::map` lexical iteration; structural JSON comparisons do
not close that difference. The original cross-UPS pipeline retains its C parser;
the explicit C++ pipeline, broad interrupted-list recovery and full IO/TLS are
not completed by this change. No atomic snapshot is implied.

Canonical ERR and consumed frame/prefix failures expose no partial map and
propagate while leaving the Session open without implicit LOGOUT. See [single-list error handling](cpp-list-recovery.md).

Default TryTls still attempts unverified TLS and permits plaintext fallback on
STARTTLS refusal, including configured credentials. Explicit `Tls`/`--tls`
requires verification.
## 中文

对单台 UPS 调用 `get_all_var_values_cpp` 可取得变量名到值数组的映射。每个数组保留服务端返回的值及其顺序，重复的变量名取最后一行。
