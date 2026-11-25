# Descriptions, types and status / 描述、类型与状态

[English README](../README.mbt.md) · [中文 README](../README.zh-CN.md)

## English

These additions are in the current checkout, not the published Mooncakes 0.1.0.
They reuse the existing connection, TLS, timeout and response limits. They add
no writes, background polling, hardware control or automatic shutdown policy.

### Inventory the variables on one UPS

`moon run --frozen --target native examples/query -- HOST PORT --tls --inventory UPS`
prints one JSON object keyed by variable name. Each entry has the ordered
`values` array, its `description` and the `types` flags. Inventory values use
`get_all_var_values_utf8`, which decodes NUT escapes while preserving UTF-8
text, empty strings and numeric spelling. Descriptions use
`get_var_description_utf8` to preserve localized text and literal characters
such as `#` in quoted NUT replies. On one connection the
example reads `LIST VAR`, then `GET DESC` and `GET TYPE` for each name. A failed list or metadata read exits with status 1 and leaves stdout empty.
To inventory specific variables, put their names immediately after the UPS:

```sh
moon run --frozen --target native examples/query -- HOST PORT --tls --inventory demo ups.status battery.charge
```

The example reads `LIST VAR` once and requests metadata only for the distinct
selected names. Names match without regard to ASCII case. For example,
`input.l1-n.voltage` selects the reported key `input.L1-N.voltage`; the JSON
and metadata requests keep the server's spelling. An exact spelling takes
precedence if a server lists two names that differ only by case. An
ambiguous selection or a requested name absent from the list exits with status 1 and
empty stdout before any metadata requests. A listed empty value remains `[""]`.
The diagnostic identifies the UPS for `LIST VAR` or the variable for `GET DESC`
and `GET TYPE`, and includes the error code when the server supplies one. 中文：`--inventory` 一次盘点一台 UPS 的变量值、描述和类型。UPS 名后可以列出要盘点的变量。变量名匹配忽略 ASCII 大小写，JSON 键保留服务端清单中的拼写。

### Read metadata

| Client method | Protocol | Result |
| --- | --- | --- |
| `get_ups_description(ups)` | `GET UPSDESC` | Configured UPS description (NUT C byte filtering) |
| `get_ups_description_utf8(ups)` | `GET UPSDESC` | UTF-8 description for a known UPS, including escaped punctuation |
| `get_var_description(ups, name)` | `GET DESC` | Variable description from the server |
| `get_var_type(ups, name)` | `GET TYPE` | All type tokens in server order |

[Generic GET and variable value arrays](get-values.md) expose the complete parsed
reply or all values, while these description methods keep their scalar results.

The C-compatible description readers filter non-ASCII bytes with diagnostics.
`get_ups_description_utf8` reads a single device on a `Client` or `Session`.
It preserves empty descriptions and the literal `Unavailable` response. Use the
UPS name as the stable identifier. Type tokens may include `RW`,
`ENUM`, `STRING:n` (maximum length), `RANGE`, `NUMBER`, and future extensions.
For example, `RW STRING:32` becomes `["RW", "STRING:32"]`, not one enum value.
An empty list is valid: the NUT protocol defines an omitted type as numeric.
Unknown tokens are retained. The library does not infer a number, parse a range,
fetch enum choices or validate a value from these flags. `get_var` values remain
strings. `RW` describes the server variable, not this client's capabilities or
the caller's authorization. No write method is added.
See [capability discovery](discovery.md) for explicit ENUM/RANGE and command reads.

GET arguments use libupsclient's space-only outer quoting and parseconf escapes.
Scalar description/value readers use the first value after the echoed prefix,
allowing additional fields; TYPE returns every value token. Missing scalar values
remain errors. The [GET batch record](query-cli.md) distinguishes native metadata
regressions from direct official GET VAR comparisons.

```sh
# Only use a server you are authorized to query. Use --tls to require verified TLS.
moon run examples/query --target native -- ups.example.invalid 3493 --ups-desc demo --json
moon run examples/query --target native -- ups.example.invalid 3493 --desc demo ups.model --json
moon run examples/query --target native -- ups.example.invalid 3493 --type demo ups.model --json
```

