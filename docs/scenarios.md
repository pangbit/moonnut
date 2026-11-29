# Three read-only workflows

On Linux, install the native MoonBit toolchain, Python 3, a C compiler, OpenSSL
and zlib development headers. From a fresh checkout, run the following commands.
The examples use temporary files, synthetic values and loopback sockets.

```sh
moon update
python3 scripts/check_readonly.py
```

When the checkout is shared across operating systems, select a build directory
per platform with `--target-dir PATH`. Use `--skip-package` when running the
ZIP consumer separately with `scripts/packaged_snapshot_smoke.py --archive PATH`.

The script checks and builds the native packages, runs the saved-listing parser
tests, and exercises the following public entry points.

| User task | What the fixture checks |
| --- | --- |
| Inspect choices before migrating a variable | `upsrw -l` reads the current value and prints two enum choices and two separate numeric ranges. The active choice or range has a `SELECTED` marker. Each row reaches the terminal before the peer sends the next one. |
| Keep a shared log for two devices | Foreground `upslog` reports the configured path when its parent directory is missing. Once the fixture creates the directory, the logger appends a sample for each device. In a separate four-round run, one device disconnects briefly. Only that device gets a missing value, its next read recovers, and both devices continue in the same process. |
| Apply one power rule to saved readings | An application outside the source tree builds against the local ZIP and checks the output after each of five saved `upsc` listings. It prints `ONBATT`, `LOWBATT` and `ONLINE` on separate lines. Replaying the same battery sample twice emits one transition. |

To check a specific package, keep its ZIP outside the checkout. Use the same
toolchain and dependency cache as the checkout, and run:

```sh
python3 scripts/packaged_snapshot_smoke.py --archive /path/to/pangbit-moonnut-0.2.0.zip
```

