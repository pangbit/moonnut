# NUT token-list helpers / NUT 状态 token 工具

The root package provides pure MoonBit mappings for selected
`upscli_str_contains_token` and `upscli_str_add_unique_token` behavior in NUT
2.8.4. They operate on strings only and do not contact a UPS.

## Public API

```moonbit
assert_true(@moonnut.str_contains_token("OL OB LB", "OB"))
assert_false(@moonnut.str_contains_token("OL XOB", "OB"))

let added = @moonnut.str_add_unique_token("OL", "OB", capacity=7)
// added.value == "OL OB", added.result == 1
```

`str_contains_token` is case-sensitive and accepts matches only at a space or
string boundary. Multi-word tokens can match as a complete sequence, so `"A B"`
is found in `"A B C"` but not in `"A  B"`.

`str_add_unique_token` returns a `TokenAddition` with the final string and the
original numeric result:

| Result | Meaning |
| --- | --- |
| 1 | At least one token was added |
| 0 | Every token was already present |
| -1 | A new token exceeded capacity |
| -2 | The token was empty or contained only spaces |
| -3 | A callback rejected a token |

Capacity is measured in UTF-8 bytes and includes the terminating NUL. Adding a
multi-word token recursively adds each nonempty word, preserving prior successful
additions after a later failure. Duplicate tokens are skipped. Optional
`callback_always` runs before duplicate checking; `callback_unique` runs only for
a new token. Both receive the current target, capacity and token, and reject by
returning `false`. Negative capacities raise `NutError.InvalidArgument`.

The reference's `snprintfcat` has an exact-capacity quirk: when capacity exactly
equals `text bytes + NUL`, the last byte is truncated while the result remains 1.
For example, `str_add_unique_token("OL", "OB", capacity=6)` returns `OL O`; capacity 7 returns
`OL OB`. moonnut preserves this behavior for valid UTF-8 prefixes. Invalid UTF-8
created by truncating a multibyte sequence is not a compatibility claim.

NUL terminates parsing as it does for C strings. Mutable C buffers and callback
mutation are represented by returned strings and boolean callbacks, not by a C ABI.
The helpers do not replace upsmon's separate ASCII-case-folding state rules.

## 中文

根包提供固定 NUT 2.8.4 的 upscli_str_contains_token 和
upscli_str_add_unique_token 的选定纯 MoonBit 映射，不访问 UPS。

contains 按大小写匹配完整 token，边界只能是空格或字符串首尾；多词 token 可作为
完整序列匹配。add 返回 TokenAddition，包含最终字符串和原始结果码：1新增、0已存在、
-1容量不足、-2空 token、-3回调拒绝。容量按 UTF-8 字节计算并包含结尾 NUL；多词
输入递归添加非空单词，后续失败不会撤销此前成功项。callback_always 在查重前执行，
callback_unique 仅对新 token 执行，返回 false 即拒绝。负容量抛出 InvalidArgument。

上游 snprintfcat 在容量恰好等于文本字节加 NUL 时会截掉最后一个字节但仍返回1；
例如容量6得到 OL O，容量7得到 OL OB。moonnut 保留这一行为，但不把截断多字节序列
产生的非法 UTF-8 作为一致声明。NUL 按 C 字符串终止解析；可变缓冲区通过返回字符串
和布尔回调表达，不复制 C ABI，也不替代 upsmon 的大小写折叠规则。
