# Native upslog / 原生日志客户端

`cmd/upslog` is a **read-only, foreground logger for one or more UPS targets**,
based on NUT 2.8.4's [`upslog.c`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upslog.c).
It samples values with independent `Client`/`Session` connections and does not
submit credentials, LOGIN, SET, INSTCMD, FSD or other control requests. It is not
an `upsmon` implementation or a complete daemon-compatible `upslog` replacement.

## Supported workflows

```sh
moon build --target native
_build/native/debug/build/cmd/upslog/upslog.exe \
  -m demo@ups.example.invalid:3493,- \
  -m backup@ups.example.invalid:3493,- \
  -N -d 2 -f '%VAR ups.status%'
```

Use only authorized endpoints. The default transport is `TryTls`: unverified
TLS with plaintext fallback after STARTTLS refusal, matching the existing NUT
CLI policy. Verified TLS is available through the library, not as an official-
style `upslog` flag in this command.

| Option | Behavior |
| --- | --- |
| `-m UPS,FILE` | Add a target; repeat as needed. Exactly two tuple components are required |
| `-s UPS -l FILE` | Add the legacy single target after all `-m` entries |
| `-F` | Explicitly select foreground logging, the default for this client |
| `-N` | Prefix `%UPSHOST%%t` to the default or custom format |
| `-i SECONDS` | Poll interval, default 30; zero polls without sleeping |
| `-d COUNT` | Exit after COUNT whole polling rounds; zero continues indefinitely |
| `-f FORMAT` | Compile once; the official default is used when omitted |
| `-W SECONDS` | Initial connection timeout, including `NUT_DEFAULT_CONNECT_TIMEOUT` precedence |
| `-h` / `-V` | Help / moonnut identity, exit 0 |
| `UPS LOGFILE INTERVAL [FORMAT ...]` | Legacy positional form; format arguments retain the reference trailing space |

A wildcard `UPS=*` expands through one read-only LIST UPS and reuses the original
log target. Like the reference, each discovery is inserted immediately after the
wildcard, so **reverse discovery order** is used. This intentionally differs from
normal `-m` order. An empty expansion with no remaining target is an error.

Each target has an independent Session and reconnect state. Targets are sampled
sequentially in their effective order, and a loop count applies to a whole round,
not to each UPS. Startup lines are written to stdout even when records go to a
file. Targets with the same filename share a file handle. On Unix, SIGHUP wakes
the foreground logger and reopens each named file for append before the next
round. A missing file is created. Records directed to stdout continue on the
same stream. SIGUSR1 during the interval wait starts a complete round on the
current handles. After an early round the logger waits for the next scheduled
poll, as in NUT 2.8.4. Ctrl-C during the interval wait starts a final round.
During a sample it lets that round finish. The logger then closes its connections
and files and exits with status 0. Handles are closed on success, error or
cancellation. When targets share a file or stdout and the format omits
`%UPSHOST%`, the logger suggests `-N` on stderr so each record identifies its UPS.

The log file's parent directory must already exist. If the path cannot be
opened at startup, stderr includes the configured filename and the operating
system's reason, and the process exits with status 1. Create the missing
directory or select a file inside it, then rerun the same sampling command.

Supported format escapes are `%%`, `%t`, `%TIME format%`, `%ETIME%`, `%HOST%`,
`%UPSHOST%`, `%PID%`, and `%VAR name%`. Time formatting uses local time and
replaces `@` with `%` as in the reference. Each time field reads the clock at
its position in the format. Placing a time field after a variable records the
time after that read completes, including when a reconnected target is slow to
reply. Failed reads produce `NA`; invalid
variables and unknown or incomplete commands produce `INVALID`. Format comparisons
normalize the host and PID. The rotation check verifies the actual child PID.

A failed initial connection is a warning and later polls retry. An observed EOF
or failed read produces `NA` for that poll, and a later poll reconnects before
sampling again. Intervals greater than 30 seconds disconnect each target between
rounds; shorter intervals retain open Sessions when possible. This is periodic
read sampling, not automatic replay of control operations.

## Deliberate gaps

- No background mode (`-B`), PID file, user switching or debug profile.
- Service-manager integration remains open.
- In the single-target Linux check, Ctrl-C arrived while a variable read was
  outstanding. Moonnut recorded the valid reply that followed. NUT 2.8.4
  recorded `NA` for that field. Both finished the round and exited with status 0.