The status and notification examples build against the extracted ZIP. The status
check pipes a saved listing into `--snapshot -` and verifies that the reported
self-test text and date survive alongside the current low-battery flag.
[Using your own saved samples](metadata.md#run-one-rule-on-live-and-saved-samples)

To compare live and saved alarm text, run the power events example against five
local samples. Two distinct UTF-8 alarms, a repeated sample and the final clear
produce the same three messages over loopback and from saved files.

```sh
moon build --frozen --target native examples/power_events
python3 scripts/power_events_integration.py _build/native/debug/build/examples/power_events/power_events.exe
```

## Check the supplied snapshots offline

From the source root, `moon build --frozen --target native` builds the native
examples after the dependencies have been resolved. You can also use prebuilt
copies of `examples/query`, `examples/status` and `examples/power_events`.
Check that `query --help` lists `--snapshot`, and substitute your executable
paths below if they were built separately.

```sh
bin=_build/native/debug/build/examples
python3 scripts/check_readonly.py --saved-examples \
  "$bin/query/query.exe" "$bin/status/status.exe" "$bin/power_events/power_events.exe"
```

The check reads the supplied `samples/ups.txt` as an ordered variable list,
queries `battery.voltage` (`026.40`), and pipes the listing into the status
example. Five polls then reproduce a transfer to battery, low battery, an
unchanged poll and recovery. It checks the output after each poll. This mode
also extracts a complete device from the supplied [saved query export](pipeline-values.md#replay-a-saved-query-export)
and feeds it to the status binary. It checks that a successful empty device
list and failed selections have distinct outcomes. Both checks use saved files
and the three supplied binaries. The full Linux workflow
above also exercises live variable metadata and two-service recovery.

## Sample devices on one connection

The standard workflow runs both single-connection fixtures. The sample reports
each UPS separately while another driver is unavailable.
Use `--refresh` to discover each round and see devices join or leave.
With the initial device list, a missing UPS produces an `UNKNOWN-UPS` record.
The sample keeps reading its peers and resumes the missing UPS if it returns.

```sh
moon build --frozen --target native examples/sample_devices
python3 scripts/sample_devices_integration.py _build/native/debug/build/examples/sample_devices/sample_devices.exe
python3 scripts/sample_devices_integration.py --refresh _build/native/debug/build/examples/sample_devices/sample_devices.exe
```

To review a saved `sample_devices` run, pass its JSONL output directly to the
offline reviewer. Try the supplied four-round discovery capture:

```sh
python3 scripts/review_service_samples.py samples/device-discovery.jsonl
```

The report follows each UPS by name within this capture. `rack-c` first
appears in round 2. In round 4 only `rack-b` was sampled, so only `rack-b`
has a report row. The records omit host and port. Review each single-service
capture separately to keep its device names scoped to that service.

单连接采样示例逐台输出读数或错误；`--refresh` 每轮刷新设备列表。

## Read the same UPS name on two services

The sample reads two loopback endpoints and labels results by service and UPS
name. Send `poll` on stdin for a sample or `retry` to reopen a failed session.
The sampler accepts LF and CRLF command lines, including a final command at EOF.
A UTF-8 file may begin with a byte order mark. An empty file or a file containing
only the mark produces no rounds.
Each loopback connection attempt has a one-second deadline. EOF ends the example.
The standard workflow runs all five dual-service modes. The four-round
disconnect fixture verifies that the
healthy service keeps its connection and returns a sample in every round, and
that the disconnected service resumes on a new connection after `retry`.
The standard check also drops the first connection after one variable row. Its
incomplete list produces an error for that sample, while the peer supplies its
complete values. Use `--offline-at-start` to start with one service offline.
The first sample reports `connect_failed` if the startup connection failed. An
unsuccessful `retry` before the first successful connection also reports
`connect_failed`. Subsequent `poll` rounds report `disconnected` until an
explicit `retry` reconnects. The healthy service keeps reporting `values`.

```sh
moon build --frozen --target native examples/sample_services
python3 scripts/sample_services_integration.py _build/native/debug/build/examples/sample_services/sample_services.exe
python3 scripts/sample_services_integration.py --offline-at-start _build/native/debug/build/examples/sample_services/sample_services.exe
```

When the server reports `DATA-STALE`, `DRIVER-NOT-CONNECTED` or `UNKNOWN-UPS`,
the record identifies the affected service and error. The next `poll` uses the
same connection. Check this with the fixture's `--driver-unavailable` option.
In a successful record, an unlisted variable has no key and a listed empty
string appears as `[""]`. A completed list with no rows produces `"values": {}`.
A device error carries `error` and omits `values`.

With `--stream`, each sample reaches stdout as soon as its endpoint replies.
The `--pending-read` fixture delays the first service while the second reports.
If the first service misses its read deadline, its sample contains the error
`read_timeout`. The healthy service keeps its session and its complete values.

两端可以使用同一 UPS 名称。通过标准输入显式重连，健康端继续使用原来的连接。

## Review a saved two-service capture

To see when each UPS was readable, run the offline reviewer on one JSONL
capture from `sample_services`. It accepts the default grouped output and
`--stream` output in arrival order. Use `-` to read from stdin. When piping
a live capture through the reviewer, each complete input row is reported
without waiting for the other service or for the input to close.

```sh
python3 scripts/review_service_samples.py samples/service-recovery.jsonl
```

The supplied capture has five rounds. The UPS on port 41001 first responds in
round 2, reports `DATA-STALE` in round 3, and returns a complete empty list in
round 4. The UPS on port 41002 returns `OL` in every round. Substitute your
own capture for the sample file to review it the same way.

Each output line identifies the source by host, port and UPS name. Two services
can report the same `ups.id`. The first complete list is `first_readable`,
even after startup failures. A later error includes its original reason and
the last readable round, when known. The next complete list after that outage
is `recovered`. Further complete lists are `readable`. These labels describe
observed reads of that source, including complete lists with zero variables.

The `reported` object contains only the current list's UPS ID, manufacturer,
model, serial number and status fields, as their original arrays of strings.
`device.serial` and `ups.serial` keep their separate names. Compare those
readings before and after an outage to check which identifiers the source
reported. A recovered read alone cannot identify the physical UPS. An absent key,
a listed empty string and a failed read stay distinct. Use `variable_count`
to distinguish an empty list from one containing other variables. Read one
capture at a time with at most one observation per source per round.

## 中文

已编译三个 native 示例时，可按[离线检查](#check-the-supplied-snapshots-offline)传入各自的路径，复验变量清单、状态和逐帧去重。
上面的命令可分别验证变量选项显示、双设备共享日志和仓外快照回放。日志测试使用临时目录和两个合成目标；回放应用只读取本地文件。同一电池采样连续出现两次时，预期输出仍只有三行。
