# Three read-only workflows

On Linux, install the native MoonBit toolchain, Python 3, a C compiler, OpenSSL
and zlib development headers. From a fresh checkout, run the following commands.
The examples use temporary files, synthetic values and loopback sockets.

```sh
moon update
python3 scripts/check_readonly.py
```

The script checks and builds the native packages, runs the saved-listing parser
tests, and exercises the following public entry points.

| User task | What the fixture checks |
| --- | --- |
| Inspect choices before migrating a variable | `upsrw -l` reads the current value and prints two enum choices and two separate numeric ranges. The active choice or range has a `SELECTED` marker. Each row reaches the terminal before the peer sends the next one. |
| Keep a shared log for two devices | Foreground `upslog` reports the configured path when its parent directory is missing. Once the fixture creates the directory, the logger appends a sample for each device. In a separate four-round run, one device disconnects briefly. Only that device gets a missing value, its next read recovers, and both devices continue in the same process. |
| Apply one power rule to saved readings | An application outside the source tree builds against the local ZIP and reads four saved `upsc` listings. It prints `ONBATT`, `LOWBATT` and `ONLINE` on separate lines. Replaying the same battery sample twice emits one transition. |

To check a specific package, keep its ZIP outside the checkout. Use the same
toolchain and dependency cache as the checkout, and run:

```sh
python3 scripts/packaged_snapshot_smoke.py --archive /path/to/pangbit-moonnut-0.1.0.zip
```

The package consumer imports the library from the extracted ZIP.
[Using your own saved samples](metadata.md#run-one-rule-on-live-and-saved-samples)

## 中文

上面的命令可分别验证变量选项显示、双设备共享日志和仓外快照回放。日志测试使用临时目录和两个合成目标；回放应用只读取本地文件。同一电池采样连续出现两次时，预期输出仍只有三行。
