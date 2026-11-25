# Native upsmon monitoring core / 原生 upsmon 监控核心

`cmd/upsmon` implements a **secondary-only monitoring core** based on NUT 2.8.4's
[`upsmon.c`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsmon.c)
and [`upsmon.h`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsmon.h).
It is not a complete upsmon replacement and never sends an FSD request or executes
a shutdown command. Primary monitoring, critical power decisions and all shutdown
workflows are outside the scope of the foreground client.

```sh
moon build --target native
_build/native/debug/build/cmd/upsmon/upsmon.exe -f /path/to/upsmon.conf -F
```

`-f` is required so an explicit configuration is always selected; the host's
default configuration is never read. `-F` selects foreground operation, and `-h`,
`-V` and `-W` are also available. The implementation is a single async process and
does not create a privileged parent, PID file, daemon or service registration.

Supported configuration:

- `MONITOR system power_value username password secondary` (or `slave`).
- `POLLFREQ`, `POLLFREQALERT`, `NOCOMMWARNTIME`, `RBWARNTIME`.
- `MINSUPPLIES` and `DEADTIME`, retained for later critical-state work but not
  acted on here. A notification-only secondary can use a `MONITOR` power value
  of `0` and `MINSUPPLIES 0`.
- `NOTIFYCMD`, `NOTIFYMSG`, and `NOTIFYFLAG`. Event names such as `ONBATT`
  accept mixed ASCII case in both rule directives. Write flags in uppercase
  and join them with `+`. In either order, `EXEC+IGNORE` suppresses the event
  and needs no `NOTIFYCMD`. Existing moonnut configurations may also use `|`
  as the separator.

Primary/master entries, shutdown-related directives (including `OFFDURATION` and
`OBLBDURATION`), WALL/SYSLOG and unknown directives are rejected during startup.
They are never silently ignored. Credentials are used only for the protocol's
USERNAME/PASSWORD/LOGIN sequence, using the same raw command form as the reference;
no PRIMARY/MASTER request is made. LOGIN changes the server-side consumer count,
so deployments must use an authorized minimal account.

Each target has an independent Session and reconnect state. New connections resubmit
credentials and LOGIN rather than replaying a query. A poll requires `ups.status`
and queries the optional `ups.mode.buzzwords` and `experimental.ups.mode.buzzwords`,
preserving all returned values. `VAR-NOT-SUPPORTED` for either optional variable
is treated as an empty value. `ups.alarm` is queried only while processing ALARM,
as in the reference. Normal polling uses `POLLFREQ`. Polls in
OB/LB/OFF/BYPASS/ALARM/OVER/FSD states use `POLLFREQALERT`.

## State and notification behavior

- The initial OL does not produce ONLINE. OL→OB emits ONBATT; OB→OL emits ONLINE.
  Mixed OL/OB sequences are processed in input-token order.
- Uppercase LB emits LOWBATT once per transition. RB emits REPLBATT with
  a strict `>` interval measured when the RB token is read. Time spent
  reading another target or an earlier ALARM token counts toward `RBWARNTIME`.
- CAL, OFF, BYPASS, ECO, OVER, TRIM and BOOST emit their stock notifications on
  entry and the corresponding NOT* notification when cleared. Early clearing uses
  the reference's case-sensitive substring checks before case-insensitive token
  processing, so lower-case states can clear and re-enter on the next poll.
- ALARM re-fires when its text changes; an initial failed alarm read reports `n/a`,
  while a failed read during an existing alarm does not create another notification.
  The last alarm text is shared process-wide across targets in MONITOR order.
- FSD has a local notification-only implementation. It never sends an FSD request
  or evaluates a shutdown decision; official FSD injection is excluded because the
  reference enters its shutdown path.
- ECO also follows the fixed reference's non-empty buzzword predicate for both
  buzzword variables. HB, CHRG and DISCHRG are known tokens and do not emit OTHER.
- Unclassified tokens preserve their input spelling, order and duplicates in OTHER
  text, while appearance/disappearance is tracked as an ASCII case-insensitive
  unique token set. Known status-token matching is also ASCII case-insensitive.
- The initial communication failure emits COMMBAD, recovery emits COMMOK, and a
  persistent outage emits NOCOMM after `NOCOMMWARNTIME` with the reference's
  strict `>` repeat interval.
- Stock messages and `NOTIFYMSG` substitution preserve the full MONITOR system
  name and any OTHER token list or alarm text.

`EXEC` invokes the configured executable directly with one message argument.
For each notification, the child receives the full `MONITOR` system name in
`UPSNAME` and the event name (such as `ONBATT`) in `NOTIFYTYPE`, overriding
any inherited values. Command-line expansion, pipes, redirection and command
strings are deliberately not supported. `IGNORE` suppresses the notification.
`examples/notify_probe` writes these messages to a temporary file for validation;
its `MOONNUT_NOTIFY_OUTPUT` variable is test plumbing, not a public configuration
directive.

