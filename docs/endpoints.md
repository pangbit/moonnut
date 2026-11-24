# NUT endpoint parsing / NUT 地址解析

The root package exposes two pure MoonBit parsers corresponding to selected
`upscli_splitname` and `upscli_splitaddr` behavior in NUT 2.8.4. They do not open a
connection, resolve DNS or require a NUT executable.

## Public API

```moonbit
let ups = @moonnut.split_ups_name("demo@[::1]:3494")
// ups.name == "demo", ups.host == "::1", ups.port == 3494

let host = @moonnut.split_addr("example.org")
// host.host == "example.org", host.port == 3493
```

`split_ups_name` returns an `UpsEndpoint` with `name`, `host` and `port`.
`split_addr` returns a `HostEndpoint` with `host` and `port`. Both are immutable
public value types with `Eq` and `Debug` implementations. Invalid definitions raise
`NutError.InvalidArgument`; no partially allocated C-style result is exposed.

Supported selected behavior:

- A bare UPS name defaults to `localhost:3493`; a bare host defaults to port 3493.
- Hostnames and bracketed IPv6 literals are supported, including an explicit port.
- Port parsing follows the selected `strtol` prefix rules: leading C whitespace and
  a sign are accepted, decimal digits are required, and trailing text is ignored.
  Ports must be in 1–65535.
- A non-colon suffix after a bracketed host is ignored, as in the reference.
- Selected C `strtok` behavior is retained; for example, `split_addr(":3493")`
  returns host `3493` and port 3493 rather than an empty host.
- `@` inside the address passed to `split_addr` does not change the returned host.

The public API does not reproduce C allocation, diagnostic text or the upstream
512-byte temporary-buffer truncation. Inputs beyond that boundary, every unusual
`strtok` shape and DNS/address-retry behavior remain outside the passing comparison.
Connection validation and TLS policy are separate concerns.

The query/administration, logging and monitoring CLIs now use `split_ups_name`
instead of maintaining independent parsers. Their existing error mapping and
connection behavior remain in place.

## 中文

根包新增两个纯 MoonBit 地址解析函数，对应固定 NUT 2.8.4 的
`upscli_splitname` 和 `upscli_splitaddr` 的选定行为，不建立连接、不解析 DNS，
也不依赖 NUT 可执行文件。

`split_ups_name` 返回含 name/host/port 的 `UpsEndpoint`，`split_addr` 返回含
host/port 的 `HostEndpoint`。两者都是可比较的不可变公共值类型；非法输入抛出
`NutError.InvalidArgument`，不暴露 C 风格的部分分配结果。

裸 UPS 名称默认 localhost:3493，裸主机默认端口3493；支持主机名、IPv6 方括号及
显式端口。端口按选定的 strtol 前缀规则解析：接受 C 空白和符号，必须有十进制
数字，忽略尾随文本，范围为1–65535。方括号后的非冒号后缀按参考忽略；保留选定的
C strtok 行为，例如 `split_addr(":3493")` 返回主机3493而非空主机。

公共 API 不复制 C 内存分配、诊断文本或512字节临时缓冲区截断。超长输入、全部
特殊 strtok 形状和 DNS/地址重试不在通过范围；连接校验和 TLS 策略另行处理。
查询/管理、日志和监控 CLI 已统一复用 `split_ups_name`，保留既有错误映射与连接行为。
