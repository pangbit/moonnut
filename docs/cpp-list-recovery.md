# Single C++ LIST semantic errors / 单次 C++ LIST 协议错误

The five existing C++ getters (`get_ups_names_cpp`, `get_var_names_cpp`,
`get_rw_var_names_cpp`, `get_command_names_cpp`, `get_all_var_values_cpp`) now
follow the selected complete-line error behavior of fixed NUT 2.8.4's
[`list` and `parseList`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1209).
This changes their private shared LIST reader, adding no public API or mode.

- Canonical ERR before or after BEGIN and complete-line BEGIN/END/row-prefix
  failures **propagate to the caller**. No partial name set or map is returned.
  The Session stays open, without implicit LOGOUT or END scanning. Unlike the
  [aggregate](cpp-recovery.md), a single getter has no per-device catch/omission.
- Later requests start at the literal current cursor. Old rows or END can be
  consumed instead of their own replies. An old row whose prefix matches a later
  GET can even look like a successful value; the open socket proves no alignment.
- Fresh Client calls still close their local session in `with_session` after
  success or failure. That local close sends no LOGOUT for these semantic errors.
  Explicit `disconnect`/`logout` and the original C-profile APIs keep their policy.

One saved map failure sends `begin LIST VAR demo`, followed by
`VAR demo ups.status OL` and `END LIST VAR demo`. The map getter rejects BEGIN.
Two subsequent `GET VAR demo ups.status` calls receive **no new mock replies**:
the first returns `["OL"]` from the queued row, the second reports `Invalid
response` from END. Both clients remain locally connected. This is official
observed cursor behavior, not automatic recovery, draining or fresh-value proof.

IO/EOF/timeouts/cancellation, limits, UTF-8 decoding and error-code validation
failures still propagate with local cleanup. Targeted local tests cover an
unterminated ERR followed by EOF, row limit, invalid UTF-8 name and `ERR lowercase`.
These tests do not establish reference IO/invalid-byte/malformed-ERR parity.
Other malformed prefixes can be classified as frame failures. Missing first row
fields retain the existing local guard after a complete list; unchecked reference
indexing is not run. Map key iteration, wider recovery and full IO/TLS stay open.

TLS/credential policy is unchanged: default TryTls attempts unverified TLS and
accepts plaintext fallback on STARTTLS refusal, including configured credentials.
Explicit `Tls`/`--tls` requires verification. Tests use plaintext loopback only.

## 中文

完整读取一个错误行后，下一次查询从当前游标继续。遗留的列表行会影响后续读取；需要全新读取位置时可重新连接。
