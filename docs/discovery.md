# Read-only capability discovery / 只读能力发现

[English README](../README.mbt.md) · [中文 README](../README.zh-CN.md)

## English

These examples use the development version of MoonNUT. The discovery calls
read the capabilities a server advertises. They require no variable writes or
command execution.

| Client method | Request | Result |
| --- | --- | --- |
| `list_rw(ups)` | `LIST RW` | `Array[Variable]`: variable name and current string value |
| `list_rw_utf8(ups)` | `LIST RW` | Ordered names and current values, preserving UTF-8 text |
| `list_enum(ups, name)` | `LIST ENUM` | Allowed string values in server order |
| `list_enum_utf8(ups, name)` | `LIST ENUM` | UTF-8 choices in server order, including empty strings |
| `list_range(ups, name)` | `LIST RANGE` | `Array[VariableRange]`: string `min` and `max` for every interval |
| `list_commands(ups)` | `LIST CMD` | Command names in server order, without executing them |
| `get_command_description(ups, command)` | `GET CMDDESC` | Server-provided command description |

Use `get_var_type` to inspect `ENUM`/`RANGE` flags before requesting options.
`get_var` or `list_rw` supplies the current value; ENUM rows do not mark a selected
option. For localized choices, compare the values from `--enum-utf8 UPS VARIABLE --json`
with the current value from `--rw-utf8 UPS --json`. Range endpoints remain strings, including decimals, signs and leading
zeroes. Multiple intervals are retained separately: `90..100` and `102..105`
do not permit `101`. The client does not merge intervals, sort, coerce numbers,
validate an intended write, or infer safety/authorization from metadata.

Every list validates its exact BEGIN/END identity and its command-specific rows:
`RW ups variable value`, `ENUM ups variable value`, `RANGE ups variable min max`,
and `CMD ups command`. Empty lists are valid; unknown UPS/variable/command,
`NOT-ENUM`, `NOT-RANGE` and access errors, if sent, are propagated. NUT 2.8.4
returns an empty ENUM/RANGE list for an existing variable without those metadata. A list is returned only after the matching END line.
Descriptions may be localized or `Description unavailable`; use command names as identifiers.
Each call uses the NUT CLI TRYSSL default, fresh connection, timeouts, row,
line and byte limits as existing reads. Multiple calls are not an atomic snapshot.

### Read the options for one variable

Use `client.get_variable_options(ups, name)` or the same method on a persistent
`Session`. The returned `VariableOptions` contains the current UTF-8 `value`,
original `types`, ordered `enum_values` and separate `ranges` with string
endpoints. The call reads TYPE and VAR on one connection, then reads the ENUM
or RANGE list only when advertised. An empty advertised list is distinguishable
by its type flag. A failed read raises an error. Values can change between
the individual requests.

The query example prints this record as JSON with `--options UPS VARIABLE`.

### Read all advertised variable options in server order

`client.for_each_rw_variable(ups, visit)` opens one connection. The same method
on a `Session` reuses its connection. It finishes `LIST RW`, then reads each
variable's current value and options in the listed order. The callback receives
the name and one complete `VariableOptions` at a time. A later failure stops
the visit and leaves the already delivered records available.

Use `--rw-options-jsonl UPS` with the query example to print one JSON object
per line. An empty list prints no lines and exits successfully. Check the exit
status to distinguish a complete listing from a partial one. Run the public
`python3 scripts/check_readonly.py` workflow to exercise ordered output, an empty
catalog and a later unavailable variable against synthetic loopback replies.

### Check the query example on loopback

```sh
moon build --frozen --target native examples/query
python3 scripts/cli_json_smoke.py
```

For a separate build directory, pass its query executable to the smoke test with
`--binary PATH`. The standard Linux read-only workflow runs the same test.

### Example

Only query a server you are authorized to access. These flags only read metadata,
even when a listed command is named `load.off`.

```sh
moon run examples/query --target native -- ups.example.invalid 3493 --rw demo --json
moon run examples/query --target native -- ups.example.invalid 3493 --enum demo ups.beeper.status --json
moon run examples/query --target native -- ups.example.invalid 3493 --range demo input.transfer.low --json
moon run examples/query --target native -- ups.example.invalid 3493 --commands demo --json
moon run examples/query --target native -- ups.example.invalid 3493 --cmd-desc demo load.off --json
```

Illustrative range result, not a real UPS reading:

```json
{"ups":"demo","name":"input.transfer.low","ranges":[{"min":"90","max":"100"},{"min":"102","max":"105"}]}
```

Use `--rw-utf8 demo --json` to retain localized values such as `机房 A`.
It uses the same single read as the C-compatible `--rw`. Both emit an array of `{name,value}` objects; `--enum` emits
`{ups,name,values}`; `--commands` emits an array of names; `--cmd-desc` emits
`{ups,command,description}`. Check for a zero exit status before parsing stdout.
Use the documented read-only `upsrw -l` and `upscmd -l` modes for comparison,
never `upsrw -s` or an `upscmd` command argument.

## 中文

以下示例使用 MoonNUT 开发版本。能力发现接口只读取服务端公开的元数据，
无需写入变量或执行设备命令。

- `list_rw(ups)` 返回变量名及当前字符串值。
- `list_rw_utf8(ups)` 保留 UTF-8 当前值。命令行用 `--rw-utf8 demo --json` 进行同一次只读查询。
- `list_enum(ups, name)` 按服务端顺序返回候选字符串，不标注当前选中项。
- `list_enum_utf8(ups, name)` 保留本地化的选项。用 `--enum-utf8 UPS VARIABLE --json` 读取后，可与 `--rw-utf8 UPS --json` 返回的当前值比较。
- `list_range(ups, name)` 返回全部 `VariableRange`，每项含字符串 `min`、`max`。
- `list_commands(ups)` 只列出命令名称，不执行命令。
- `get_command_description(ups, command)` 只读取命令描述。

可先通过 `get_var_type` 查看 `ENUM`/`RANGE` 标记，再读取候选值或范围；当前值应另用
`get_var` 或 `list_rw` 获取。范围保留符号、小数、前导零及各个独立区间，不能把
`90..100` 与 `102..105` 合并为 `90..105`，否则会错误地接受 `101`。库不进行数值
转换、排序、合并或写入验证，也不从这些信息推导操作安全性与授权。

列表按各命令的确切行格式与请求标识校验，包括 BEGIN/END。RW 为变量+值、ENUM 为
单候选值、RANGE 为两个端点、CMD 为单命令名。空列表有效；未知 UPS/变量/命令、
`NOT-ENUM`、`NOT-RANGE` 和访问错误若由服务端返回则原样传播；NUT 2.8.4 对已知但无相应元信息的变量返回空 ENUM/RANGE 列表。收到匹配 END 前不返回部分
结果。描述可能是本地化文字或 `Description unavailable`，应使用命令名作为标识。
每次查询沿用官方 TRYSSL 默认、独立连接、连接/读取超时、行数/行长/总字节限制；多次读取不是
原子快照。即使命令叫 `load.off`，上方示例也只读其名称和描述。

上方五条命令均支持 JSON。`--rw` 返回 `{name,value}` 对象数组；`--enum` 返回
`{ups,name,values}`；`--range` 返回上方示例结构；`--commands` 返回名称数组；
`--cmd-desc` 返回 `{ups,command,description}`。应先检查退出码为零，再解析 stdout。
官方客户端对照只使用 `upsrw -l`、`upscmd -l`，不使用写入或执行参数。
