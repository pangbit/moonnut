# moonnut

[简体中文](README.zh-CN.md)

A small, independently implemented **NUT upsd client for MoonBit native**.
Personally maintained, Apache-2.0 licensed, with read queries, explicit sessions and client control requests.
The goal is full NUT client parity; server and UPS-driver implementations are excluded.
See the [compatibility scope](docs/parity-matrix.md) and [reproducible examples](docs/scenarios.md).
The library does not require a NUT executable or a Python runtime.

## Scope and safety

- `LIST UPS`, `LIST VAR` and `GET VAR`, with typed device/variable results.
- [Generic full-token GET and per-variable value arrays](docs/get-values.md), preserving empty and duplicate values.
- [Explicit C++ single-variable reads](docs/cpp-values.md), preserving UTF-8 with the fixed C++ word and reply-prefix rules.
- [Explicit C++ UPS, variable and command descriptions](docs/cpp-descriptions.md), returning the first UTF-8 value without executing commands.
- [C++ Device discovery and direct reads](docs/cpp-devices.md), binding a device name to one persistent Session and reusing the reviewed getters.
- [Read-only C++ Variable/Command children](docs/cpp-members.md), with parent identity, discovery and value/description reads.
- [Explicit Session reconnect](docs/reconnect.md), reusing the original target and existing objects without replaying requests or credentials.
- [Read-only C++ feature and tracking queries](docs/cpp-features.md), separating support from enabled state and preserving the empty-ID/result rules.
- [Independent byte-line IO](docs/line-io.md), for caller-framed queries, pipelined sends and raw reply consumption.
- [Public NUT endpoint parsing](docs/endpoints.md), with `split_ups_name` and `split_addr`, shared by the query, logging and monitoring CLIs.
- [NUT token-list helpers](docs/tokens.md), with exact token boundaries, unique insertion, capacity and callback rejection semantics.
- [UPS availability checks](docs/availability.md), preserving empty-list availability, first-line rejection, reusable sessions and post-BEGIN errors.
- [Explicit C++ UPS, variable, writable-variable and command name lists](docs/cpp-lists.md), with sorted unique names and [single-LIST error/cursor behavior](docs/cpp-list-recovery.md).
- [Explicit C++ single-UPS variable maps](docs/cpp-maps.md), retaining UTF-8 keys and complete ordered value arrays from one LIST.
- [Explicit C++ cross-UPS pipelines](docs/cpp-pipeline.md), with [consumed semantic-error handling](docs/cpp-recovery.md); raw cursor behavior and remaining recovery boundaries are documented.
- [All variable value arrays for one UPS](docs/batch-values.md), using one LIST request and a variable-to-values map.
- [Cross-UPS pipelined variable maps](docs/pipeline-values.md), with sorted device selection and complete-error omissions.
- `GET UPSDESC`, `GET DESC` and `GET TYPE` for descriptions and raw type metadata.
- `LIST RW` / `ENUM` / `RANGE`, `LIST CMD` and `GET CMDDESC` for read-only capability discovery.
- `GET NUMLOGINS`, `LIST CLIENT`, `VER`, `NETVER`, `PROTVER` and `HELP`.
- NUT CLI default: try unverified STARTTLS, allow plaintext when STARTTLS is refused.
- Explicit verified TLS using system roots or a PEM CA file.
- Optional paired `USERNAME` / `PASSWORD`, including plaintext as in official clients.
- Fresh connections for `Client` reads; explicit persistent `Session` with all the same reads.
- Session credentials, tracking, LOGIN/LOGOUT and serialized queries; no automatic reconnect or retry.
- Explicit Session SET VAR, INSTCMD, PRIMARY/MASTER and FSD; acceptance is distinct from completion.
- Native [upsc query CLI](docs/query-cli.md), with UPS/variable/consumer lists and single values; full CLI parity remains in progress.
- Native [upsrw/upscmd management CLIs](docs/admin-cli.md), with listing, prompts, control and tracking waits; remaining compatibility gaps are documented.
- Read-only [upslog](docs/upslog.md) supports ordered multi-target foreground sampling, shared append files, Unix SIGHUP rotation and SIGUSR1 sampling, wildcard discovery, legacy arguments, `NA`/reconnect handling and normalized HOST/PID formats.
- Secondary-only [upsmon monitoring core](docs/upsmon.md), with explicit configuration, extended status/recovery notifications, alarm text tracking, reconnects and direct-executable notifications; primary, critical decisions, shutdown actions and service management remain out of scope.
- Foreground [upssched scheduling core](docs/upssched.md), with AT matching, ordered timers, cancellation/fallback and direct-executable hooks; automatic daemonization, shell commands and power actions remain out of scope.
- Separate connection/read timeouts, optional whole-operation deadline, and bounded responses.
- NUT-style quoting and escaping, strict reply identity and list boundary checks.
- [NUT byte-response parsing and no-reply disconnect](docs/streaming.md); the separate `parse_line` utility retains UTF-8.

