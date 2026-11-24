# Client control requests / 客户端控制请求

The explicit `Session` now exposes the remaining five control commands. This is
one part of P4, not full NUT client or CLI equivalence. These APIs are available
on an existing session so credentials and tracking belong to the same connection.
Nothing sends LOGIN, changes tracking, waits for completion or retries implicitly.

| API | Request | Successful reply |
| --- | --- | --- |
| `set_var(ups, name, value)` | SET VAR | `CommandReceipt` |
| `execute_command(ups, command, parameter?)` | INSTCMD | `CommandReceipt` |
| `primary(ups)` | PRIMARY | OK PRIMARY-GRANTED |
| `master(ups)` | MASTER | OK MASTER-GRANTED |
| `fsd(ups)` | FSD | OK FSD-SET |

`CommandReceipt::Accepted` means upsd returned OK. `Tracked(id)` means it returned
OK TRACKING with a nonempty ID. **Neither means completion.** Use the existing
`get_tracking_status(id)` on a tracking-enabled session to inspect Pending,
Success, Unknown, InvalidArgument or Failed. Success is the driver's reported
result, not independent evidence of a physical effect. Other server errors still
raise `NutError::Server`; malformed acknowledgements raise `Protocol`.

Values stay strings; ENUM, RANGE, length and permission checks belong to the
reference upsd and driver. The library does not substitute strict numeric parsing
for upstream behavior. An omitted command parameter and an explicitly empty one
produce distinct client requests. Every argument uses NUT quoting/escaping;
control characters are rejected before sending.

A disconnect, cancellation or timeout after dispatch leaves the operation's
outcome uncertain and closes that session. The client never reconnects or repeats
it automatically. A malformed complete acknowledgement can also leave the
operation uncertain even though its response line was consumed. Repeating a
control request is a new action, not a recovery mechanism.

PRIMARY and MASTER are explicit permission checks with different reply text in
NUT 2.8.4. They do not register a consumer or silently fall back to each other.
FSD sets upsd's forced-shutdown flag; real monitoring clients may act on it. The
library does not interpret FSD acknowledgement as a device or host shutdown.

## 中文

Accepted 表示收到 upsd 的 OK；Tracked(id) 表示带 ID 的接收确认，二者都不是完成。
调用 get_tracking_status 查询五种结果。Success 仅表示驱动报告成功，不是实际电源
动作的独立证据。值保留字符串；权限、长度、ENUM/RANGE 校验交给 upsd/驱动。
无参数与显式空参数在客户端请求中区分；控制字符在发送前拒绝。

请求发送后断线、取消或超时意味着结果可能不确定，会话关闭且不自动重发。完整但畸形的
确认也可能使结果不确定；再次调用是一次新动作。PRIMARY/MASTER 只是权限检查，不登记
消费者或自动回退别名。FSD 设置 upsd 标记，真实监控程序可能据此触发关机。

真实 upsd 对照也证实：RANGE 按整数前缀检查，102tail 可通过第二个区间并原样转发；
INSTCMD 参数外围引号在 upsd 转发时丢失，空参数会折叠，多词参数可能被驱动分成多个参数
并拒绝；FSD 仅在服务端修饰状态，驱动本身仍为 OL；官方 upscmd 等待得到 ERR FAILED
仍退出 0。这些均列入隔离对照，不把 ACK 或退出 0 当作设备完成。

C++ 别名回退、多值 setter、等待便捷 API、全部管理 CLI 仍未对齐。moonnut 参数接口表示
一个协议参数，官方 upscmd 原始 argv 拼接的差异另留 C11 验收；C++ executeDeviceCommand 同样原样拼接参数，L17 保留差异。默认仍为用户选择的官方
TRYSSL 行为，可能明文传输凭据；需要验证时显式使用 Tls/TlsCaFile。禁止真实 UPS 控制，
不发布 Mooncakes，完整目标及未验项继续保留在矩阵。
