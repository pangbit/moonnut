# moonnut

[English](README.mbt.md)

面向 **MoonBit native** 的小型 NUT upsd 客户端，独立实现、个人维护、
Apache-2.0 开源，提供读取、显式会话和客户端控制请求。最终目标为完整 NUT 客户端能力，不实现服务端或 UPS 驱动。
相关入口见[兼容范围](docs/parity-matrix.md)和[可复现场景](docs/scenarios.md)。

## 功能与安全边界

- `LIST UPS`、`LIST VAR`、`GET VAR`，返回设备和变量结构。
- [通用完整 GET 回复与单变量多值数组](docs/get-values.md)，保留空值、重复和顺序。
- [明确的 C++ 单变量读取](docs/cpp-values.md)，按固定 C++ 分词及回复前缀规则保留 UTF-8。
- [明确的 C++ UPS、变量和命令描述](docs/cpp-descriptions.md)，读取 UTF-8 首值，不执行命令。
- [C++ 设备对象发现和直接读取](docs/cpp-devices.md)，绑定原持久 Session 并委托已审 getter。
- [C++ 变量/命令只读子对象](docs/cpp-members.md)，提供父对象身份、发现和已审值/描述读取。
- [显式 Session 重连](docs/reconnect.md)，复用原目标和对象，不自动重发请求或凭据。
- [C++ feature 与 tracking 只读查询](docs/cpp-features.md)，区分支持和启用状态，保留空 ID 与结果语义。
- [独立字节行 IO](docs/line-io.md)，支持调用方组帧、先发多条查询及逐行读取原文。
- [公开 NUT 地址解析](docs/endpoints.md#中文)，提供 `split_ups_name` 和 `split_addr`，由查询、日志和监控 CLI 统一复用。
- [NUT 状态 token 工具](docs/tokens.md#中文)，支持完整 token 边界、唯一添加、容量和回调拒绝语义。
- [UPS 可用性查询](docs/availability.md#中文)，保留空表可用、首行拒绝、连接复用及 BEGIN 后错误传播。
- [明确的 C++ UPS、变量、可写变量和命令名称列表](docs/cpp-lists.md)，排序去重，含[单次 LIST 错误及游标行为](docs/cpp-list-recovery.md)。
- [明确的 C++ 单 UPS 变量映射](docs/cpp-maps.md)，一次 LIST 保留 UTF-8 键及完整有序值数组。
- [明确的 C++ 跨 UPS 流水线](docs/cpp-pipeline.md)，含[完整行协议错误处理](docs/cpp-recovery.md)；记录真实游标行为与其余恢复边界。
- [单 UPS 全变量多值映射](docs/batch-values.md)，一次 LIST 请求读取全部变量值数组。
- [跨 UPS 变量流水线读取](docs/pipeline-values.md)，排序去重后先发全部请求，省略完整错误对应的设备。
- `GET UPSDESC`、`GET DESC`、`GET TYPE`，读取描述及原始类型元信息。
- `LIST RW` / `ENUM` / `RANGE`、`LIST CMD`、`GET CMDDESC`，只读发现变量选项、范围和命令。
- `GET NUMLOGINS`、`LIST CLIENT`、`VER`、`NETVER`、`PROTVER`、`HELP`。
- 默认与官方 CLI 一致：尝试不验证证书的 TLS，STARTTLS 被拒绝时允许明文。
- 显式验证 TLS 可用系统根证书或指定 PEM CA 文件。
- 可选成对提交 `USERNAME` / `PASSWORD`，与官方客户端一样允许明文。
- `Client` 读取各自独立连接；显式 `Session` 可在同一连接执行所有读取。
- 会话支持独立提交凭据、tracking、LOGIN/LOGOUT 及请求串行化，不自动重连或重试。
- 显式 Session 支持 SET VAR、INSTCMD、PRIMARY/MASTER、FSD；区分接受与完成。
- 原生 [upsc 查询 CLI](docs/query-cli.md#中文)，提供设备、变量、消费者列表及单值读取；完整一致性仍在推进。
- 原生 [upsrw/upscmd 管理 CLI](docs/admin-cli.md#中文)，提供列表、提示、操作和等待；未完成的一致性边界仍明确列出。
- 只读 [upslog](docs/upslog.md#中文) 支持有序多 UPS 前台采样、共享追加文件、Unix SIGHUP 日志轮转与 SIGUSR1 即时采样、通配符发现、legacy 参数、NA/重连及归一化 HOST/PID 格式。
- 仅 secondary 的 [upsmon 监控核心](docs/upsmon.md#中文)，支持显式配置、扩展状态/恢复通知、报警文本跟踪、重连及直接可执行通知；primary、临界判定、关机动作和服务管理不在范围内。
- 前台 [upssched 调度核心](docs/upssched.md#中文)，支持 AT 匹配、有序定时器、取消/回退及直接可执行钩子；自动后台化、shell 命令和电源动作不在范围内。
- 分别设置连接和读取超时，整体截止时间可选；保留行长、响应字节和行数限制。
- 支持 NUT 引号和转义规则，校验响应标识及列表边界。
- [网络回复按 NUT 字节分词、断开不等回复](docs/streaming.md)；独立 `parse_line` 工具仍支持 UTF-8。

详见[控制请求语义与隔离验证](docs/controls.md#中文)。当前不是完整 NUT 客户端。
控制与 LOGIN 均为显式授权动作；LOGIN 改变服务端消费者计数，FSD 可能触发真实监控程序。
不会以这些请求探测凭据。认证也会创建临时会话状态；只使用已获授权的端点和操作。

变量候选值、独立范围及命令查询的 API、示例与验证边界见[只读能力发现](docs/discovery.md#中文)。

## 快速开始

安装 [MoonBit native 工具链](https://www.moonbitlang.com/download/)（`moonc` 1.0.0-rc1 或更新版本）、C 编译器，以及 OpenSSL 和 zlib 的开发头文件。模块依赖 `moonbitlang/async@0.22.4`。运行 `moonc -v` 可核对编译器版本。CI 固定使用 `1.0.0-rc1+3c0520448`。

在源码或解包后的模块根目录运行以下命令，解析内置响应。首次构建会解析依赖，
解析示例本身不建立网络连接。

```sh
moon run examples/parse --target native
```

Mooncakes 上架 **0.2.0** 后，在新的应用模块中运行 `moon add pangbit/moonnut@0.2.0`。
上架前可将本地源码作为 workspace 依赖。如果需要旧版只读 SDK，请使用
`moon add pangbit/moonnut@0.1.0`。在 `moon.pkg` 导入 `pangbit/moonnut`。含 `async fn main` 的包
还需导入 `moonbitlang/async`。

原生异步应用中创建 `Client::new("ups.example.invalid")`，然后调用
`list_ups()`、`list_vars("demo")`、`get_var("demo", "ups.status")`。
变量值保留为字符串，例如 `OL CHRG` 不能当成单一枚举值。
每次 `Client` 读取独立建立连接，按所选传输提交凭据并在结束/失败时关闭。
从 0.1.0 升级时，如要保留证书验证，请显式传入 `security=Tls`：
0.2.0 的默认策略不验证服务端，且在 STARTTLS 被拒绝时允许明文。0.2.0 还可以通过
`connect()` 或 `with_session()` 使用[持久会话与 tracking](docs/sessions.md)。

```sh
# 仅针对已授权且明确指定的服务器
moon run examples/query --target native -- ups.example.invalid 3493 --tls
moon run examples/query --target native -- ups.example.invalid 3493 --ca /path/to/ca.pem
```

查询示例从进程环境读取可选 `MOONNUT_USERNAME`、`MOONNUT_PASSWORD`，不会输出凭据或
原始错误。不要把真实凭据写进命令、源码、示例、问题单或 Git；实际应用应使用适合其
部署环境的凭据提供方式。

三个完整使用场景、回环复现命令及预期结果见[只读使用场景](docs/scenarios.md#中文)。
元信息查询与离线多标记状态解释示例见[描述、类型与状态](docs/metadata.md#中文)。

### 在独立应用中回放已保存的采样

0.2.0 包含快照 API 和供电事件示例。0.1.0 提供最初的实时读取
接口 `list_ups`、`list_vars` 和 `get_var`。用上方快速开始准备好 native 依赖后，
可在源码目录运行以下命令体验快照回放。

```sh
python3 scripts/packaged_snapshot_smoke.py
```

脚本生成本地 ZIP，在仓库外用它编译一个 MoonBit 应用，再从文件依次读入市电、
转为电池供电、低电量、重复低电量和恢复市电五帧采样。应用逐行输出 `ONBATT`、`LOWBATT` 和 `ONLINE`。
使用自己保存的清单时，可按[独立应用步骤](docs/metadata.md#run-one-rule-on-live-and-saved-samples)运行。
已有示例可执行文件时，可直接运行[离线快照检查](docs/scenarios.md#check-the-supplied-snapshots-offline)。

## API 约定

`Client::new` 参数：

| 参数 | 默认值 | 含义 |
| --- | --- | --- |
| `port` | `3493` | TCP 端口 |
| `security` | `TryTls` | 尝试不验证证书的 TLS，STARTTLS 拒绝后明文 |
| `username`、`password` | 无 | 成对提供，可能明文发送 |
| `connect_timeout_ms` | `10000` | DNS 与连接截止时间 |
| `read_timeout_ms` | `5000` | 每次传输读取，也用于 TLS 握手 |
| `timeout_ms` | 无 | Client 读取/回调总截止，或 Session 含锁等待的单次请求截止 |
| `max_line_bytes` | `65536` | 一行 LF 分隔符之前的最大字节数 |
| `max_response_bytes` | `4194304` | 每个响应的最大协议字节数；会话请求之间重置 |
| `max_rows` | `4096` | 列表最大行数 |

`TryTls` 与 NUT 2.8.4 官方 CLI 传输策略一致：不验证服务端身份，STARTTLS 被拒绝时
允许明文凭据和查询；握手失败或传输错误不会回退或重试。选择 `Tls`（`--tls`）或
`TlsCaFile(path)`（`--ca FILE`）可强制验证证书及主机名。`TlsUnverified`
（`--tls-unverified`）强制加密但不验证证书；`Plaintext`（`--plaintext`）跳过 STARTTLS。
TLS 版本/算法沿用底层库。
连接/读取默认秒数已按 C CLI 常量调整，但 DNS/地址重试、后端计时、资源上限等仍待逐项对照。

`NutError` 区分非法参数、错误响应格式、规范的服务端错误码、资源超限和提前 EOF。
网络、TLS、超时错误保留 `moonbitlang/async` 错误。失败后由应用决定是否及何时重试。
`Client` 不公开内部字段，也没有携带凭据的调试输出；不保证秘密内存被安全清零。
明确的 `is_feature_enabled_cpp` 兼容查询是例外：其 `Protocol` 错误按 C++ 参考
包含有效 UTF-8 状态响应，不要针对不可信服务端记录该错误。`has_feature_cpp`
遇到传输或协议失败也会返回 false，不仅表示不支持。

C++ LIST 语义错误刻意保留参考游标。Session 打开时仍可能存在旧数据行或 END，
因此不证明响应对齐或值新鲜。需要严格失败清理时使用普通 C-profile API；
有未读响应时，不要混用原始行 IO 与类型化请求。

## 协议差异与对照项目

- [RFC 9271](https://www.rfc-editor.org/rfc/rfc9271)：信息类 UPS 协议描述。
- [NUT 网络协议文档](https://networkupstools.org/docs/developer-guide.chunked/net-protocol.html)：
  实际 `upsd` 行为及与 RFC 的差异。
- 兼容性测试调用 Network UPS Tools 2.8.4 的外部客户端，包括其中的 PyNUT 1.8.0 模块。[NUT 发行版本](https://github.com/networkupstools/nut/tree/v2.8.4) · [PyNUT 源码](https://github.com/networkupstools/nut/blob/v2.8.4/scripts/python/module/PyNUT.py.in)

RFC 9271 描述强制认证，但历史 NUT 部署允许匿名只读查询。moonnut 允许匿名查询，
遵守 `ERR ACCESS-DENIED`，不宣称符合 RFC 的全部安全要求。
`get_protocol_version()` 显式支持 `PROTVER` 别名；其他读取不依赖它。

**凭据接收确认不是认证证明。** NUT 的 `PASSWORD` 命令只是保存密码，供后续需要授权
的命令使用。服务端可能对错误密码返回 `OK`，随后仍允许匿名只读查询，NUT 2.8.4
实测即为如此。moonnut 会传播服务端明确返回的拒绝，但读取成功不证明密码正确。
不会为探测密码而使用 `LOGIN`，因为 NUT 将该命令用于供电设备消费者与 upsmon 协调。

NUT 使用 parseconf 风格，不是 JSON 或 shell：反斜杠转义下一个字符，双引号分组，
单引号不分组；未加引号的 `=` 独立成词，`#` 开始注释。编码器也会转义 `#`，
兼容旧解析器。typed GET 参数仅在含 ASCII 空格时加外层引号，标量取回显前缀后的
首个值；已验范围和剩余边界见[GET 对照记录](docs/query-cli.md)。接受 LF 和 CRLF，
不支持物理换行续行。网络 token 回复遵循 NUT 字节过滤与诊断；独立 `parse_line`
工具保留 UTF-8 契约。


## 开发验证

在新检出目录运行 `moon update`，然后在 Linux 上运行 `python3 scripts/check_readonly.py`。[场景指南](docs/scenarios.md)列出各项预期输出。

[贡献指南](CONTRIBUTING.md) · [安全说明](SECURITY.md) · [许可证](LICENSE)
