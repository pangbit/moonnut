# Foreground upssched scheduling core / 前台 upssched 调度核心

`cmd/upssched` implements a bounded subset of NUT 2.8.4's
[`upssched.c`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upssched.c).
It provides AT event matching, timers, cancellation and direct-executable command
hooks. It is not a drop-in daemon and never performs a power action itself.

Start the foreground timer service with an explicit configuration:

```sh
moon build --target native
_build/native/debug/build/cmd/upssched/upssched.exe -f /path/to/upssched.conf --serve
```

Submit an event in another process:

```sh
UPSNAME=demo NOTIFYTYPE=ONBATT \
  _build/native/debug/build/cmd/upssched/upssched.exe -f /path/to/upssched.conf
```

`-f` is required, so the host's default configuration is never read. `-h` and `-V`
are also available. Event mode requires both `UPSNAME` and `NOTIFYTYPE`; `--serve`
does not. The service stays in the foreground until cancelled.

Supported configuration:

- `CMDSCRIPT /absolute/executable`, `PIPEFN /short/local/socket`, and `LOCKFN path`.
  All three must precede AT rules and may appear only once. LOCKFN is retained for
  configuration compatibility but no background lock is created.
- `AT notifytype upsname START-TIMER command seconds`.
- `AT notifytype upsname CANCEL-TIMER command [fallback]`.
- `AT notifytype upsname EXECUTE command [ignored-extra]`.

Unknown directives or commands, malformed rules and duplicate global directives are
rejected instead of being silently ignored. UPS names match exactly or through `*`;
notification types use ASCII case-insensitive matching. Every matching rule is
processed in configuration order.

## Timer and command behavior

- START appends a timer and preserves duplicate names and insertion order. Offsets
  follow the selected `strtol` prefix behavior: negative timers are ignored, invalid
  text becomes zero and trailing non-digits are ignored.
- CANCEL removes only the first matching timer. If no timer matches, a non-empty
  fallback command runs. A fallback-free CANCEL succeeds without a running service.
- Timers execute when the scheduling loop reaches their wall-clock deadline. The
  public CLI exits after its request is confirmed; the foreground service remains
  responsible for pending timers.
- EXECUTE runs immediately in the event process and does not require a service.
  An empty EXECUTE argument is a no-op.

CMDSCRIPT is invoked directly with the complete command as one argument. Shell
expansion, pipelines, redirection, variable expansion and splitting into multiple
arguments are deliberately unsupported. Use only explicitly authorized executables;
`examples/notify_probe` is the recording substitute used for validation.

The native Unix-socket binding accepts one command per connection and returns `OK`
or `ERR UNKNOWN`. It uses a 100 ms accept poll, a one-second line-read deadline and
a 4096-byte line limit. Socket paths must fit the platform `sockaddr_un` limit.
Start with an unused PIPEFN path in a directory owned by the service user or
root. A group- or other-writable directory must have the sticky bit set. The
listener refuses existing entries, including stale sockets. Cleanup removes the
socket only when its type, owner, device and inode still match the bound entry
in the original directory. Use a directory and parent path controlled by trusted
users. POSIX does not provide an atomic inode check and unlink.

## Deliberate gaps

- No automatic daemon creation, background lock/PID file, idle exit, startup retry,
  service registration, user switching or signal lifecycle parity.
- No shell command semantics or arbitrary command-line argument splitting.
- No nonblocking multi-connection event loop, pipelined requests, fragmented-command
  scheduling guarantees or full parse-error/retry compatibility.
- No upsmon primary/critical decision, FSD request, SHUTDOWNCMD or real power action.
- Native macOS/Linux only; Windows named pipes and other platforms are not covered.

## 中文

`cmd/upssched` 实现固定 NUT 2.8.4 的受限调度核心：AT 事件匹配、定时器、取消和
直接可执行命令钩子。它不是可直接替换的官方守护程序，本身不执行任何电源动作。

使用 `-f` 显式配置并以 `--serve` 启动前台定时服务；事件进程必须提供 UPSNAME 和
NOTIFYTYPE。服务持续前台运行直到取消，不读取宿主默认配置。另支持 `-h/-V`。

CMDSCRIPT、PIPEFN、LOCKFN 必须位于 AT 规则前且只能出现一次；LOCKFN 仅保留配置，
不创建后台锁。支持 START-TIMER、可带回退的 CANCEL-TIMER 和 EXECUTE。未知指令、
畸形规则和重复全局指令会明确拒绝。UPS 名称精确匹配或使用 `*`，通知类型按 ASCII
大小写不敏感匹配，全部匹配规则按配置顺序处理。

START 保留重复名称与插入顺序；偏移沿用选定的 strtol 前缀语义，负值忽略、无数字
按零、尾部非数字忽略。CANCEL 只移除第一个同名计时器，未命中时执行非空回退命令；
无回退且服务不存在时直接成功。EXECUTE 在事件进程立即执行，空参数不动作。

CMDSCRIPT 直接以完整命令作为单个参数启动，不经 shell，不支持参数拆分、管道、重定向
或变量展开。验证只使用记录型探针。原生 Unix socket 每次连接处理一个命令，返回
OK/ERR UNKNOWN，accept 轮询100ms、行读取限时1秒、行长4096字节，并检查平台路径长度。
PIPEFN 必须未被占用，目录须由服务用户或 root 持有，允许组或其他用户写入时须设置
sticky bit。已有条目（含残留 socket）一律拒绝。清理只处理原目录中类型、属主、设备号
和 inode 仍匹配的条目。目录及其上级路径应由可信用户控制，POSIX 不提供原子的
inode 核对与解除链接操作。

明确缺口包括自动后台化、锁/PID、空闲退出、启动重试、服务注册、用户切换、信号生命周期、
shell 语义、非阻塞多连接、请求流水线、分片命令保证及完整解析错误重试。未实现 upsmon
primary/临界判定、FSD 请求、SHUTDOWNCMD 或真实电源动作；仅覆盖 native macOS/Linux。
