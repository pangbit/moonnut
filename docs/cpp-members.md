# Read-only C++ child objects / C++ 只读子对象

`CppDevice` now discovers `CppVariable` and `CppCommand` objects for a complete
normal read path: lookup or enumerate, retain the parent/name, then read values
or descriptions through the C++ getters. No variable setter, command
execution, global mode or recovery mechanism is added.

## Reference and API / 参考与接口

The fixed NUT 2.8.4 public
[`Device` factories](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1568)
delegate membership to `Client::hasDeviceVariable` / `hasDeviceCommand` and names
to the existing LIST methods. TcpClient does not override these membership
methods. Each lookup performs one complete LIST, then compares the requested
name exactly; the lookup key is not a request argument. Collections perform one
LIST each and bind its sorted unique names without extra per-name queries.

| moonnut API | Fixed public interface / request |
| --- | --- |
| `Session::has_var_cpp`, `has_command_cpp` | Client `hasDeviceVariable`, `hasDeviceCommand` / LIST VAR or CMD |
| `CppDevice::get_variable`, `get_variables` | Device `getVariable`, `getVariables` / LIST VAR |
| `CppDevice::get_rw_variables` | Device `getRWVariables` / LIST RW, no SET |
| `CppDevice::get_command`, `get_commands` | Device `getCommand`, `getCommands` / LIST CMD |
| `CppVariable::get_value` | Variable `getValue` → existing `get_var_values_cpp` |
| `CppVariable::get_description` | Variable `getDescription` → existing `get_var_description_cpp` |
| `CppCommand::get_description` | Command `getDescription` → existing `get_command_description_cpp` |

```mbt nocheck
let device = session.get_device_cpp("primary")
let variable = device.get_variable("ups.status")
if variable.is_ok() {
  let values = variable.get_value()
  let description = variable.get_description()
}
let commands = device.get_commands()
// Commands expose names/descriptions, never execution.
```

Missing children return empty names with no parent. `get_name`, `get_device`
and `is_ok` are local. Empty names present in a list remain bound: `is_ok` is
false, but their getters still send the empty name, like the actual reference
[Variable/Command implementations](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1683).
No list values/descriptions are cached; reads use the original Session.

## Identity and lifetime / 身份与生命周期

Child equality compares the exact name and **that particular parent Device
handle**, not Device value equality. Two separately looked-up devices with the
same name/Session compare equal as devices, but their same-named children do not.
A private per-handle reference retains this distinction; aliases share it.
Missing empty children compare equal. Collections retain one parent's UTF-8
byte name-set order, including empty names; no cross-parent Compare API is added.

A MoonBit `Map` can use a `CppDevice` or `CppVariable` directly as a key.
For example, a poller can keep a `Map[CppVariable, String]` of previous readings
and look up the value before calling `variable.get_value()` again. Keep the
parent device handle when rediscovering its variables. MoonBit map lookups use
the handle equality above. NUT 2.8.4 ordered C++ maps compare handle names, so
a C++ poller that tracks the same variable name on multiple UPSes should keep
a separate variable map per device.

轮询时可用设备或变量句柄作 MoonBit `Map` 的键。同一父句柄再次查到的变量可以取回上次读数；
不同父句柄下的同名变量可分别保存。

Validity means parent binding plus a nonempty child name. It does not inspect
the Session or server availability, so valid children remain valid after close;
reads then use the closed Session. MoonBit retains the parent and Session,
whereas C++ stores non-owning pointers. Dropping a child does not close its
parent connection. [Explicit same-target reconnect](reconnect.md) now has
separate evidence for retaining the original Session and parent identity.
Explicit C++ value-copy/reassignment, dangling-pointer or destructor effects,
other reconnect combinations, C ABI/ownership and other compiler or
backend identity profiles are not claimed reproduced. No unsafe lifetime model
is introduced.

An unbound child's reference getter dereferences its null parent without a
guard. This path was **not run**. Moonnut locally raises `InvalidVariable` or
`InvalidCommand` instead, covered only by native local regressions. This is an
explicit language/API difference, not an official passing error comparison.
Factories on invalid devices retain the existing `InvalidDevice` guard.

Getter encoding, UTF-8 values, first-description value, errors and cleanup are
the existing C++ profile. Selected LIST semantic errors propagate without partial
objects, LOGOUT or draining. Queued rows/END may still shift subsequent reads;
the [single-LIST cursor limits](cpp-list-recovery.md) remain. Map key order,
missing first fields/description values, malformed ERR/invalid bytes, wider
recovery and full IO/TLS remain open. Write/control wrappers are still missing.

Default TryTls remains unverified TLS with plaintext fallback on STARTTLS
refusal, including configured credentials. Explicit `Tls`/`--tls` requires
verification. These comparisons use only plaintext loopback mocks.

## 中文

通过 Device 获取的 Variable 和 Command 保留所属会话。读取描述或变量值时会使用该会话当前连接的服务端。
