# Changelog

## Unreleased

- Inspect variable metadata and read enum options and numeric ranges as they arrive.
- Collect multiple UPS targets in one foreground log and resume polling after a disconnect.
- Import saved `upsc` listings and apply the same MoonBit rules to live and offline snapshots.
- Use explicit client sessions, C++-compatible read methods, endpoint parsing and timeout settings.

[Read-only scenarios](docs/scenarios.md) · [API scope](docs/parity-matrix.md)

## 0.1.0 (2026-11-10)

- Initial native read-only NUT client: LIST UPS, LIST VAR and GET VAR.
- Verified STARTTLS, optional TLS-only authentication, bounded responses and timeouts.
- Bilingual documentation, offline/query examples, loopback and optional reference tests.
- 首个原生只读 NUT 客户端，支持设备列表、变量列表和变量查询。
- 验证 STARTTLS、仅 TLS 认证、响应资源限制和超时。
- 中英文文档、离线/查询示例、回环测试与可选参考实现对照。
