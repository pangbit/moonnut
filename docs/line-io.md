# Independent line IO / 独立行发送与读取

`Session::sendline` and `Session::readline` provide the missing separate send/read
operations from fixed NUT 2.8.4's public C line API. Callers can send read queries
before waiting for replies, or consume a LIST line by line without typed parsing.
Existing queries, C++ getters, cleanup and transport policy keep their behavior.

| moonnut | Fixed C reference | Behavior |
| --- | --- | --- |
| `sendline(data : Bytes, write_timeout_ms?)` | `upscli_sendline` / `upscli_sendline_timeout` | send the nonempty buffer as supplied; no LF added, no reply read |
| `readline(read_timeout_ms?) -> Bytes` | `upscli_readline` / `upscli_readline_timeout` | consume one LF, return all preceding bytes, retain later buffered lines |
| `readline_c(buffer_size, read_timeout_ms?) -> Bytes` | same functions with caller `buflen` | read up to `buffer_size - 1` bytes or LF, continuing later at the same cursor |

```mbt nocheck
session.sendline(b"VER\n")
session.sendline(b"NETVER\n")
let banner = session.readline()
let protocol = session.readline(read_timeout_ms=1000)
// Both are Bytes; decode them only if the caller needs text.
```

The caller supplies framing, including LF. Separate buffers can form one command;
multiple sends can precede reads. Each call holds the existing Session mutex, but
the sequence of calls is not one locked transaction. Finish consuming outstanding
replies before another task or typed getter uses the same Session. Do not call
these methods inside `with_list`'s callback, which already owns the lock.
No pending-command tracker, implicit retry, resynchronization or global mode is
introduced. These are raw transport buffers, not a read-command whitelist; the
caller chooses the protocol operation.
Source: [send/read implementations](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsclient.c#L1547)
and [public declarations](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsclient.h#L122).
The actual fixed `upscli_readline` does not parse ERR, despite that claim in its
man page: empty lines, ERR text and CR before LF are returned unchanged. The new
byte interface follows those selected results without UTF-8 or token decoding.
`request_line` remains a separate single-reply text exchange; its existing CR
handling and validation are unchanged.

EOF or a read timeout raises and closes the Session when the current read still
needs bytes. Subsequent IO fails locally. A peer close is only discovered by IO;
`is_closed()` is local state,
not a connection-health check. Complete raw ERR/empty lines are successful reads
and do not trigger cleanup or prevent later reading.

The existing positive read timeout restarts for each transport read, using the
Client setting by default or the per-call override. An optional configured
overall `timeout_ms` includes lock wait and all fragments. The positive optional
write timeout bounds the write after acquiring the lock. Timeout/cancellation
during IO uses the existing protected no-reply LOGOUT and close; cancellation
while waiting for the lock leaves the current request alone. Cleanup has its
existing separate budget and can extend the request deadline. No setting or
cleanup policy is changed.

## C buffer capacity / C 调用方缓冲区

`readline_c(buffer_size)` models the capacity passed to the fixed C API, including space for its
terminal NUL. The result contains at most `buffer_size - 1` wire bytes, without an added
NUL. At capacity 1 an open Session returns empty bytes without reading the
transport or moving the cursor. At a larger capacity, a shorter result consumes
LF, and a full result leaves the next byte pending. For example, with
`WXYZ\n`, `readline_c(5)` returns `WXYZ`. The next read consumes the pending
LF and returns an empty result. A later read can use a different size or the
usual `readline()`, which reads through LF with the configured line limit.

Capacity 0 raises `InvalidArgument` on an open Session. A closed Session
reports `ConnectionClosed` first, matching the fixed C library's error order.

If a subsequent fragment read encounters EOF or times out before filling its
capacity or seeing LF, it raises and closes the Session. Previously returned
fragments remain usable. The configured line and response limits apply to each
call, and the response budget counts the LF when consumed. Use the existing
typed or scoped APIs for aggregate limits across a LIST.

Remaining L06/L07 gaps include the C zero-second send readiness poll, short
writes, backpressure, zero/negative timeout behavior, caller-buffer ABI and
complete error codes and text, resource limits, and IO/TLS. Active replacement,
authentication combinations, successful TLS reconnect, real tracking-ID
lifecycle, setters and malformed protocol errors remain open.

Default TryTls still permits unverified TLS/plaintext fallback, including initial
credentials after STARTTLS refusal. Explicit certificate verification is unchanged.
The validation scopes use synthetic loopback queries and cleanup LOGOUT.

## 中文

新增独立 `sendline(Bytes)` 和 `readline() -> Bytes`，补齐已有单行交换无法分离发送、
读取的实际用途。发送不补换行、不读回复；读取只消费 LF，保留 CR、空行和 ERR 原文，
不会自动分词或校验 LIST。调用方负责命令格式和消费顺序；单次调用串行，多个调用之间
可能插入其他任务，不应在尚有未读回复时混用 typed getter，也不能在 with_list 回调中调用。

后续新增 `readline_c(buffer_size)`。容量包含 C 的终止符位置，最多返回 `buffer_size - 1` 字节。容量 1
在打开的会话上直接返回空，游标不动。片段恰好填满时，下一字节（包括可能的 LF）留给下一读。
新片段在填满前遇到 EOF 或超时会报错并断开，此前已返回的片段可继续使用。每次读取沿用本库限额。
