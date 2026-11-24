# C++ description getters / C++ 描述读取

The explicit C++ getter group now includes these Client and Session methods:

| moonnut method | Fixed NUT 2.8.4 public C++ method | Result |
| --- | --- | --- |
| `get_ups_description_cpp(ups)` | [`getDeviceDescription`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L908) | first `UPSDESC` value |
| `get_var_description_cpp(ups, name)` | [`getDeviceVariableDescription`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L939) | first `DESC` value |
| `get_command_description_cpp(ups, command)` | [`getDeviceCommandDescription`](https://github.com/networkupstools/nut/blob/541c2ecf0b2ec33dadb9f40b16acbe39042bd103/clients/nutclient.cpp#L1044) | first `CMDDESC` value |

Each reference method calls `get(...)[0]`. The fixed public C++ header has no
corresponding TYPE getter; we do not invent one. `get_var_type` retains its C
protocol behavior. Reading a command description never submits `INSTCMD`.

The group shares the [C++ values path](cpp-values.md): raw name
concatenation after control validation, byte- and case-sensitive reply prefixes,
and independent `explode` word rules. UTF-8, `#`, `=`, tabs, quotes and backslashes
retain that profile. No global connection mode is introduced, and existing C
description/value getters keep their behavior.

Descriptions are strings: the first returned value is used, including an empty
string, and additional values are ignored. `UPSDESC` with an empty name sends
`GET UPSDESC` without a trailing parameter space, as C++ `get` does. The mock
comparison tests this construction; it does not claim a real upsd accepts an
empty UPS name or quoted raw names. Placeholder text is returned verbatim.

When the complete reply has no value, moonnut raises
`Protocol("missing C++ GET value")` instead of reproducing unchecked C++ vector
indexing. That is a native-only local-policy test, not an official pass or a
closed missing-value difference. Complete canonical ERRs still raise `Server`;
consumed complete replies leave the explicit Session usable. Locking, limits,
deadlines, incomplete-read cleanup, TLS and credentials follow existing policy.

```mbt nocheck
let client = Client::new("ups.example.invalid", security=Tls)
let ups_description = client.get_ups_description_cpp("primary")
let variable_description = client.get_var_description_cpp("primary", "ups.model")
let command_description = client.get_command_description_cpp("primary", "test.battery.start")
```

The extra query example adds `--ups-desc-cpp UPS`, `--desc-cpp UPS VARIABLE` and
`--cmd-desc-cpp UPS COMMAND`. Each prints a JSON string in either output mode.
The example's generic error output remains separate from the native adapter's
exception text; the raw records retain that difference.

```sh
moon run examples/query --target native -- ups.example.invalid 3493 --tls --cmd-desc-cpp primary test.battery.start
```

Default transport still tries unverified TLS and permits plaintext fallback on
STARTTLS refusal, including configured credentials. Explicit `--tls` requires
verification.
## 中文

设备、变量和命令的 C++ 风格描述接口读取回复中的首个值。描述可以为空，变量的当前值需要单独读取。