`--ups-desc` reads one named UPS without listing other devices. Both its text
and JSON output preserve the UTF-8 label and decode NUT escapes such as `\#`.
`--desc` does the same for one variable using a single `GET DESC` request.

The type query has this JSON shape (illustrative values):

```json
{"ups":"demo","name":"ups.model","types":["RW","STRING:32"]}
```

### Interpret status without collapsing flags

```sh
# Offline examples; these do not contact a server or real equipment.
moon run examples/status --target native
moon run examples/status --target native -- "OB LB"
moon run examples/status --target native -- "OL FUTURE"
```

For a migration from NUT, save the successful standard output of a single
`upsc UPS` variable listing. The same interpreter can read the saved file locally. The repository includes a
synthetic online reading in `samples/ups.txt` for the commands below.

```sh
moon run examples/status --target native -- --snapshot "samples/ups.txt"
moon run examples/status --target native -- --snapshot - < "samples/ups.txt"
```

Use `-` to read one complete listing from standard input through EOF, or `./-`
for a file named `-`. The example reads the single `ups.status: ` row, preserves its value and
unknown flags, and reports an error if the row is missing or repeated.
The `alarm` line follows the exact `ALARM` status token. A single
`ups.alarm` row supplies the device's opaque text, including punctuation
and brackets. For example, a snapshot can show `alarm=true` with
`ups.alarm=OVERHEAT [EEPROM Error]`. A recorded empty string prints
`ups.alarm=`; a missing or repeated row leaves the detail out. A device
that retains text after clearing the flag shows `alarm=false` alongside
that text. A unique, nonempty `ups.beeper.status` row shows the reported audible
alarm setting. A UPS can report `alarm=true` and `ups.beeper.status=muted` together.

In a complete listing, one valid `battery.runtime` row also produces a
`battery_runtime=HH:MM:SS` line. For example, `90061` seconds displays as
`25:01:01`. Missing, repeated and unreadable estimates leave that line out.
The same snapshot displays reported UPS, battery and ambient temperatures in
listing order, including indexed probes such as `ambient.2.temperature=018.125 °C`.
Each reading keeps its original variable name and precision. A repeated name,
non-numeric reading or threshold row adds no temperature line.

Relative humidity appears in percent RH under the reported probe name, for
example `ambient.2.humidity=041.50 %RH`. If the device lists both
`ambient.humidity` and `ambient.0.humidity` for its default probe, both names
are preserved. A repeated or unreadable row for one probe leaves the others
available. Limits and historical extrema supply no current reading.

The listing can also carry a name and reported presence for each probe, for
example `ambient.2.name=Inlet A` and `ambient.3.present=no`. The example
prints each unique, nonempty field as reported, even when the probe has no
measurement. SDK code can use `row.is_ambient_field("present")` to select
these rows and retain `row.name` and `row.value`, including an explicit
`unknown`. A humidity reading of zero is an independent measurement.

Measured power keeps its reported source, raw value and unit. For example, a
single outlet can report `outlet.4.realpower=28.00 W` and `outlet.4.power=46.00 VA`.
UPS totals, outlet totals and phase readings appear separately in listing order.
NUT names both `outlet` and `outlet.0` for the total across outlets. A snapshot
that reports both retains both names.
A snapshot containing only ratings or percentages yields no measured power line.

For individual outlets the example groups `id`, `name`, `desc` and `status`
by the index in the NUT variable name, in first-seen outlet order. In NUT's
ePDU listing, both `outlet.2.id` and `outlet.4.id` are `2`; each keeps its own
description and state. The example prints the reported state even when the
meter reads zero watts. `outlet.count` and whole-device `outlet.0` rows
do not add individual outlets.

The example prints the current reported by each outlet meter in amperes. In
NUT’s ePDU example, `outlet.4.current=0.19 A` is the present measurement and
`outlet.4.current.maximum` records the historical peak. SDK consumers can use
`row.outlet_current_amperes()` and keep `row.name` to identify the meter.

Load readings keep the device's spelling and source, for example
`ups.load=023.4 %` and `input.L2.load=0.00 %`. A device can report
more than 100 percent. An ePDU may expose the same sensor as both
`input.load` and `input.L1.load`; read each by name. The example uses only
reported load variables. The overload indication is the `OVER` status token.

