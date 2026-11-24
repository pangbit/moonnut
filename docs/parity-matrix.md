# Client compatibility scope

| Public entry point | Scope covered by the read-only workflow |
| --- | --- |
| `upsrw -l` | Current values, enum choices, inclusive numeric ranges and incremental terminal output |
| `upslog -F` | Named shared output, local file errors, continued sampling of two synthetic targets and recovery after one temporary disconnect |
| `parse_upsc_snapshot` and `examples/power_events` | Importing saved rows, building an external native consumer, line-power transitions, low battery and repeated samples |

[Reproduce the checks](scenarios.md). [Fixed upstream references](comparison.md).

The SDK also provides device discovery, persistent sessions, variable reads
and metadata, C++-style client objects and explicit administrative operations.
Their public interfaces are in [the package interface](../pkg.generated.mbti).
The workflow above exercises only the listed read-only behavior. Hardware,
production deployment, complete CLI compatibility and ABI substitution are
outside this validation.

## 中文

本表列出可从本地合成数据复验的范围。SDK 的其他公开接口可查阅包接口文件；三项场景的结果仅对应表中行为。
