# Native upsc / 原生查询 CLI

The executable `cmd/upsc` implements common NUT 2.8.4 read-only CLI workflows.
The fixed reference is [upsc.c](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsc.c)
and [upsclient.c](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/upsclient.c).
This is an unreleased moonnut executable, not a complete replacement claim.
The custom `examples/query` interface remains available for JSON and explicit TLS policy,
including [full GET replies and value arrays](get-values.md).

```sh
moon build --target native
# Use the address of an authorized test server:
_build/native/debug/build/cmd/upsc/upsc.exe -L 127.0.0.1:3493
_build/native/debug/build/cmd/upsc/upsc.exe demo@127.0.0.1:3493 ups.status
_build/native/debug/build/cmd/upsc/upsc.exe -c demo@127.0.0.1:3493
```

| Form | Behavior |
| --- | --- |
| `-l [host[:port]]` | UPS names, one per line; default localhost:3493 |
| `-L [host[:port]]` | `name: description`, preserving server order |
| `ups[@host[:port]]` | All variables as `name: value`, preserving server order |
| `ups[@host[:port]] variable` | Value only, with a final newline; includes `server.info` / `server.version` |
| `-c ups[@host[:port]]` | Addresses of registered consumers; duplicate addresses are retained |
| `-W seconds` | Connect timeout, overriding `NUT_DEFAULT_CONNECT_TIMEOUT`; built-in 10 seconds; zero selects blocking connect |
| `-h` / `-V` | Help / local client version, exit 0; moonnut product identity is explicit |

Short options can be clustered and `-W` values attached. Parsing stops at the first
positional argument; `--` also ends option parsing. List mode wins over `-c`;
once selected, `-L` remains verbose even if followed by `-l`. Additional positional
arguments are ignored as in the reference. A variable without a dot is rejected
after connecting, before issuing GET. Common server and address errors exit 1.
Invalid timeout values warn and retain the preceding valid setting.

The CLI never submits credentials, LOGIN or control requests. `-c` observes
registered consumers; it does not register itself. Default transport tries
**unverified TLS and permits plaintext on STARTTLS refusal**. A handshake failure
aborts. There is no verified-TLS flag in this official-style CLI; use the library's
explicit `Tls`/`TlsCaFile` or `examples/query --tls/--ca` when verification is required.

## 中文

`cmd/upsc` 新增官方风格只读入口，支持 `-l/-L`、全变量、单变量、`-c`、`-W`、`-h/-V`。
列表保持服务端顺序，`-c` 保留重复地址；`server.info/server.version` 返回服务端信息。
无主机时默认 localhost:3493，连接超时默认 10 秒，环境变量先覆盖、命令行后覆盖，0 表示阻塞连接。
参数在首个位置参数或 `--` 后停止解析，列表优先于 `-c`，旧式变量名在连接后拒绝。

此 CLI 不发送凭据、LOGIN 或设备控制。默认仍是不验证 TLS，STARTTLS 被拒绝时回退明文，
握手失败则终止。官方风格入口没有验证 TLS 参数；有验证需求时使用库的显式 TLS 模式，
或保留的 `examples/query --tls/--ca`。JSON 仍由演示入口提供。

流式增量的实现、部分列表退出 0 语义和实际验收状态见[流式列表](streaming.md#中文)。