A snapshot with `input.voltage: 0230.50` and `input.frequency: 050.00`
displays `input.voltage=0230.50 V` and `input.frequency=050.00 Hz`.
Line-to-line and line-to-neutral voltages retain the phase pair and feed, for
example `input.bypass.L1-L2.voltage=398.3 V`. Input frequency applies to the
whole feed. Each reading appears independently when the listing contains
one numeric value for its name. A nominal rating or threshold supplies no
current measurement.

The output frequency appears under the reporting feed, for example
`output.frequency=49.0 Hz` or `output.inverter.frequency=059.90 Hz`.
SDK callers can read the numeric Hz value with `row.output_frequency_hz()`.
A device reporting only its input frequency or output rating supplies no
measured output frequency.

Measured output voltage keeps its feed and phase pair, for example
`output.inverter.L1-N.voltage=0120.00 V`. Use `row.output_voltage_volts()`
for the numeric value and `row.name` for its source. A nominal output
voltage on its own supplies no measured value.

If reported, `input.source` identifies the **current input** and
`input.transfer.reason` gives the device's reason for its **last transfer to
battery**. The latter can still be present after mains power returns.
The example prints each unique, nonempty value under its NUT name, keeping
source identifiers such as `02` and vendor reason text verbatim. A preferred
source or voltage threshold alone supplies neither reading.

`battery.status` carries the health text supplied by the device. The status example
prints a unique, nonempty value verbatim, including device-specific reports such as
`94%`. The separate `battery.charge` field gives the state of charge.

For battery service history, the snapshot displays `battery.date` for installation
or the last replacement, `battery.date.maintenance` for the next replacement or
maintenance, and `battery.mfr.date` for manufacture. It preserves the text of
each unique, nonempty field, including the device's date format.

`battery.packs` is the device's count of internal packs. The external count
(`battery.packs.external`) and faulty count (`battery.packs.bad`) appear when
reported. An explicit `battery.packs.bad=0` records zero reported faulty
packs. If that field is absent, its count is unknown.

The last reported self-test result and date appear independently, for example
`ups.test.result=Bad battery pack` and `ups.test.date=07/17/12`. The example
preserves the device's text for each unique, nonempty field. A listing with
only `ups.test.interval` supplies the test interval and leaves both fields absent.

The status example displays measured and nominal battery pack voltage under
their original names. A listing can report `battery.voltage=24.84 V` and
`battery.voltage.nominal=024 V`. If the device reports only the nominal
voltage, only that line appears. Cell-level extrema and pack thresholds
supply neither reading.

A snapshot may report both `battery.charge=019.50 %` and
`battery.charge.approx=<85`. The estimate keeps the device's original text,
including any inequality or percent sign. The separate `battery.charge.low`,
`battery.charge.warning` and `battery.charge.restart` lines label configured
percentages. A threshold-only listing displays just its reported thresholds
alongside the usual status fields. `low_battery=true` requires an explicit
`LB` token in `ups.status`.

A snapshot with `battery.charger.status` uses that reported state for `charging`.
`charging` yields `true`, while `discharging`, `floating` and `resting` yield
`false`. A single nonempty value is also printed under its original name.
An unfamiliar, empty or repeated charger value yields `charging=unknown`.
If the variable is absent, the example uses the historical `CHRG` flag.

