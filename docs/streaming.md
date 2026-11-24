# Streaming lists / 流式列表

`Session::with_list(query, callback)` and `ListReader::next()` provide incremental
LIST access without collecting a complete table. Query arguments exclude the LIST
keyword: `["UPS"]`, `["VAR", "demo"]`, `["CLIENT", "demo"]`, or another LIST query.
Each row contains all echoed query tokens and returned fields, in server order.
`next()` returns `None` at the end; errors raise and are not completion signals.

```mbt
// Inside an async application, using an authorized endpoint:
client.with_session(session => {
  session.with_list(["VAR", "demo"], reader => {
    while reader.next() is Some(row) {
      println(row) // validate the fields required by your application
    }
  })
})
```

The session lock covers the entire callback, so **do not issue another request on
that same Session inside the callback**. Use a different session if needed.
Reader `next` calls serialize. A reader used after the callback returns raises
`ConnectionClosed`; it cannot consume a later response. Caller-owned query
arguments are copied and encoded before network IO. This API only emits LIST.

A complete server ERR before BEGIN LIST leaves the connection reusable. A failed
read, early callback return, callback failure or cancellation closes an unfinished
stream. Already delivered rows remain observable, but must be treated as partial.
`timeout_ms` covers the callback and lock wait; read, line, row and total-byte limits
remain active. Limits do not reset per row. No automatic replay occurs.

This generic reader maps selected low-level [libupsclient list behavior](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsclient.c#L1440):

- BEGIN LIST and query prefixes compare case-insensitively for ASCII; extra fields
  are accepted and retained in rows.
- Uppercase `END LIST` ends the list without checking trailing query tokens, as in
  `upscli_list_next`. Lowercase end markers are not terminators.
- Too few query-prefix tokens fail without reading beyond the array; malformed
  inputs with undefined behavior in the C reference are not parity evidence.

Existing typed list methods remain buffered and validate complete row shapes and
matching end markers. These stricter methods and the scoped generic API are distinct
interfaces. C-style unscoped start/next, reuse after incomplete responses, raw byte
parsing, all buffer boundaries and complete ABI equivalence remain unresolved.
LIST arguments are explicitly quoted, unlike the C command builder's empty-token
omission; control characters are rejected before sending.

## upsc behavior and validation

The native `upsc` uses the reader for UPS, variable and consumer lists. Following
[upsc.c](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsc.c#L115),
a list-start error exits 1. Once started, a read/protocol error stops iteration and
can **exit 0 with only partial output**, without an error message. A successfully
parsed row with too few output fields instead prints the reference's
`Error: insufficient data ...` diagnostic and exits 1, retaining earlier output.
Extra fields are ignored by the CLI. Resource-limit failures remain explicit
moonnut failures (exit 1), an unresolved difference from the C client.

Do not use upsc exit 0 alone as proof that every list row was received. Applications
that need completion/error distinction should use `with_list` and handle exceptions.
Pipe/TTY buffering and flush timing are not established by final-output comparisons.
The native test waits for the first callback-consumed row before allowing END LIST,
so the library's incremental delivery is tested independently of CLI buffering.

## 中文

新增 `Session::with_list` 与作用域内 `ListReader::next()`，逐行取得包含查询前缀及全部
字段的原始 token 数组；不必等完整表。`None` 表示结束，异常表示失败，已取得的行可能
只是部分结果。回调独占会话，不应在其中对同一 Session 发起其他请求；需要时使用另一会话。
迭代器仅在回调作用域有效，超出作用域再读取会报错。

BEGIN 前完整 ERR 可恢复；读失败、提前返回、回调失败或取消会关闭未完成的会话。
超时、行长、行数与整份响应字节上限仍有效，不自动重试。通用接口按固定 C 客户端接收
额外字段，忽略 ASCII 大小写的查询前缀，并以大写 `END LIST` 结束而不核对尾部查询字段。
原有类型化列表 API 保留整表返回及更严格的帧校验；不能把这两个接口混为完整等价。

`upsc` 的列表已改用流式读取。与固定官方程序一致：列表开始前失败退出 1；开始后部分
读取/协议错误可保留已输出内容并退出 0，不打印错误；合法前缀但输出字段不足则报错并
退出 1。资源上限仍显式失败，是保留差异。因此退出 0 不能证明列表完整，要求完整性时
应使用库接口并处理异常。CLI 管道/TTY 缓冲与刷新时机未验收，不能从最终输出相同推断。

## Current response and cleanup behavior / 当前回复与清理行为

Network GET/LIST token replies now use the NUT 2.8.4 byte parser profile: non-ASCII
bytes are discarded with the reference diagnostics, quoted unescaped `#` returns
partial tokens, and the 32-argument/512-byte word limits apply. `parse_line` remains
a separate UTF-8 utility; raw single-line APIs still have their documented UTF-8
constraints. These utility/raw surfaces are not a C byte-API parity claim.

`Session::disconnect()` sends LOGOUT and closes without reading Goodbye; CLI
cleanup and unfinished scoped lists use this path. The TLS path calls
`Tls::shutdown`; its close_notify/interruption wire behavior is not directly
verified by the plaintext traces or the older explicit-logout session fixture.
Early return/cancellation still closes an unfinished list; C-style unscoped list
reuse remains unresolved. Cleanup IO has a configured timeout, unlike the C
client's zero-time plain write selection. Other limits/platform gaps stay open.
