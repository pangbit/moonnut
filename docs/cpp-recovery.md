# C++ aggregate semantic errors / C++ 聚合协议错误

The existing `Client`/`Session::get_multi_ups_var_values_cpp` now follows the
selected complete-line error handling of fixed NUT 2.8.4
[`TcpClient::getDevicesVariableValues`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L966)
and [`parseList`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1224).
No new public getter or global mode is introduced.

- A canonical ERR anywhere in a list, an incorrect whole BEGIN/END frame or a
  wrong row prefix omits that device, discarding its partial rows. Previously
  successful device maps survive; if none succeeded, raise `NoDeviceData`
  (reference `"Invalid device"`). The aggregate does not send LOGOUT for these
  consumed semantic errors and leaves the connection open.
- The next device starts at the **current raw cursor**. There is no search for
  END, drain, retry, reconnect or resynchronization. Normal request ordering,
  UTF-8 words and map projection remain as in the [pipeline](cpp-pipeline.md).
- The same rule applies when the failed device is last. If no old lines remain,
  a later GET reads its own reply. If old lines remain, it can read those instead,
  fail prefix validation, and leave the connection open, just like the reference.
  Local `isConnected`/`!is_closed()` is socket state, not proof of a drained or
  healthy peer connection.

For example, after `ERR DATA-STALE` in alpha, an extra `END LIST VAR alpha` is
read as beta's invalid BEGIN. The aggregate has no successful maps and reports
`Invalid device`. Subsequent GETs then consume beta's queued BEGIN and row,
both reporting `Invalid response` while the socket remains open. Read subsequent replies from the current cursor.

Default TryTls still attempts unverified TLS and accepts plaintext fallback on
STARTTLS refusal, including configured credentials. Explicit `Tls`/`--tls`
requires verification.
## 中文

持久会话按实际读取位置继续处理回复。聚合查询发生协议错误后，调用方需要考虑连接中是否仍有尚未消费的列表行。