- No upstream C buffer truncation, exact lifecycle stderr, debug/certificate log
  or platform signal parity. Initial connection warnings are redacted.
- Stricter handling of some invalid options and platform-specific behavior remain
  explicit differences. No physical UPS, external scheduler, alerting or shutdown
  behavior is exercised.

## 中文

`cmd/upslog` 是基于固定 NUT 2.8.4 的**前台多 UPS 只读日志工具**，每个目标使用
独立 `Client`/`Session`，不提交凭据、LOGIN、SET、INSTCMD、FSD 或其他控制请求。
它不是 `upsmon`，也不是完整的守护进程兼容替代品。

支持重复 `-m UPS,FILE`、`-s UPS -l FILE`、`-F` 显式选择前台、
`-N` 添加 UPSHOST 前缀、`-i` 间隔、
`-d` 整轮次数、`-f` 格式、`-W` 连接超时及 `-h/-V`，也支持 legacy 位置参数及
其格式尾随空格。默认间隔30秒，`-d 0` 持续运行。启动提示始终写 stdout，日志按
原始文件名共享句柄。在 Unix 上，SIGHUP 唤醒前台进程，进程在下一轮采样前以
追加方式重开每个日志文件，路径缺失时创建文件。等待期间收到 SIGUSR1 时，
进程沿用已打开的文件句柄立即采样一整轮，随后按计划继续。等待期间收到 Ctrl-C
会立即采集最后一轮；采样期间收到则完成当前轮，然后关闭连接与文件，以 0 退出。
多个目标共用文件或 stdout 且格式省略 `%UPSHOST%` 时，stderr 会提示用 `-N`
为每条记录标明来源。

日志文件的父目录须已存在。启动时若无法打开日志，stderr 会给出配置的文件名
和系统错误原因，进程以 1 退出。创建缺失的目录，或把日志指向目录内的文件后，
可再次运行采样命令。

`UPS=*` 通过一次只读 LIST UPS 展开，并复用原日志目标。与参考一致，每项发现都
插入通配符之后，因此使用**逆发现顺序**，不同于普通 `-m` 顺序。没有剩余目标时
明确报错。每目标独立维护连接与重连，按有效顺序逐目标采样，轮次按整轮计数。

格式支持 `%%`、`%t`、`%TIME ...%`、`%ETIME%`、`%HOST%`、`%UPSHOST%`、`%PID%`
和 `%VAR name%`。各时间字段按格式中的顺序取时。放在变量之后的时间字段记录读取
完成后的时刻，包括重连后的慢响应。读取失败写 `NA`，非法变量或格式写 `INVALID`。格式对照归一化
host/PID，轮转检查核对子进程的实际 PID。初次失败会警告，EOF/读取失败轮次
写 `NA`，后续轮次重连；间隔大于30秒时每目标每轮断开，不重放控制操作。

从解包后的 Mooncakes ZIP 也可运行[合成前台检查](scenarios.md)。
首次构建会安装模块依赖，之后可用 `--frozen` 跳过依赖同步。该检查验证
`-F` 下两目标的只读采样和恢复行为。`--scenario shared-file` 检查两台已连接的
目标共用文件时四轮的记录顺序、单台断连恢复及另一台的连续读数；
`--scenario shared-stdout` 检查共用 stdout 时的来源提示。Linux 的[持续采集检查](../scripts/upslog_interrupt_integration.py)
核对同一进程在连接中断后的部分读数、重连后的时间字段，以及 Ctrl-C 退出时写入的最后一轮。
Linux 的轮转检查还核对两次轮转后
旧文件的内容、替换文件的新记录、SIGUSR1 提前采样和同一进程的五轮 stdout 输出。


明确缺口包括后台化、PID 文件、用户切换、调试、系统服务集成、C 缓冲截断及完整生命周期 stderr。初始连接警告脱敏，不验证真实
UPS、告警、调度或关机。

单目标 Linux 对照中，读取变量期间收到 Ctrl-C，Moonnut 保留随后收到的有效读数，
NUT 2.8.4 将该字段记为 `NA`。两端均完成当前轮并以 0 退出。