## Offline notification example

From a source checkout with dependencies prepared as in the
[Quick start](../README.md#quick-start), run this single in-memory test.

```sh
moon test --frozen --target native internal/moncli/monitor_wbtest.mbt \
  -f 'synthetic secondary notifications recover before NOCOMM'
```

The first `OL` sample is silent. A short outage emits `COMMBAD`, and recovery
arrives before the five-second `NOCOMM` threshold. The full in-memory sequence is
`COMMBAD → COMMOK → ECO → ONBATT`. The repeated status adds no events.
The fixture uses a virtual clock and empty strings to model absent optional
mode values at the notification state-machine boundary.

The following test passes two saved `upsc UPS` listings through the same
secondary notification rules.

```sh
moon test --frozen --target native internal/moncli/monitor_wbtest.mbt \
  -f 'saved upsc snapshots feed secondary notification rules offline'
```

The first sample is `OL CHRG`. The next is `OB LB VendorFlag`, which emits
`ONBATT`, `LOWBATT` and `OTHER` in order. The `OTHER` message includes
`VendorFlag` with its original spelling. Replaying the second sample adds no events.

## Deliberate gaps

- No primary/MASTER mode, MINSUPPLIES/DEADTIME critical evaluation, FSD requests,
  SHUTDOWNCMD, POWERDOWNFLAG, shutdown delays or real power-loss/shutdown actions.
- No WALL, syslog, daemon/privileged-parent mode, PID file, user switching,
  reload/stop command, SIGHUP or other OS/service integration.
- No OFFDURATION, OBLBDURATION or other critical-state delay rules.
- Repeated-space empty fields and upstream fixed-buffer truncation are outside the
  directly compared token subset. A complex OTHER-clearing sequence makes the
  pinned official build abort with `free(): invalid pointer`; moonnut keeps safe
  NOTOTHER behavior and does not count that sequence as matching evidence.
- No exact lifecycle stderr, debug output, OS integration or platform signal parity.
- No physical UPS, real credential, production service or physical power effect is
  exercised.

## 中文

使用 `-f` 显式配置，`-F` 前台运行，另支持 `-h/-V/-W`。实现为单个异步进程，
不读取宿主机默认配置，不创建 privileged parent、PID 文件、守护进程或服务注册。

支持 MONITOR secondary/slave、POLLFREQ、POLLFREQALERT、NOCOMMWARNTIME、
RBWARNTIME、NOTIFYCMD、NOTIFYMSG，以及 EXEC/IGNORE 通知。NOTIFYMSG 和 NOTIFYFLAG
中的事件名按 ASCII 忽略大小写。标志使用大写并以 `+` 连接；`EXEC+IGNORE` 和
`IGNORE+EXEC` 都抑制该事件，无需设置 NOTIFYCMD。已有 moonnut 配置也可沿用
`|` 分隔符。MINSUPPLIES 和
DEADTIME 仅保留供后续临界判定使用。只发送通知的 secondary 可将 MONITOR 供电值
和 MINSUPPLIES 都设为 0。primary/master、关机指令（含 OFFDURATION、
OBLBDURATION）、WALL/SYSLOG 和未知指令在启动时明确拒绝，绝不静默忽略。凭据仅用于
USERNAME/PASSWORD/LOGIN，按参考原文发送，不请求 PRIMARY；LOGIN 会改变服务端
消费者计数，必须使用获授权的最小权限账号。

每个目标独立维护连接与重连，新连接重新认证并 LOGIN，不重放查询。轮询需要
`ups.status`，并查询可选的 `ups.mode.buzzwords` 和
`experimental.ups.mode.buzzwords`，保留全部返回值。任一可选变量返回
`VAR-NOT-SUPPORTED` 时按空值处理。仅在处理 ALARM 时查询 `ups.alarm`。
正常状态用 POLLFREQ，OB/LB/OFF/BYPASS/ALARM/OVER/FSD 用 POLLFREQALERT。

依赖准备好后，可运行上面的[离线通知示例](#offline-notification-example)。初次
`OL` 静默，短暂失联发 `COMMBAD`，并在五秒 `NOCOMM` 阈值前恢复。内存记录依次为
`COMMBAD → COMMOK → ECO → ONBATT`，重复状态不追加事件。示例用虚拟时钟，
以空字符串模拟状态处理入口的可选模式字段缺失。

同节的快照测试把 `OL CHRG` 和 `OB LB VendorFlag` 依次送入通知规则。
依次得到 `ONBATT`、`LOWBATT` 和 `OTHER`，最后一条保留 `VendorFlag` 的拼写；
重复输入第二份快照不会追加事件。
