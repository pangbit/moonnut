# C++ Device discovery and direct reads / 设备对象发现与直接读取

`Session::get_device_cpp`, `get_devices_cpp` and `has_device_cpp` now expose a
read-only `CppDevice` bound to that persistent Session. This closes a useful
part of matrix L15: discover once, retain the device name/parent, then reuse the
reviewed C++ getters on the same connection. It introduces no parser or mode.

## Reference and usage / 参考与用法

The fixed NUT 2.8.4 implementation distinguishes the base
[`Client` lookup/set methods](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L709)
from the overriding
[`TcpClient::getDevice`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L876).
The new lookup follows **TcpClient**: one raw-name `GET UPSDESC`; only canonical
`UNKNOWN-UPS` becomes an empty unbound handle. Other errors propagate. A success
with no description values is sufficient, unlike the description getter's
first-value requirement. The description probe is not cached.

`has_device_cpp` uses one `LIST UPS` and exact membership, including when its
local search key contains controls; it never sends the key. `get_devices_cpp`
uses one `LIST UPS`, returns unique nonempty names in UTF-8 byte order and binds
each without additional lookups. No results are cached between calls.

```mbt nocheck
let session = client.connect()
defer session.close()
let device = session.get_device_cpp("primary")
if device.is_ok() {
  let status = device.get_var_values("ups.status")
  let values = device.get_all_var_values()
}
```

| CppDevice method | Fixed Device method / existing delegate |
| --- | --- |
| `get_description` | `getDescription` → `get_ups_description_cpp` |
| `get_clients` | `getClients` → `get_device_clients_cpp` (sorted unique addresses) |
| `get_num_logins` | `getNumLogins` → `get_num_logins` (server login count) |
| `get_var_values` | `getVariableValue` → `get_var_values_cpp` |
| `get_all_var_values` | `getVariableValues` → `get_all_var_values_cpp` |
| `get_var_names` | `getVariableNames` → `get_var_names_cpp` |
| `get_rw_var_names` | `getRWVariableNames` → `get_rw_var_names_cpp` |
| `get_command_names` | `getCommandNames` → `get_command_names_cpp` |

These methods reject invalid handles locally with `NutError::InvalidDevice`, without
sending a request. Otherwise their values, encoding, errors, limits and cleanup
are those of the existing delegates. In particular, selected LIST semantic
errors propagate without closing or draining; queued old rows/END can still
shift later reads, as documented in [single-LIST errors](cpp-list-recovery.md).

## Lifetime and remaining scope / 生命周期与剩余范围

`get_name`, `get_session` and `is_ok` are local. As in
[`Device`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1457),
validity means parent binding plus a nonempty name, not socket health or current
server availability. A handle remains valid after explicit Session close, while
reads then fail with the existing connection error. Dropping a handle does not
close the Session. Equality uses the exact name and Session identity; two
missing empty handles compare equal.

MoonBit holds a strong Session reference; NUT stores a non-owning Client pointer.
Use explicit close/with_session. [Same-target explicit reconnect](reconnect.md)
now has separate evidence for preserving the original Session/object binding.
Parent destruction/dangling pointers, other reconnect/target-change combinations,
cross-parent ordering/operators and C ABI/ownership are not claimed equivalent. Discovery arrays preserve a
single parent's name-set order; map key iteration still differs from std::map.

The remaining read-only inventory keeps L14 lifecycle/state gaps, L23 PyNUT
availability and L06–L13 low-level/utility mappings open. L19 feature/tracking
reads now have [separate evidence](cpp-features.md); setters and wider boundaries
remain open. L15 Variable/Command child reads have [separate evidence](cpp-members.md).
Their full identity/lifetime and ABI boundaries remain open. Monitoring
families and other matrix entries are retained. Missing first fields, malformed
ERR/invalid bytes, wider recovery, limits and full IO/TLS are not closed here.
Device login/control wrappers are also still missing; this group only reads.

TLS/credential policy is unchanged: default TryTls attempts unverified TLS and
permits plaintext fallback on STARTTLS refusal, including configured credentials.
Explicit `Tls`/`--tls` requires verification. These tests use plaintext loopback.

## 中文

Device 绑定到设备名称及持久 Session。名称和描述可通过该对象读取，会话显式重新连接后仍可沿用原对象。
