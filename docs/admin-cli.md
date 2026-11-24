# Management CLIs / 管理 CLI

`cmd/upsrw` and `cmd/upscmd` now provide native MoonBit management programs using
the pinned NUT 2.8.4 CLI behavior as their reference. They do not call or bundle
NUT executables. Their help/version identify **moonnut**. This is an implemented
and testable part of the full-client plan, not a complete drop-in compatibility
claim; the remaining differences below stay in the acceptance matrix.

```sh
moon build --target native
_build/native/debug/build/cmd/upsrw/upsrw.exe -h
_build/native/debug/build/cmd/upscmd/upscmd.exe -h
```

The commands above are offline. Operational syntax requires an authorized endpoint:

```text
upsrw [-l] [-s VAR[=VALUE]] [-u USER] [-p PASSWORD] [-w] [-t SECONDS] [-W SECONDS] ups[@host[:port]]
upscmd [-l] [-u USER] [-p PASSWORD] [-w] [-t SECONDS] [-W SECONDS] ups[@host[:port]] [command [value]]
```

| Behavior | Implemented mapping |
| --- | --- |
| upsrw default / `-l` | Writable variables, descriptions, ordered type handling, STRING/NUMBER/ENUM/RANGE display and SELECTED markers |
| upsrw `-s VAR=VALUE` / `-s VAR` | Quoted/escaped value; missing value is prompted on stdin |
| upscmd `-l` | Ordered command list and descriptions, without submitting credentials |
| upscmd command / optional value | Raw argv text is forwarded like the official CLI; only the first optional value is used |
| `-u` / `-p` | Explicit credentials, or POSIX username/password prompts; no implicit LOGIN |
| `-w` / `-t` | Enable tracking before dispatch, default 10 seconds, poll once per second, preserve terminal result text |
| Terminal tracking `ERR ...` | Print to stderr and exit **0**, matching official CLI behavior; it is not a successful operation |
| Wait deadline / `-t 0` | Print timeout and exit 1; zero still dispatches the operation, then times out without querying its result |
| `-W` / environment | Default connect timeout 10 seconds; valid NUT_DEFAULT_CONNECT_TIMEOUT then -W overrides; zero selects blocking connect |
| Endpoint | Default localhost:3493, explicit host/port and bracket syntax; comprehensive address edge cases remain open |
| Options | Short options, attached values, clusters, `--`, stop parsing at first positional argument; repeated options follow the last applicable value |

Results use stderr; list output and username/value prompts use stdout. Wait time
uses whole wall-clock seconds as in the reference. A timeout after dispatch is an
uncertain outcome; no operation is replayed. A no-wait OK is only upsd acceptance.
The CLI checks the official OK prefix/receipt-length rules, while the typed
Session control methods retain their stricter `CommandReceipt` parsing.

The raw optional command value is intentionally different from the library's
`execute_command(..., parameter=...)`, which represents one quoted protocol
argument. For example, argv `two words` gives upsd extra arguments; NUT 2.8.4
ignores them for INSTCMD. An argv containing literal surrounding quotes makes a
single multiword protocol value, which upsd then forwards without quotes and
NUT dstate rejects by argument count. Neither path is evidence of physical
execution. The isolated fixture records the driver bytes and parsed outcome.

## Single-line protocol support

`Session::request_line(command, read_timeout_ms?)` performs one serialized command
and returns the raw single-line reply, including ERR. It supports the CLI's raw
argument and result mappings without weakening the typed control API. LIST and
STARTTLS are rejected; use typed list methods and configured transport instead.
The existing UTF-8, framing, response limits and cancellation cleanup still apply.
It is not a full replacement for libupsclient's separate send/read or streaming
APIs. Formatted multiline/control-character commands are rejected before sending.

`Client::new(..., connect_timeout_ms=0)` now selects an uncapped connect attempt;
its optional overall timeout still applies if supplied. `request_line` can select
a positive per-read timeout for the CLI tracking loop. DNS, multiple addresses,
write timing and TLS-backend edge cases are not thereby declared equivalent.

### C default connect timeout

