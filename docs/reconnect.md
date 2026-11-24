# Explicit reconnect / 显式重连

`Session::reconnect()` opens a new transport to the saved target while keeping
the Session object. Existing `CppDevice`, `CppVariable` and `CppCommand` handles
can resume reads through that same Session. It does not replay the failed query.

```mbt nocheck
let session = client.connect()
defer session.close()
let device = session.get_device_cpp("primary")
let variable = device.get_variable("ups.status")
session.close()
session.reconnect()
let values = variable.get_value()
```

## Reference and behavior / 参考与行为

Fixed NUT 2.8.4 publicly exposes
[`TcpClient::connect()`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.h#L398)
to reuse saved host/port. Its [implementation](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L817)
keeps the same client/socket wrapper, so existing objects keep their bindings.
Socket disconnect clears the input buffer; EOF disconnects before raising.
Authentication is a separate call and is not replayed by connect.

`Client::get_endpoint()` and `Session::get_endpoint()` return a `HostEndpoint`
containing the configured host spelling and port. Both getters are synchronous.
The Session retains this target after `close()` and reuses it on `reconnect()`.
On Ubuntu, moonnut and the NUT 2.8.4 C++ client returned the same host and port
before connecting with the default port, while connected, after closing, and
after reconnecting. The loopback listener received zero protocol bytes on both
connections for each client. [NUT target getters](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L834-L842)

Use `session.reconnect_to({ host, port })` to select a different server on
the same Session. The original Client keeps its endpoint. A previously bound
Device keeps its name and now queries the selected server. A subsequent
`reconnect()` uses that server again. Endpoint validation happens before the
active stream is replaced. Once a valid endpoint is selected under the Session
lock, it remains the target for an explicit retry if the new connection fails.

On Ubuntu, an external consumer of the Moonnut package and NUT 2.8.4
`TcpClient::connect(host, port)` ran the same loopback exchanges. The bound
Device read `First` at A, then `Second` at B. The Session read B's description
and a later reconnect returned `SecondAgain` from B through the same Device.
The direct comparison closed each stream before reconnecting. A separate
Moonnut regression switched from a live stream and observed EOF at A.
[Target selection in NUT](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L817-L827)

Moonnut serializes reconnect with queries, closes the old transport locally,
then reuses the existing `Client::connect` flow with the selected host/port,
security options, timeouts and limits. The stored connection settings contain
no initial username or password. New-connection credential submission is unchanged;
after reconnect, authenticate explicitly if needed. LOGIN, tracking settings and
device requests are neither cached nor restored. The fresh buffer/counters
replace old pending bytes only once connection setup succeeds.

Once the connection lock is acquired, a failed or cancelled attempt leaves the
Session closed; another explicit attempt is allowed. Cancellation/timeout while
still waiting for the lock leaves the active connection alone. `is_closed` is
local state, not a proactive peer-health probe, and object `is_ok` still checks
binding/name only. Call reconnect outside `with_list` callbacks that hold the
same lock. Cancel the reconnect task to stop an in-progress attempt; synchronous
`close()` does not cancel a concurrent connection attempt.

The five official comparisons call reference `disconnect()` before `connect()`
(or reconnect after observed EOF). Their local counterpart is `Session::close`,
not `Session::disconnect`, which retains the existing C-style LOGOUT behavior.
This is not a new automatic recovery or retry policy.

## C++ timeout setting / C++ 超时设置

`get_timeout_cpp()` and `set_timeout_cpp(seconds)` expose the NUT 2.8.4
`TcpClient` setting as signed 64-bit seconds. A new Client starts at zero.
`connect()` copies the Client's current value into the new Session. Each
Session can read or change its own setting while connected or closed, and
`reconnect()` retains the value.

The upstream header describes negative seconds as requesting blocking IO.
In the pinned implementation the public setter stores the supplied value
verbatim. Socket waits consult a separate timer which the public setter never
updates. [Public contract](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.h#L424-L434),
[public accessors](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L854-L862),
[socket read timer](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L584-L606)

Use `Client::new` to configure Moonnut's IO deadlines in milliseconds.
`connect_timeout_ms` defaults to 10000, `read_timeout_ms` defaults to 5000
per transport read, and `timeout_ms` optionally caps a whole operation.
For example, `read_timeout_ms=80` still bounds a pending read after
`session.set_timeout_cpp(-7L)`.

On Ubuntu 24.04 amd64, the packaged Moonnut client and pinned C++ client
returned the same settings before connection (0, -1, -7, 4294967296, 1),
on connection (1), after closing (-7) and after reopening (4294967296).
With the setting at 1 second, each received `OL` from one loopback
`GET VAR demo ups.status` delayed by 1.25 seconds. Moonnut used a 3000 ms
read deadline. The reconnected streams carried no requests. This comparison
measures one finite wait. The separate 80 ms Moonnut read test ran on macOS
arm64 and Ubuntu amd64, alongside the configuration and Session isolation tests.

## Remaining differences / 保留差异

The reference's live `Socket::connect` overwrites its descriptor without closing
the old one or clearing the old buffer. Moonnut closes/discards the previous
stream when reconnecting an open Session. This safer local replacement and
waiting for an active query are native-only evidence, not a passing live-connect
comparison or reproduction of that reference resource leak.

The native debug comparisons cover same-Session identity for same-target and
selected two-target reads. Explicit C++ copying/reassignment, dangling-pointer and
destructor effects, reconnect authentication/LOGIN state combinations, C ABI,
other compiler identity profiles, C/C++ authentication encoding and complete
timeout/IO/TLS behavior remain open. EOF compares failure and connection state,
not exception text or cleanup writes after the peer has already closed. Existing
LIST cursor, key-order, missing-field and malformed-byte boundaries remain.

TLS/credential policy is unchanged: default TryTls attempts unverified TLS and
falls back to plaintext on STARTTLS refusal, including initial credentials.
Explicit verified TLS stays explicit. Native tests exercise refusal, negotiation
timeout/cancellation and no credential replay using public synthetic strings;
they do not establish certificate, successful TLS reconnect or TLS shutdown parity.

## 中文

`Client::get_endpoint()` 和 `Session::get_endpoint()` 同步返回配置的主机原拼写和端口。
Ubuntu 回环对照中，两端初始配置的端口均为 3493；首次连接、关闭、同目标重连后，
均保留指定的主机名和临时端口。每端建立两条连接，监听器收到的协议字节数均为零。

新增显式重连，原 Session 和已发现对象可在新连接继续读取；复用原目标、TLS/超时及
限额设置，清除旧缓冲，不自动重发请求、不保留或重放初始凭据、LOGIN 或 tracking 状态。
取得锁开始替换后，失败/取消保持关闭，可再次显式重试；等待锁时取消不关闭活动请求。
有效性不代表连接健康。仍连接时重连会安全关闭旧流，与参考泄漏旧描述符的行为有差异。
