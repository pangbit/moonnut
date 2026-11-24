# Reference implementations

MoonNUT implements the NUT client protocol in MoonBit. Its compatibility
reference is Network UPS Tools 2.8.4. The library depends on
`moonbitlang/async` 0.22.4. Reference clients are external to the package.

| Interface | Fixed upstream source |
| --- | --- |
| CLI reads and foreground logging | [upsc](https://github.com/networkupstools/nut/blob/v2.8.4/clients/upsc.c), [upsrw](https://github.com/networkupstools/nut/blob/v2.8.4/clients/upsrw.c), [upslog](https://github.com/networkupstools/nut/blob/v2.8.4/clients/upslog.c) |
| Library calls and Python data shapes | [libupsclient](https://github.com/networkupstools/nut/blob/v2.8.4/clients/upsclient.c), [libnutclient](https://github.com/networkupstools/nut/blob/v2.8.4/clients/nutclient.cpp), [PyNUT 1.8.0](https://github.com/networkupstools/nut/blob/v2.8.4/scripts/python/module/PyNUT.py.in) |
| Protocol definitions and upstream licensing | [NUT 2.8.4 source and license notices](https://github.com/networkupstools/nut/tree/v2.8.4), [RFC 9271](https://www.rfc-editor.org/rfc/rfc9271) |

The package includes MoonNUT's own comparison adapters. They use external
copies of the NUT C and C++ client libraries (GPL-2.0-or-later) or the
PyNUT module (GPL-3.0-or-later). MoonNUT's own code is Apache-2.0.
[Upstream license notices](https://github.com/networkupstools/nut/blob/v2.8.4/COPYING) · [MoonNUT license](../LICENSE)

## 中文

客户端行为的固定参考为 NUT 2.8.4。上表链接指向官方版本；项目许可证见仓库中的 LICENSE。当前版本可复验的范围见[三个只读场景](scenarios.md)。