See [client control semantics and isolated validation](docs/controls.md). This is
not yet a complete NUT client. Controls and LOGIN are explicit authorized actions;
LOGIN changes the server consumer count, and FSD may trigger real monitors.
No request is used as a credential probe. Authentication creates temporary
server-side session state. Only use authorized endpoints and operations.

## Quick start

Install the [MoonBit native toolchain](https://www.moonbitlang.com/download/) with `moonc` 1.0.0-rc1 or later, a C compiler, and the OpenSSL and zlib development headers. The module depends on `moonbitlang/async@0.22.4`. Run `moonc -v` to check the compiler version. CI pins `1.0.0-rc1+3c0520448`.

From the checkout or unpacked module root, run the parser on a built-in response.
The first build resolves the dependencies.

```sh
moon run examples/parse --target native
```

Once Mooncakes lists **0.2.0**, run `moon add pangbit/moonnut@0.2.0` in a new
consumer module. Until then, use the checkout as a local workspace dependency.
For the older read-only SDK, use `moon add pangbit/moonnut@0.1.0` instead.
Import `pangbit/moonnut` in `moon.pkg`;
a package with `async fn main` must also import `moonbitlang/async`.

```mbt check
///|
test "decode a synthetic NUT response" {
  assert_eq(@moonnut.parse_line("VAR demo ups.status \"OL CHRG\""), [
    "VAR", "demo", "ups.status", "OL CHRG",
  ])
}
```

In a native async application, create `Client::new("ups.example.invalid")`, then
call `list_ups()`, `list_vars("demo")` or `get_var("demo", "ups.status")`. Values
remain strings; a status like `OL CHRG` must not be treated as a single enum value.
Each `Client` read opens a connection, optionally submits credentials using the selected
transport, and closes it including on failure. When upgrading from 0.1.0, pass
`security=Tls` to keep certificate verification: the 0.2.0 default does not
verify the server and allows plaintext if STARTTLS is refused. Version 0.2.0 provides
`connect()` and `with_session()` for [persistent sessions and tracking](docs/sessions.md).

```sh
# Only with authorization for the explicitly named target
moon run examples/query --target native -- ups.example.invalid 3493 --tls
moon run examples/query --target native -- ups.example.invalid 3493 --ca /path/to/ca.pem
```

`examples/query` reads optional `MOONNUT_USERNAME` and `MOONNUT_PASSWORD` from the
process environment. Do not put real credentials in commands, source, examples,
issues or Git. The example does not print credentials or raw errors. Applications
should use a credential provider appropriate to their deployment.

For three complete consumer workflows, fixture commands and expected results, see
[read-only use scenarios](docs/scenarios.md).
For metadata queries and an offline multi-flag status interpreter, see
[descriptions, types and status](docs/metadata.md).
For writable-variable options, separate ranges and command metadata, see
[read-only capability discovery](docs/discovery.md).

### Replay saved samples in a separate application

Version 0.2.0 includes a snapshot API and a power-event example.
Version 0.1.0 provides the original live reads (`list_ups`,
`list_vars`, and `get_var`). To try snapshot replay, run the following from
the checkout after the native quick start above has prepared the dependencies.

```sh
python3 scripts/packaged_snapshot_smoke.py
```

The script builds a local ZIP, compiles an independent MoonBit app against it
and replays five polls from files as the UPS goes on battery, reaches low battery,
repeats that status and returns online.
The app prints `ONBATT`, `LOWBATT` and `ONLINE`, one per line. For the same
app with your own saved listings, see the [standalone setup](docs/metadata.md#run-one-rule-on-live-and-saved-samples).
With prebuilt example binaries, use the [offline snapshot check](docs/scenarios.md#check-the-supplied-snapshots-offline).

## API choices

`Client::new` options:

| Option | Default | Meaning |
| --- | --- | --- |
| `port` | `3493` | TCP server port |
| `security` | `TryTls` | Unverified TLS attempt, plaintext on STARTTLS refusal |
| `username`, `password` | absent | Paired credentials; may be sent in plaintext |
| `connect_timeout_ms` | `10000` | DNS and connection deadline |
| `read_timeout_ms` | `5000` | Each transport read; also bounds TLS handshake |
| `timeout_ms` | absent | Optional whole Client read/callback deadline, or per Session request including lock wait |
| `max_line_bytes` | `65536` | Bytes before a line's LF delimiter |
| `max_response_bytes` | `4194304` | Maximum protocol bytes in one reply; reset between session requests |
| `max_rows` | `4096` | Rows in a list response |

`TryTls` matches the official NUT 2.8.4 CLI transport policy. It does not authenticate
the server, and a STARTTLS refusal permits plaintext credentials and queries.
A failed TLS handshake or transport read does not trigger fallback or retry.
Use `Tls` (`--tls`) or `TlsCaFile(path)` (`--ca FILE`) to require certificate and
hostname verification. `TlsUnverified` (`--tls-unverified`) requires encryption
without certificate verification. `Plaintext` (`--plaintext`) skips STARTTLS.
TLS protocol/cipher policy follows the underlying library. Timeout values now match
the C CLI constants, but backend timing, DNS/address retries, resource limits and
other behavior still have open entries in the acceptance matrix.

`NutError` distinguishes invalid arguments, malformed replies, canonical server
error codes, resource limits and premature EOF. Transport, TLS and timeout errors
from `moonbitlang/async` are propagated. A failed call closes its connection;
applications decide whether and when to retry. `Client` is opaque and has no
credential-bearing debug representation. Secret memory is not guaranteed to be zeroized.
The explicit `is_feature_enabled_cpp` compatibility query is an exception: its
`Protocol` error includes the valid UTF-8 state reply, as in the C++ reference.
Do not log that error for an untrusted server. `has_feature_cpp` also returns false
for transport and protocol failures, not only for unsupported features.

C++ LIST semantic errors intentionally retain the reference cursor. An open Session
may still contain old rows or END markers, so it does not prove response alignment
or fresh values. Use the ordinary C-profile APIs when strict failure cleanup is
required; do not mix raw line IO with typed requests while replies are outstanding.

## Protocol compatibility and references

- [RFC 9271](https://www.rfc-editor.org/rfc/rfc9271): informational UPS protocol description.
- [NUT network protocol](https://networkupstools.org/docs/developer-guide.chunked/net-protocol.html):
  practical `upsd` behavior and differences from RFC 9271.
- Compatibility tests use external clients from Network UPS Tools 2.8.4,
  including its PyNUT module 1.8.0. [NUT release](https://github.com/networkupstools/nut/tree/v2.8.4) · [PyNUT source](https://github.com/networkupstools/nut/blob/v2.8.4/scripts/python/module/PyNUT.py.in)

RFC 9271 describes mandatory authentication; historical NUT installations also
allow anonymous read-only queries. moonnut permits anonymous reads but respects
`ERR ACCESS-DENIED`; it does not claim the RFC's entire security/profile compliance.
`get_protocol_version()` explicitly supports `PROTVER`; other reads do not depend on it.

**Credential acknowledgment is not authentication proof.** NUT's `PASSWORD` command
stores a password for later commands that require authorization. A server can
reply `OK` to an incorrect password and still allow anonymous read-only queries,
as observed with NUT 2.8.4. moonnut propagates any server rejection, but successful
reads do not certify the credentials. It deliberately does not use `LOGIN` as a
password probe: NUT reserves that command for power-consumer/upsmon coordination.

NUT uses parseconf-style tokens, not JSON or shell syntax: backslash escapes the
next character, double quotes group tokens, single quotes do not, unquoted `=` is
a token and unquoted `#` starts a comment. The encoder also escapes `#` for older
NUT parsers. Typed GET requests quote only arguments containing an ASCII space;
scalar reads use the first value after the echoed prefix. See the
[GET compatibility record](docs/query-cli.md) for the tested subset and remaining
boundaries. LF and CRLF replies are accepted; physical newline continuation is
not supported. Network token replies use NUT's byte filtering and diagnostics;
the separate `parse_line` utility retains its UTF-8 contract.


## Development

Run `moon update` on a new checkout, then `python3 scripts/check_readonly.py` on Linux. The [scenario guide](docs/scenarios.md) describes the expected output.

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [License](LICENSE)
