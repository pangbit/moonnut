# Generic GET and variable values / 通用 GET 与变量多值

These APIs belong to the unreleased checkout. The reference is NUT 2.8.4,
commit `541c2ecf0b2ec33dadb9f40b16acbe39042bd103`:
[upscli_get](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsclient.c#L1385)
returns all parsed reply tokens after checking the echoed query prefix.

| API on Client and Session | Result |
| --- | --- |
| `get(["VAR", ups, name])` | Complete reply tokens, including the server's echoed VAR/UPS/name prefix |
| `get_var_values(ups, name)` | Every value token after that prefix, in server order |
| `get_var(ups, name)` | Existing scalar API: first value; missing value raises Protocol |
| `get_var_type(ups, name)` | Existing TYPE API: all type tokens, including unknown ones |

`get` takes a nonempty array without the GET verb. It validates the echo ignoring
ASCII case, but returns the original token case. Values remain strings; empty
strings, duplicates and numeric spellings such as `001.50` are preserved. An
echo-only reply is valid for `get` and returns an empty vector from
`get_var_values`; this does not emulate scalar C callers' access beyond the
returned tokens. Queries with control characters are rejected. Use the dedicated
tracking methods for replies such as ON/PENDING without an echoed query.

For `VAR demo ups.status "OL CHRG" "" OL`, the three results are:

```text
get:            ["VAR", "demo", "ups.status", "OL CHRG", "", "OL"]
get_var_values:  ["OL CHRG", "", "OL"]
get_var:         "OL CHRG"
```

`Client` methods open a fresh connection and close immediately after a complete
reply, including a complete server error. During an established query, an incomplete
reply or transport failure first attempts no-reply LOGOUT through the existing
query cleanup, then closes.
`Session` methods reuse the explicit connection;
call `disconnect()` for no-reply LOGOUT or `close()` for immediate local close.
Canonical server errors remain `Server(code)`; a complete server error leaves
the session usable. Existing limits, deadlines, cancellation and byte-token
parsing apply to the new APIs too. Neither method sends credentials or LOGIN
unless the caller configured credentials or explicitly requests LOGIN separately.

The read-only example exposes the new methods:

```sh
# Use only an authorized server. Explicit verified TLS is shown here.
moon run examples/query --target native -- ups.example.invalid 3493 --tls --json --get-values demo ups.status
moon run examples/query --target native -- ups.example.invalid 3493 --tls --json --get-reply TYPE demo ups.model
```

`--get-reply` consumes all remaining arguments, so place `--json` and transport
options before it. Its JSON is the full token array; `--get-values` returns
`{"ups":"demo","name":"ups.status","values":[...]}`. This example format is
additional to the official CLI interfaces. When a read fails, the query example
writes the diagnostic to stderr and exits with a nonzero status. An empty scalar
value from a successful read is still returned on stdout. For `--get` and
`--get-utf8`, stderr identifies `DATA-STALE`, `DRIVER-NOT-CONNECTED`, `UNKNOWN-UPS`
and `VAR-NOT-SUPPORTED` by their protocol codes. The `PORT` argument must be
an integer from 1 to 65535. A port error is reported before connecting.
The default still tries unverified
TLS and permits plaintext on STARTTLS refusal; use explicit verification as above.

## 中文

新增 `Client`/`Session` 的 `get(query)` 与 `get_var_values(ups, name)`。
前者返回经回显校验的完整 token 回复，含服务端原始大小写的前缀；后者返回单变量的
全部值，保留顺序、空串、重复和数值字符串。原 `get_var` 仍取首值且缺值报错，TYPE
仍保留全部标记。通用查询不含 GET 动词、不得为空；控制字符仍拒绝。无回显前缀的
tracking 回复继续使用专用 API。Client 自动新建并立即关闭连接，Session 显式复用。
此处立即关闭指完整回复后；已建立查询中的不完整回复失败会先尝试不等回复的 LOGOUT，再关闭。

上方示例增加 `--get-values` 和 `--get-reply`；后者消耗余下参数，必须放在最后。
JSON 为本项目示例输出，不是官方 CLI 格式。默认传输仍会尝试不验证证书的 TLS、
拒绝 STARTTLS 时允许明文；需验证时显式使用 `--tls` 或 `--ca`。

For a sensor that only some UPS models support, use `get_optional_var(ups, name)`
on a `Client` or an open `Session`. It sends one `GET VAR`. For example,
`session.get_optional_var("demo", "battery.runtime")` returns `None` on
`VAR-NOT-SUPPORTED` or `Some(value)` on success. An empty value remains
`Some("")`, and errors such as `DATA-STALE` and `UNKNOWN-UPS` propagate.
该方法仅在服务端明确报告变量不受支持时返回 `None`，保留空串、原始数字文本和 UTF-8。

To display the UPS-reported remaining battery time, pass its raw seconds to
`@moonnut.format_battery_runtime`. For example,
`session.get_optional_var("demo", "battery.runtime").bind(@moonnut.format_battery_runtime)`
returns `Some("25:01:01")` for `90061` seconds. The formatter drops fractional
seconds and returns `None` for empty, negative, malformed or out-of-range values.
Keep the original reading when your application needs its exact spelling.

For temperature charts, each `Variable` from `session.list_vars_utf8(ups)` or
`parse_upsc_snapshot(text)` provides `row.temperature_celsius()`. It returns a
finite number for `ups.temperature`, `battery.temperature`, `ambient.temperature`
and `ambient.N.temperature`. For a row containing `-02.50`, the result is
`Some(-2.5)` and `row.value` retains the original text. Thresholds, humidity
and unreadable values return `None`. NUT uses both `ambient` and `ambient.0`
for the default external sensor. The variable name identifies the reported row.

For relative humidity, `row.relative_humidity_percent()` reads `ambient.humidity`
and `ambient.N.humidity`. For example, `ambient.2.humidity: 041.50` yields
`Some(41.5)` percent RH. Keep `row.name` and `row.value` for the probe identity
and original precision. Limits, historical minima and maxima, and status text
yield `None`.

Use `row.battery_voltage_reading()` on a live or saved variable to read battery
pack voltage. For example, `battery.voltage: 24.84` yields `MeasuredVolts(24.84)`
and `battery.voltage.nominal: 024` yields `NominalVolts(24.0)`. Keep `row.value`
to reproduce the reported precision or leading zeroes. Cell extrema and pack
thresholds yield `None`.

To read battery charge, match `row.battery_charge_reading()` on a live or
saved row. `battery.charge` gives `ReportedPercent(value)`, and
`battery.charge.approx` gives `Approximation(text)`, preserving values such as
`<85` or `> 75%` verbatim. Low, warning and restart configuration rows have
separate threshold variants. Use `row.value` for the original numeric spelling
and the `LB` token in `ups.status` for the device's low-battery indication.

For the two aggregate AC input measurements in the default NUT log, call
`row.input_line_reading()`. `input.voltage` yields `Volts(value)` and
`input.frequency` yields `Hertz(value)`. Ratings, thresholds and unavailable
values yield `None`. The same method accepts mains, bypass and service-bypass
readings, including the six NUT line-to-line and line-to-neutral voltage pairs.
For example, `input.bypass.L1-L2.voltage` identifies a different feed from
`input.L1-L2.voltage`. Keep `row.name` with the value and unit when recording
either. `row.value` retains the device’s decimal spelling.

Use `row.load_percent()` for the percent of capacity reported by `ups.load`,
`input.load` or the three ePDU inputs `input.L1.load` through `input.L3.load`.
For example, `ups.load: 023.4` yields `Some(23.4)`. A reported value above
100 is preserved. Keep `row.name` and `row.value` to identify the source and
its original precision. `ups.load.high` is a configuration threshold.
The overload indication is the `OVER` token in `ups.status`.

Pass the rows from `session.list_vars_utf8(ups)` or
`parse_upsc_snapshot(text)` to `outlet_snapshots(rows)` for an ordered list
of individual outlets. Each entry has its variable index and optional
`id`, `name`, `description` and `status` strings. NUT's ePDU fixture reports
ID `2` for both `outlet.2` and `outlet.4`; their entries remain separate.
Only a reported identity or status row creates an entry. A missing or repeated
field gives `None`; an explicit empty value gives `Some("")`.

For a power meter, call `row.power_reading()` on the same live or saved variable
rows. Match `Watts(value)` for real power and `VoltAmperes(value)` for apparent
power. NUT's ePDU sample reports both `outlet.4.realpower: 28.00` and
`outlet.4.power: 46.00`. Each result describes its own row. Use `row.name` to
identify an individual outlet, input or output phase, and `row.value` to retain
the original precision. Nominal ratings, load percentages, power factors and
unavailable values return `None`.

For a single localized value, use `client.get_var_utf8(ups, name)` or
`session.get_var_utf8(ups, name)`. The query example accepts
`--get-utf8 UPS VARIABLE --json`. The value retains UTF-8 text and decodes NUT
escapes for a literal hash, double quote or backslash in the same reply.