MoonBit monitoring rules can pass the saved text to
`@moonnut.status_from_upsc_snapshot(text)`, the same pure function used by the
example. It returns `None` for a missing or repeated row and `Some("")` for an
explicitly empty value. Use `@moonnut.str_contains_token(raw, "LB")` to check a
whole flag. [Offline notification example](upsmon.md#offline-notification-example)

`OL CHRG` means the online and charging flags are present together. `OB LB` means
on-battery and low-battery flags are present together. The example splits the
space-separated value, tests exact case-sensitive tokens and keeps the raw value
and unknown tokens. `NOL` must not accidentally match `OL`. It demonstrates a selection of common flags. Empty, unknown, contradictory or
stale data must not be treated as healthy power, and absence of `LB` does not
prove battery health. Production monitoring must handle query failure, freshness,
other status flags and `ups.alarm` separately. Never base a power-control policy
on this illustrative example alone.

### Run one rule on live and saved samples

`session.list_vars_utf8(ups)` and `@moonnut.parse_upsc_snapshot(text)` both return
`Array[Variable]`. The parser keeps row order, duplicate names, empty values
and the text after the first `: ` separator. Live reads retain UTF-8 alarm text;
the C-compatible `list_vars(ups)` filters non-ASCII bytes. The query example’s
`--vars-utf8 UPS --json` prints one complete ordered array of `{name,value}`
rows, retaining empty strings, localized text and numeric spelling from a single
`LIST VAR`. Without `--json`, it prints tab-separated names and values. A saved UTF-8 file
may start with a byte order mark. Save stdout from one successful
`upsc UPS` invocation per file. Use the single-status helper above when only
`ups.status` matters.

Read the same ordered rows from a saved file, without a server address:

```sh
moon run --frozen --target native examples/query -- --snapshot samples/ups.txt --json
```

To read one variable as with `upsc UPS VARIABLE`, append its name after the file:

```sh
moon run --frozen --target native examples/query -- --snapshot samples/ups.txt battery.voltage
```

With the supplied sample this prints `026.40` and a newline. Add `--json` for one `{name,value}`
object. Names match without regard to ASCII case. A missing or repeated match
exits with status 1 and empty stdout. A recorded empty value prints a blank line.

Use `--snapshot -` to read standard input through EOF, for example
`moon run --frozen --target native examples/query -- --snapshot - --json < samples/ups.txt`.
Use `./-` for a file named `-` in the current directory.
The query accepts UTF-8 and BOM-marked UTF-16 (little or big endian) from
either source. The status example and saved power-event replay use the same
decoder, so consecutive sample files may use different encodings. Windows PowerShell 5.1 uses UTF-16LE for `Out-File` by default.
[PowerShell encoding reference](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_character_encoding?view=powershell-5.1)

SDK callers can pass `decode_upsc_snapshot(bytes)` to `parse_upsc_snapshot`.
The decoder uses UTF-8 when no byte order mark identifies UTF-16.
An empty listing produces `[]`. A read or parse failure exits with status 1
and leaves stdout empty. Omit `--json` for tab-separated output.

To feed a saved JSON array from the query back into these examples,
see [Replay a saved query export](pipeline-values.md#replay-a-saved-query-export).

The [power events example](../examples/power_events/main.mbt) prints changes
in line power, low battery, bypass operation, overload and alarm text. For example,
changing `ups.alarm` during a continuing `ALARM` produces a new message.
If the first alarm has no detail row, it prints `ALARM n/a`. A later empty
detail stays silent until text has actually been reported and changes.
It uses one evaluator for both inputs. These example rules cover the uppercase
flags `OL`, `OB`, `LB`, `BYPASS`, `OVER`, `ALARM`, `TRIM` and `BOOST`. An explicit `OVER` produces one
`OVER` event. The first subsequent valid status without that token produces
one `NOTOVER`. A load percentage crossing its threshold does not emit an event.

When several changes share a sample, cleared states appear first. For example,
returning from `OB OVER ALARM` to `OL` emits `NOTALARM`, `NOTOVER`, then
`ONLINE`. New events follow the device's status word order: `OL OVER ALARM`
announces overload before the alarm detail.

A device reporting `OL BYPASS` emits `BYPASS` once. Its next valid status
without that flag emits `NOTBYPASS`. Repeated statuses and unavailable samples
leave the last reported mode in place. A bypass input voltage alone says
nothing about whether the load is on bypass.

`BOOST` and `TRIM` report when a UPS raises or lowers incoming voltage. For
example, `OL BOOST` followed by `OL TRIM` emits `NOTBOOST` then `TRIM` on the
second sample. Repeated states stay silent. Voltage readings alone do not emit
regulation events.

From the source root, replay the supplied readings in order. Reuse the low-battery
file for an unchanged poll and the online file for recovery.

```sh
moon run --frozen --target native examples/power_events -- --snapshots \
  samples/ups.txt samples/on-battery.txt samples/low-battery.txt \
  samples/low-battery.txt samples/ups.txt
```

The five polls print `ONBATT`, `LOWBATT` and `ONLINE`, one event per line.

To use the current candidate ZIP in an independent native application, put the
ZIP in an empty directory and run the following there.

```sh
mkdir sdk app
python3 -m zipfile -e pangbit-moonnut-0.2.0.zip sdk
cp sdk/examples/power_events/main.mbt sdk/examples/power_events/moon.pkg app/
cat > app/moon.mod <<'EOF'
name = "local/power-events"
version = "0.1.0"
preferred_target = "native"
import {
  "pangbit/moonnut@0.2.0",
  "moonbitlang/async@0.22.4",
}
EOF
moon work init sdk app
cd app
printf 'ups.status: OL CHRG\n' > online.txt
printf 'ups.status: OB\n' > battery.txt
printf 'ups.status: OB LB\n' > low.txt
moon run --target native . -- --snapshots online.txt battery.txt low.txt low.txt online.txt
```

Expected output, one event per line, is `ONBATT`, `LOWBATT`, `ONLINE`.
To take five samples from a running read-only fixture, use
`moon run --target native . -- --live HOST:PORT UPS 5` with its host, port
and UPS name. All five listings use one connection.
If upsd reports `DATA-STALE` or `DRIVER-NOT-CONNECTED`, the example writes the
sample number and error code to stderr and continues with the next requested
listing. The next valid reading is compared with the last valid reading. Any
skipped sample makes the final exit status 1, even after recovery.

### Compare two saved readings

To find changes in two complete `upsc UPS` listings from the same UPS, use the
offline comparison with a native build of `examples/query`:

```sh
python3 scripts/compare_upsc_snapshots.py samples/ups.txt samples/on-battery.txt
```

The sample reports the change in charge from `95` to `60` and in status from
`OL CHRG` to `OB DISCHRG`. The two decimal voltage readings are omitted.
Use `--query PATH` for a separately built native executable. It parses both
files through `--snapshot`. The files themselves carry no service address.

Like NUT 2.8.4's [nut-dumpdiff](https://github.com/networkupstools/nut/blob/v2.8.4/tools/nut-dumpdiff.sh),
the report filters unsigned integer or decimal readings on names ending in
`power`, `load`, `voltage`, `current`, `frequency`, `temperature` or `humidity`.
Other rows remain eligible, including missing and newly reported status fields.
It ignores row order and differences in the amount of horizontal whitespace.
Each `-` line comes from the earlier capture and each `+` line from the later
capture. Exit status is 0 for reported changes, 1 for no reportable change,
and 2 for an input or executable error. Both captures must contain variable
rows. An empty capture produces a diagnostic and no change report.

Add `--show-measurement-gaps` to see when one of those fields gains or loses a
numeric reading. For example, if `battery.voltage` disappears while
`battery.voltage.nominal` stays present, the report includes the last measured
voltage. An empty value prints its variable name with a blank value, and a
literal such as `unavailable` prints as received. In this mode, drift between
two numeric readings of the same field stays quiet, including signed decimal
temperatures that cross zero.

### Replay interleaved snapshots from several UPSes

From this source checkout, pass a stable UPS label before each file. If two
services use the same UPS name, include the service in the label. The example
reads the pairs in order and tracks each label's transitions independently.

```sh
printf 'ups.status: OL\n' > online.txt
printf 'ups.status: OB\n' > on-battery.txt
moon run --frozen --target native examples/power_events -- --named-snapshots \
  alpha online.txt beta online.txt alpha on-battery.txt beta on-battery.txt \
  alpha on-battery.txt beta on-battery.txt alpha online.txt
```

Each output line names the UPS that changed. Both repeated battery frames are silent.
If the sample that emits `ONBATT` has exactly one nonempty
`input.transfer.reason`, its JSON object also includes that NUT field verbatim.
A later reason change during the same battery interval produces no extra event.
A line-power recovery carries only the UPS name and `ONLINE`. A named alarm
event includes `ups.alarm` whenever that sample contains the detail row, even
if the value is empty or the literal `n/a`. A missing row leaves the field out.
`NOTALARM` also omits the detail.

A named regulation event includes `input.voltage` when that sample has one
numeric reading under that exact name. Both events from a direct `BOOST` to
`TRIM` switch carry the new sample’s reading, including its original precision.

```jsonl
{"ups":"alpha","event":"ONBATT"}
{"ups":"beta","event":"ONBATT"}
{"ups":"alpha","event":"ONLINE"}
```

## 中文

这些新增功能属于当前检出源码，尚未包含在 Mooncakes 0.1.0 中。它们复用现有连接、
TLS、超时与响应限制，不增加写操作、后台轮询、硬件控制或自动关机策略。

### 读取元信息

| Client 方法 | 协议 | 返回值 |
| --- | --- | --- |
| `get_ups_description(ups)` | `GET UPSDESC` | UPS 配置中的描述，沿用 NUT C 的字节过滤 |
| `get_ups_description_utf8(ups)` | `GET UPSDESC` | 读取指定 UPS 的 UTF-8 描述，保留转义标点 |
| `get_var_description(ups, name)` | `GET DESC` | 服务端提供的变量描述 |
| `get_var_type(ups, name)` | `GET TYPE` | 保留顺序的全部类型标记 |

[通用 GET 与变量多值](get-values.md)可读取完整 token 回复或单变量全部值；本表描述接口继续返回首值。

C 兼容接口按 NUT 规则过滤非 ASCII 字节并输出诊断。`get_ups_description_utf8` 保留空描述和 `Unavailable` 原文。应使用 UPS 名字作为稳定标识符。
类型可含 `RW`、`ENUM`、`STRING:n`（最大长度）、`RANGE`、`NUMBER` 及未来扩展。
例如 `RW STRING:32` 返回 `["RW", "STRING:32"]`，而不是一个枚举值。空数组合法：
NUT 协议规定省略类型时默认为数值。未知标记原样保留，不据此自动转换数值、解析范围、
获取枚举候选项或校验值；`get_var` 始终返回字符串。`RW` 只是服务端变量的元信息，
不代表本客户端可写，也不代表调用者获得写入授权。没有新增写接口。
显式读取 ENUM/RANGE 及命令的接口见[只读能力发现](discovery.md#中文)。

GET 参数按 libupsclient 规则仅在含空格时加外层引号，并保留 parseconf 转义。
描述/单值读取取回显前缀后的首个值，允许附加字段；TYPE 返回全部值标记，标量缺值仍报错。
读取接口见[查询 CLI](query-cli.md)。

`--ups-desc` 直接读取指定 UPS 的描述。文本和 JSON 输出都保留中文，并将 `\#` 等转义还原为原字符。
`--desc` 同样保留变量描述的原文，只发送一次 `GET DESC`。

上方三条查询命令分别演示 UPS 描述、变量描述、变量类型及 JSON 输出，可加 `--tls` 强制验证 TLS，
仅可针对已授权的服务器执行。类型 JSON 含 `ups`、`name`、`types` 字段，示例值
不是任何真实设备的读数。

### 按多个标记解释状态

源码包含三份合成 `upsc` 清单。用 `samples/ups.txt` 查询 `battery.voltage` 可得到 `026.40`；按上面的五帧顺序回放时，重复的低电量采样保持静默。
迁移已有 NUT 采样时，可用 `--snapshot FILE` 读取一次成功执行 `upsc UPS` 后
保存的标准输出。也可用 `--snapshot -` 从管道读取一份清单，读到 EOF。示例按原样读取唯一的 `ups.status: ` 行，包括未知标记。
缺少该行或同一文件中有多条状态行时会报告错误并以 1 退出。
`alarm` 取自完整的 `ALARM` 标记；唯一的 `ups.alarm` 行单独显示设备原文，包括空串。
`ups.beeper.status` 显示设备报告的蜂鸣器状态，例如告警期间可以同时看到 `alarm=true` 和 `ups.beeper.status=muted`。
快照按探头原名显示相对湿度，例如 `ambient.2.humidity=041.50 %RH`。每个探头的 `name` 和 `present` 字段独立显示，即使该探头没有湿度读数。
`battery.status` 保留设备报告的电池健康原文。即使以百分数表示，它也独立于剩余电量 `battery.charge`。
设备报告的电池安装或上次更换日期、下次维护或更换日期、制造日期分别显示，保留各字段的原始日期格式。
`battery.packs`、`battery.packs.external`、`battery.packs.bad` 分别显示设备报告的内置、外接和故障电池包数量。缺少故障数量时该行省略，设备报告为零时显示 `battery.packs.bad=0`。
快照可分别显示设备报告的上次自检结果 `ups.test.result` 和日期 `ups.test.date`，两者均保留原文。
快照独立显示电池组实测电压 `battery.voltage` 和标称电压 `battery.voltage.nominal`，以伏特为单位，保留设备原始精度和前导零。
电量百分比 `battery.charge`、近似原文 `battery.charge.approx` 和配置阈值分别显示。`low_battery` 仅取自 `ups.status` 中的完整 `LB` 标记。
单个插座的 ID、名称、描述和供电状态按变量名中的插座编号分组。两个插座可以报告相同 ID，零瓦也可能是开启状态。
负载百分比按 `ups.load`、`input.load` 或具体输入相位的原名显示，保留设备的小数位。过载指示来自 `ups.status` 的 `OVER` 标记。
`input.voltage` 与 `input.frequency` 分别显示设备的输入电压（V）和频率（Hz），保留原始小数位。
输出频率和电压按设备报告的输出源显示。例如，`output.frequency=59.9 Hz` 和 `output.inverter.L1-N.voltage=0120.00 V` 分别保留频率来源和电压相位。
清单中的 `input.source` 表示当前输入源，`input.transfer.reason` 表示设备报告的上次转电池原因。恢复市电后仍可能看到上次原因。

MoonBit 规则可以直接将文件文本传给 `@moonnut.status_from_upsc_snapshot(text)`。
缺少或重复行返回 `None`，显式空值返回 `Some("")`。可用
`@moonnut.str_contains_token(raw, "LB")` 判断完整标记。[离线通知示例](upsmon.md#offline-notification-example)

### 从实时采样与历史快照运行同一条规则

实时的 `session.list_vars_utf8(ups)` 和离线的 `@moonnut.parse_upsc_snapshot(text)`
都返回 `Array[Variable]`，保留行序、重名变量、空值及值中的冒号和空格。
查询示例的 `--snapshot FILE --json` 可直接把本地快照转换为相同的有序变量列表。`--snapshot -` 从标准输入读取到 EOF。查询可读取 UTF-8 和带 BOM 的 UTF-16（小端或大端）。
使用上方[独立应用示例](#run-one-rule-on-live-and-saved-samples)可从本地候选包编译。
`--snapshot FILE battery.voltage` 只打印该变量的原值，加 `--json` 返回单个 `{name,value}`。变量名忽略 ASCII 大小写。缺失或重名时以 1 退出，标准输出为空；已记录的空值输出一个空行。
状态示例和通知回放也支持 UTF-8 和带 BOM 的 UTF-16，各次采样可使用不同编码。使用 `--snapshots` 时，每个文件应为同一台 UPS 一次成功运行 `upsc UPS` 的标准输出。
实时 `--live` 遇到 `DATA-STALE` 或 `DRIVER-NOT-CONNECTED` 会在 stderr 记录采样序号和错误码，同一连接继续读取。下一次有效读数与上一次有效读数比较；只要有缺数，最终退出码为 1。
同一帧先报告已清除的状态，再按设备给出的状态词顺序报告新变化。例如 `OB OVER ALARM` 恢复为 `OL` 时依次输出 `NOTALARM`、`NOTOVER`、`ONLINE`。
首次观察到 `BYPASS` 时输出一次 `BYPASS`，下一份有效状态清除该标记时输出一次 `NOTBYPASS`。旁路输入电压独立于这一状态。
`BOOST` 和 `TRIM` 分别表示升压和降压。由升压直接转为降压时依次输出 `NOTBOOST`、`TRIM`；重复采样保持静默。
`OVER` 标记出现时输出一次 `OVER`，下一份有效状态清除此标记时输出一次 `NOTOVER`。
电池样本重复时只通知一次；持续 `ALARM` 期间正文有变化会另发一条。
当前源码示例还支持 `--named-snapshots UPS FILE [UPS FILE ...]`。按采样顺序传入设备名与文件，
每台设备独立去重。两台设备先后转为电池供电时，会分别输出带设备名的 `ONBATT`。
具名升降压事件可携带同一设备、同一帧的实测 `input.voltage`，保留小数位和前导零。
触发 `ONBATT` 的同一份清单如果含唯一且非空的 `input.transfer.reason`，该设备的 JSON 事件也会保留其原文。
具名告警事件若读到 `ups.alarm` 就包含同名 JSON 字段，保留空串和字面值 `n/a`；缺少正文或收到 `NOTALARM` 时省略该字段。
