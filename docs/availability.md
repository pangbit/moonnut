# UPS availability and command metadata / UPS 可用性与命令元数据

`Session::check_ups_available` and `Client::check_ups_available` implement the
selected `CheckUPSAvailable` behavior from NUT 2.8.4's
[`PyNUT.py.in`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/scripts/python/module/PyNUT.py.in).
They issue a read-only `LIST CMD` and never execute a UPS command.

## Behavior

- The first line must be exactly `BEGIN LIST CMD <ups>`. Any other first line,
  including `ERR UNKNOWN-UPS` or different casing, returns `false` without closing
  the session. A subsequent request can reuse it.
- Once that exact BEGIN is seen, the implementation consumes through the matching
  `END LIST CMD <ups>`. An empty command list is available and returns `true`.
- Transport errors and failures after BEGIN are not converted to `false`; they
  propagate and make the session unusable, consistent with the existing cleanup
  policy. Resource limits still apply rather than allowing an unbounded reply.
- This is a protocol reachability check, not proof of fresh data, healthy power or
  permission to issue controls.

The Session method reuses the existing persistent connection and request lock.
The Client method opens a short-lived session with the Client's existing security
and timeout settings. Argument quoting can differ legally from the C/PyNUT form;
the comparison uses equivalent replies, not identical request bytes.

## 中文

`Session::check_ups_available` 和 `Client::check_ups_available` 实现固定 NUT
2.8.4 PyNUT 的选定 CheckUPSAvailable 行为，只发送只读 LIST CMD，不执行 UPS 命令。

首行必须精确等于 BEGIN LIST CMD <ups>；ERR、大小写不符或其他首行返回 false，
连接保持可复用。看到精确 BEGIN 后读到对应 END；空命令表同样返回 true。BEGIN 后的
传输/读取失败不吞成 false，而是传播并按既有策略关闭会话，资源限额仍然生效。
该结果只表示协议可达，不证明数据新鲜、电源健康或控制权限。

Session 复用现有持久连接与请求锁，Client 使用既有 TLS/超时设置创建短会话。
参数引号编码可与 C/PyNUT 合法地不同，对照使用等价响应而非相同请求字节。

在 Ubuntu 24.04 amd64 上，同一回环夹具直接运行了 NUT 2.8.4 的 PyNUT 1.8.0。
两端对空表、非空表均返回 true，对静态 ERR UNKNOWN-UPS、小写 BEGIN 均返回
false，每次均在同一连接上成功读取 VER。夹具逐端检查返回文本，包括 PyNUT 保留的
换行。BEGIN 后的传输失败仍缺直接对照。复现命令见上方，夹具在加载外部模块前
核对固定的 SHA-256。

## Command descriptions

`Client::list_command_descriptions(ups)` and `Session::list_command_descriptions(ups)`
return a name-to-description map. The entire lookup holds one Session lock.
After a complete `LIST CMD`, Moonnut sends one `GET CMDDESC` per listed row,
in server order. A complete description error or a missing value uses the listed
name. An explicitly empty string and the server's `Description unavailable`
placeholder are preserved. An empty list yields an empty map. LIST and transport
failures propagate. Map iteration order is unspecified.

On Python 3, the pinned PyNUT formats its bytes key into the request. For a
listed name `sample.z` it sends the literal token `b'sample.z'`. Moonnut sends
`sample.z`, the name advertised by the server. The Ubuntu loopback comparison
checked each request and a final `VER` on the same connection.

| Synthetic catalog | Moonnut result | Pinned PyNUT result |
| --- | --- | --- |
| Known names have descriptions, unknown names return ERR | Returns known descriptions and the missing name | Falls back to all listed names |
| Unknown names return the NUT placeholder | Preserves known descriptions and the one placeholder | Receives the placeholder for every bytes-form lookup |
| Catalog also recognizes literal bytes-form aliases | Returns both descriptions and the missing name | Same returned mapping |
| Empty list | Empty map and no description request | Looks up `b''` and returns one empty key/value pair after ERR |

The fixture uses only metadata and version requests. The placeholder response
follows the pinned server source. [PyNUT lookup](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/scripts/python/module/PyNUT.py.in#L259-L295),
[NUT description lookup](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/server/netget.c#L101-L132)
