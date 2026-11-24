# Persistent sessions / 持久会话

`Client` remains connection configuration. Its 17 existing read methods each open
and close a separate connection. Use `connect()` to obtain an explicit `Session`,
or `with_session()` to guarantee closure when a callback returns, throws or is
cancelled. All 17 read methods are available on the same session.
For incremental LIST rows and explicit completion errors, use [scoped streaming](streaming.md).
For caller-framed queries and independent byte-line sends/reads, see
[line IO](line-io.md); callers own reply consumption between these individual calls.

```mbt
// In an async application; use an authorized endpoint and credential provider.
let client = @moonnut.Client::new("ups.example.invalid", security=@moonnut.Tls)
client.with_session(session => {
  let devices = session.list_ups()
  for device in devices {
    println(session.get_var(device.name, "ups.status"))
  }
})
```

| API | Protocol / behavior |
| --- | --- |
| `set_username(value)` / `set_password(value)` | Independently submit credentials; repeated setters propagate the server error |
| `get_tracking()` | `GET TRACKING` → `Bool`, connection-local state |
| `set_tracking(enabled)` | `SET TRACKING ON/OFF`; requires both credential fields to have been submitted in NUT 2.8.4 |
| `get_tracking_status(id)` | `GET TRACKING id` → `TrackingStatus`, original C-profile error/encoding rules |
| `has_feature_cpp(name)` / `is_feature_enabled_cpp(name)` | [C++ GET-only feature reads](cpp-features.md), support distinct from enabled state |
| `get_tracking_status_cpp(id)` | C++ empty-ID shortcut and complete-result mapping; no task submission |
| `sendline(bytes, write_timeout_ms?)` / `readline(read_timeout_ms?)` | Independent raw IO; caller supplies LF, reads return Bytes including raw ERR/CR/empty lines |
| `readline_c(buffer_size, read_timeout_ms?)` | Read up to `buffer_size - 1` bytes or LF using the same cursor. A full fragment leaves the next byte pending. See [C buffer capacity](line-io.md#c-buffer-capacity--c-调用方缓冲区). |
| `login(ups)` | Explicit `LOGIN`; registers a power consumer and changes NUMLOGINS/LIST CLIENT |
| `logout()` | `LOGOUT`, validate `OK Goodbye`, close the connection |
| `disconnect()` | Send LOGOUT and close without reading a reply; serialized, bounded cleanup IO |
| `close()` | Idempotent immediate local close; no network command |
| `is_closed()` / `is_tls()` | Local connection/encryption state; TLS alone does not imply certificate verification |

`USERNAME`/`PASSWORD` OK only acknowledges storage. NUT's dispatch requires both
fields before SET TRACKING, but that handler does not validate their correctness.
LOGIN separately checks the LOGIN permission. Even a wrong password can therefore
enable tracking and read anonymous data while LOGIN is denied. LOGIN is never
sent implicitly or used to check a password. Explicit SET VAR, INSTCMD, PRIMARY/MASTER and FSD are documented in the
[control stage](controls.md); none is implicit in session setup.

For `get_tracking_status`, `TrackingStatus` distinguishes `Pending`, `Success`, `Unknown`, `InvalidArgument`
and `Failed`. The last three are NUT tracking outcomes, despite their `ERR` wire
prefix. Other protocol errors, including FEATURE-NOT-CONFIGURED, still raise
`NutError::Server`. GET arguments now use libupsclient's encoder: an empty ID
leaves only the argument separator, not an empty quoted token. The separate
`get_tracking_status_cpp` implements the C++ empty-ID Success shortcut without
IO, including on closed Sessions, and returns Failed for other complete result
lines. This does not establish that a task ran. See [C++ feature/tracking](cpp-features.md)
for direct evidence and the remaining L19 boundaries.
The [control comparison](controls.md) creates real upsd tracking IDs with an
in-memory driver; see its separate execution status and evidence. This API never starts or retries an operation.

Session requests are serialized with the async library's mutex. A complete server
error before a list begins leaves the connection usable. An incomplete list,
framing/transport failure, timeout or cancellation after acquiring the stream
closes it; queued requests then fail with `ConnectionClosed` (the C++ feature
probe maps query errors to false). Cancelling while
waiting for the mutex does not close another request's connection. Raw line IO
serializes each individual send/read, not a multi-call exchange. Fully consumed
scalar replies can fail typed validation without leaving unread response bytes.
There is no implicit reconnect or replay, including after an uncertain outcome.
Failed exchanges attempt no-reply LOGOUT before closing; an explicit LOGOUT
exchange closes without sending it again. This cleanup uses the configured read
timeout and can extend an operation's deadline while cancellation is protected.

`timeout_ms`, when supplied, covers connect/authentication for `connect`, each
request including lock wait for `Session`, and the entire callback for
`with_session`. Read deadlines remain per transport read. Response byte/row limits
reset per reply, not per session lifetime. `close()` does not wait for LOGOUT;
call `logout()` explicitly when its acknowledgement matters. These choices are
recorded as API mappings, not C ABI or complete lifecycle equivalence.

**Transport risk remains unchanged:** default `TryTls` follows the official CLI:
unverified TLS, plaintext including credentials after STARTTLS refusal. Use
explicit `Tls` or `TlsCaFile` when certificate and hostname verification is needed.
No real UPS or host shutdown action is used in validation.

## 中文

[独立行 IO](line-io.md)允许调用方先发查询再逐行读取原始 Bytes；发送不补换行，读取保留
CR/空行/ERR。每次调用串行，多次调用不是整体事务，调用方必须消费完自己的回复。

`Client` 的 17 项读取仍各自使用新连接；`connect()` 返回显式持久 `Session`，
`with_session()` 在回调返回、抛错或取消时保证关闭。会话拥有同样的 17 项读取 API，
另提供表中的凭据、tracking、LOGIN、LOGOUT 和连接状态操作。

USERNAME/PASSWORD 的 OK 只是接收确认。NUT 2.8.4 的分派入口要求 SET TRACKING 前
已提交两项凭据，但 tracking 处理本身不验证密码；LOGIN 才另外检查 LOGIN 权限。
因此错误密码可能仍允许 tracking 与匿名读取，同时 LOGIN 被拒绝。不会隐式 LOGIN，
也不以 LOGIN 探测密码。后续新增的写变量、即时命令、PRIMARY/MASTER 和 FSD 见
[控制阶段](controls.md#中文)，不会在建连时隐式发送。

原 `get_tracking_status` 保留五种结果；ERR UNKNOWN、ERR INVALID-ARGUMENT、ERR FAILED
按 tracking 结果返回，其他协议错误仍抛出 Server。空 ID 按网络协议原样发送；C++ 库
不发送请求、直接把空 ID 当作成功的规则由独立 `get_tracking_status_cpp` 实现，
含关闭 Session；其他完整结果行返回 Failed。原接口行为保留，详见
[C++ 只读查询](cpp-features.md)的实际证据和剩余 L19 范围。真实有效 ID 的结果生命周期
由独立[内存控制夹具](controls.md#中文)验证，执行状态单独记录，不代表实物效果。

会话内请求串行执行。列表开始前的完整服务端错误不会关闭连接；未读完列表、分帧或
传输错误、请求执行中的超时/取消会关闭连接。排队期间取消不会影响正在执行的请求。
关闭后的普通查询报 ConnectionClosed，C++ 探测/空 ID 例外见上表；不自动重连或重发。
完整标量行的类型校验错误不留下
未读数据。字节/行数上限按每个响应重置。connect 的总超时覆盖连接及凭据提交，Session
总超时覆盖单次请求及锁等待，with_session 总超时覆盖整个回调。
失败交换在关闭前尝试发送不等回复的 LOGOUT；显式 LOGOUT 失败时不再重发。
清理使用读超时时限并保护取消，因此可能延长操作截止时间；这仍是与 C 的计时差异。

默认传输仍遵从用户选择的官方 CLI 行为：不验证证书的 TLS，STARTTLS 拒绝后可明文发送
凭据。需要验证时显式选择 Tls/TlsCaFile。LOGIN 改变服务端消费者计数，不是纯读取；
本节会话对照仅使用临时回环服务、虚拟设备及仅有 LOGIN 权限的账号。
