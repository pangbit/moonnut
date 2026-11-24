///|
async test "compiled log format preserves values and selected placeholders" {
  let segments = compile_format(
    "%%|%t|%ETIME%|%UPSHOST%|%VAR ups.status%|%VAR fixture.missing%|%VAR old%|%UNKNOWN%|%TIME @Y%",
  )
  let calls : Array[String] = []
  let line = render(
    segments,
    "demo@localhost:3493",
    name => {
      calls.push(name)
      if name == "ups.status" {
        "OL CHRG"
      } else {
        fail("missing variable")
      }
    },
    clock=() => 1814400L,
  )
  assert_eq(calls, ["ups.status", "fixture.missing"])
  assert_eq(
    line, "%|\t|1814400|demo@localhost:3493|OL CHRG|NA|INVALID|INVALID|1970",
  )
}

///|
async test "time fields after a variable read use the time the read completed" {
  let mut now = 1609459200L
  let format = compile_format(
    "%ETIME%|%TIME @S%|%VAR ups.status%|%ETIME%|%TIME @S%",
  )
  let line = render(
    format,
    "demo",
    _ => {
      now += 2L
      "OL"
    },
    clock=() => now,
  )
  assert_eq(line, "1609459200|00|OL|1609459202|02")
}

///|
async test "supplementary text preserves following upslog format commands" {
  let segments = compile_format(
    "status=%VAR ups.status%|🔋 battery=%VAR battery.charge%",
  )
  let calls : Array[String] = []
  let line = render(segments, "demo@localhost:3493", name => {
    calls.push(name)
    if name == "ups.status" {
      "OL CHRG"
    } else {
      fail("data stale")
    }
  })
  assert_eq(calls, ["ups.status", "battery.charge"])
  assert_eq(line, "status=OL CHRG|🔋 battery=NA")
}

///|
async test "incomplete and empty format commands are explicit invalid text" {
  let read_var : async (String) -> String = _ => {
    fail("no variable request expected")
  }
  assert_eq(
    render(compile_format("A %VAR ups.status"), "demo", read_var),
    "A INVALIDVAR ups.status",
  )
  assert_eq(render(compile_format("%VAR %"), "demo", read_var), "INVALID")
}

///|
async test "host and pid placeholders use the current process" {
  let line = render(compile_format("%HOST%|%PID%"), "demo", _ => {
    fail("no variable request expected")
  })
  let (host, pid) = line.split_once("|").unwrap()
  assert_false(host.is_empty())
  assert_true(@string.parse_int(pid) > 0)
}