`DefaultConnectTimeout` holds a caller-owned copy of the C library's timeout
configuration. `new()` starts at zero seconds and zero microseconds.
`set(Some(text))` parses decimal seconds. An invalid value returns `-1`
and keeps the previous setting. `set(None)` resets it to zero.
`get()` returns the seconds and microsecond remainder.

`init()` starts over from zero and applies, in order, `default_secs`,
`NUT_DEFAULT_CONNECT_TIMEOUT`, `config_secs`, and `cli_secs`. The last
valid value wins. It returns `0` if any source was valid or no sources
were supplied, and `-1` if every supplied source was invalid. Callers
can pass `env_secs=None` to ignore the process environment.

```mbt nocheck
let settings = @moonnut.DefaultConnectTimeout::new()
let status = settings.init(default_secs="10", cli_secs="1.25")
let (seconds, microseconds) = settings.get() // (1, 250000)
let client = @moonnut.Client::new("localhost", connect_timeout_ms=settings.to_milliseconds())
```

The explicit millisecond conversion truncates positive values and gives a
positive sub-millisecond timeval a 1 ms limit. Zero selects a blocking connect.
Existing Client and CLI connection defaults remain 10 seconds. The pinned C
code uses a signed `int` cast of the total microseconds. Above its representable
range, Moonnut computes a normalized remainder and checks the millisecond range
when converting for the transport. [NUT 2.8.4 timeout configuration](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsclient.c#L1870-L1977)

## 中文

在终端上，`upsrw -l` 收到一行 ENUM 或 RANGE 就显示一个选项，用单独读取的当前值
标出选中项。区间包括两个端点，空列表也显示类型。Linux 合成夹具在发送下一行
或 END 之前检查终端，并与 NUT 2.8.4 核对完整输出。

读取当前值后，若选项列表尚未开始就收到 `ERR VAR-NOT-SUPPORTED`，终端保留变量名和
描述，并报告 `Variable not supported by UPS`。若此时连接结束，则报告
`Server disconnected`。两种情况的退出码均为 1。

若已收到选项，连接却在 END LIST 前结束，Moonnut 保留已显示的选项并以 1 退出，
提示列表不完整。NUT 2.8.4 在此场景以 0 退出。`list_enum` 和 `list_range` 须收到 END LIST 才返回列表。

新增 `cmd/upsrw` 与 `cmd/upscmd`，原生实现、不依赖或打包官方可执行文件。参考固定
NUT 2.8.4；帮助和版本明确标识 moonnut，不宣称已经可完整替换官方程序。

当前覆盖默认变量列表与命令列表、描述/类型/选项/SELECTED、写变量与即时命令、短选项及
组合、POSIX 用户名/密码/变量值提示、连接目标及超时、tracking 等待。默认等待 10 秒、
每秒轮询；驱动终态 ERR 仍打印至 stderr 并退出 0。`-t 0` 先发送操作，再立即报告超时；
不能把超时当作未执行，不会自动重发。`-W 0` 为阻塞连接，整体期限仍可由库调用者显式设置。

upscmd 可选参数按官方原样拼接 argv；`two words` 会使 upsd 收到多余参数并忽略它们。
含字面外围引号的 argv 才成为单个多词协议值，但 upsd 转发时会丢掉外围引号，驱动可能
按参数数量拒绝。库的 execute_command 参数仍表示一个引用后的协议参数，二者语义有意区分。
单行 request_line 返回原始 ERR，拒绝 LIST、STARTTLS 与多行/控制字符，保留串行化和
取消关闭；不冒充完整底层发送/读取流接口。

原始 stdout/stderr、退出码、耗时、驱动请求及内存状态保存在 admin-cli.json。
只排除明确列出的六行 NSS 后端日志并归一化随机 tracking ID；耗时按场景范围核验。
NSS 日志缺失是已知输出差异，其他业务文本、提示、空格、顺序直接比较，不称完整 CLI 一致。

默认与用户选择一致：不验证证书的 TLS，STARTTLS 被拒绝可明文发送凭据；-p 的密码可被
进程参数观察。库仍有显式验证 TLS，但不把它冒充官方管理 CLI 默认。所有测试仅用隔离
模拟环境，不操作真实 UPS、不关闭宿主机、不发布 Mooncakes。
