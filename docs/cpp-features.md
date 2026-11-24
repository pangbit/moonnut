# Read-only C++ feature and tracking queries / C++ 只读能力与追踪查询

These Session methods implement the fixed NUT 2.8.4 public read interfaces,
without changing feature state or submitting a task. They use the existing C++
single-line exchange, lock, timeout, response budget and incomplete-read cleanup.
Existing `get_tracking()` and `get_tracking_status()` keep their C-profile behavior.

| moonnut method | Fixed public C++ interface | Result |
| --- | --- | --- |
| `has_feature_cpp(name)` | `Client::hasFeature` | true if reading state succeeds; ON and OFF both mean supported |
| `is_feature_enabled_cpp(name)` | `TcpClient::isFeatureEnabled` | exact ON → true, OFF → false; canonical ERR and other state lines raise |
| `get_tracking_status_cpp(id)` | `TcpClient::getTrackingResult` | existing `TrackingStatus`, with the C++ rules below |

Reference: [feature probing](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L774),
[tracking/state reads](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1137)
and [public declarations](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.h#L353).

```mbt nocheck
if session.has_feature_cpp("TRACKING") {
  let enabled = session.is_feature_enabled_cpp("TRACKING")
  // An existing ID can be read without submitting any operation.
  let result = session.get_tracking_status_cpp(existing_id)
}
```

## Support, state and errors / 支持、状态与错误

Each feature query sends `GET ` plus the original feature name, with no version
heuristic, quoting or cached state. A successful OFF reply still means support.
`has_feature_cpp` catches query errors, including transport errors and a closed
Session, and returns false. Thus false alone is not proof of missing support.
Async cancellation propagates rather than being turned into false. Existing
control-character guards reject request injection locally; this safe boundary
is not a reference comparison of raw control-character names.

`is_feature_enabled_cpp` preserves canonical server error codes and uses
`NutError::Protocol("Unknown feature result " + reply)` for other valid UTF-8
state replies. It consumes a complete empty line as an unknown state, not EOF.
Like the reference, it keeps CR before LF, so ON followed by CR is not exact ON.
Consumed state errors leave the connection open; no automatic resynchronization
or retry is added. Error enum/class ABI equivalence is not claimed.

## Tracking outcomes / 追踪结果

| Input / complete reply | `TrackingStatus` / C++ result |
| --- | --- |
| empty ID | Success / SUCCESS, without any IO or connection-state check |
| PENDING | Pending / PENDING |
| SUCCESS | Success / SUCCESS |
| ERR UNKNOWN | Unknown / UNKNOWN |
| ERR INVALID-ARGUMENT | InvalidArgument / INVALID_ARGUMENT |
| every other complete reply | Failed / FAILURE, including ERR FAILED, other ERR, empty text or SUCCESS followed by CR |

Nonempty IDs are concatenated raw after control validation; transport failures
still raise. A complete unrecognized line is a result, not a parsing exception.
This differs from `get_tracking_status`, which keeps its existing encoder and
raises on other server/protocol errors. An already obtained, closed Session can
return Success for an empty ID. This shortcut does not prove a task ran or that
the connection/server is healthy; it follows the reference's empty-receipt rule.

Both requests are read-only in the fixed server:
[GET dispatch](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/server/netget.c#L273)
reads state or calls [tracking_get](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/server/upsd.c#L1314),
which does not create, update or delete entries. A real result read may require
tracking already enabled; these methods never enable it.
## 中文

只读特性接口分别用于查询服务端支持的功能、当前启用状态和已有跟踪标识的结果。
