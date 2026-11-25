///|
fn monitor_fixture(
  now~ : async () -> Int64 = () => 0L,
) -> (Monitor, MonitorTarget) raise CliFailure {
  let target = new_target("demo", "1", "user", "pass", "secondary", 1000)
  let config : MonitorConfig = {
    targets: [target],
    min_supplies: 1,
    poll_interval: 5L,
    alert_interval: 1L,
    deadtime: 15L,
    nocomm_warning: 5L,
    rb_warning: 10L,
    notify_cmd: None,
    rules: Map([]),
  }
  (Monitor::new(config, now), target)
}

///|
async test "saved upsc snapshots feed secondary notification rules offline" {
  let (monitor, target) = monitor_fixture()
  let online = "battery.charge: 92\nups.status: OL CHRG\n"
  let low = "battery.charge: 20\nups.status: OB LB VendorFlag\n"
  for listing in [online, low, low] {
    let status = @moonnut.status_from_upsc_snapshot(listing).unwrap()
    monitor.parse_status(target, status, () => None, "", "")
  }
  assert_eq(monitor.events.map(event => event.kind), [
    "ONBATT", "LOWBATT", "OTHER",
  ])
  assert_eq(
    monitor.events[2].message,
    "UPS demo: has at least one unclassified status token: [VendorFlag]",
  )
}

///|
async test "status transitions emit only expected events" {
  let (monitor, target) = monitor_fixture()
  monitor.parse_status(target, "OL chrg dischrg hb", () => None, "", "")
  assert_eq(monitor.events, [])
  monitor.parse_status(target, "OB", () => None, "", "")
  monitor.parse_status(target, "OB", () => None, "", "")
  monitor.parse_status(target, "OB LB", () => None, "", "")
  monitor.parse_status(target, "OB LB custom", () => None, "", "")
  monitor.parse_status(target, "OL", () => None, "", "")
  assert_eq(monitor.events.map(event => event.kind), [
    "ONBATT", "LOWBATT", "OTHER", "ONLINE", "NOTOTHER",
  ])
  assert_eq(monitor.events[0].message, "UPS demo on battery")
  assert_eq(monitor.events[1].message, "UPS demo battery is low")
  assert_eq(
    monitor.events[2].message,
    "UPS demo: has at least one unclassified status token: [custom]",
  )
  assert_eq(monitor.events[3].message, "UPS demo on line power")
  assert_eq(
    monitor.events[4].message,
    "UPS demo has no unclassified status tokens anymore",
  )
  assert_eq(monitor.interval(), 5L)
  target.low_batt = true
  assert_eq(monitor.interval(), 1L)
}

///|
async test "EXEC passes the current target and event to the notifier" {
  let dir = @fs.tmpdir(prefix="moonnut-notify-")
  defer @fs.rmdir(dir, recursive=true)
  let recorder = dir + "/record"
  let script =
    #|#!/bin/sh
    #|printf '%s\n' "$UPSNAME" "$NOTIFYTYPE" "$#" "$1" >> "${0%/*}/events"
  @fs.write_file(recorder, script, permission=0o700)
  with_config(
    "MONITOR first@localhost:3494 0 user pass secondary\n" +
    "MONITOR second 0 user pass secondary\nMINSUPPLIES 0\n" +
    "NOTIFYCMD " +
    @moonnut.quote_argument(recorder) +
    "\n" +
    "NOTIFYFLAG ONBATT EXEC\nNOTIFYFLAG ECO EXEC\n",
    path => {
      let config = load_config(path, 1000)
      let monitor = Monitor::new(config, () => 0L)
      monitor.parse_status(config.targets[0], "OB", () => None, "", "")
      monitor.parse_status(config.targets[1], "OL ECO", () => None, "", "")
      assert_eq(
        @fs.read_file(dir + "/events").text(),
        "first@localhost:3494\nONBATT\n1\nUPS first@localhost:3494 on battery\n" +
        "second\nECO\n1\nUPS second: in ECO mode (as defined by vendor)\n",
      )
    },
  )
}

///|
async test "communication warnings follow initial and persistent states" {
  let mut clock = 0L
  let (monitor, target) = monitor_fixture(now=() => clock)
  for now in [0L, 4L, 5L, 6L, 12L] {
    clock = now
    monitor.comm_failed(target)
  }
  assert_eq(monitor.events.map(event => event.kind), [
    "COMMBAD", "NOCOMM", "NOCOMM",
  ])
  assert_eq(monitor.events[0].message, "Communications with UPS demo lost")
  assert_eq(monitor.events[1].message, "UPS demo is unavailable")
}

///|
async test "communication warnings use the time of the observed status" {
  let mut clock = 0L
  let (monitor, target) = monitor_fixture(now=() => clock)
  let observe : async (String, Int64) -> Unit = (value, received) => {
    clock = received
    monitor.parse_status(target, value, () => None, "", "")
  }
  observe("OL", 105L)
  assert_eq(monitor.events, [])
  observe("", 107L)
  observe("", 109L)
  assert_eq(monitor.events.map(event => event.kind), ["COMMBAD"])

  observe("", 110L)
  assert_eq(monitor.events.map(event => event.kind), ["COMMBAD", "NOCOMM"])
  observe("OL", 112L)
  observe("OL", 113L)
  assert_eq(monitor.events.map(event => event.kind), [
    "COMMBAD", "NOCOMM", "COMMOK",
  ])
  assert_eq(target.last_success, 113L)
}

///|
async test "synthetic secondary notifications recover before NOCOMM" {
  let mut clock = 105L
  let (monitor, target) = monitor_fixture(now=() => clock)
  monitor.parse_status(target, "OL", () => None, "", "")
  assert_eq(monitor.events, [])

  clock = 106L
  monitor.parse_status(target, "", () => None, "", "")
  clock = 108L
  monitor.parse_status(target, "", () => None, "", "")
  assert_eq(monitor.events.map(event => event.kind), ["COMMBAD"])

  clock = 109L
  monitor.parse_status(target, "OB", () => None, "fixture:ECO", "")
  let recovered = ["COMMBAD", "COMMOK", "ECO", "ONBATT"]
  assert_eq(monitor.events.map(event => event.kind), recovered)

  clock = 110L
  monitor.parse_status(target, "OB ECO", () => None, "fixture:ECO", "")
  assert_eq(monitor.events.map(event => event.kind), recovered)
}

///|
async test "communication recovers when optional buzzwords are unsupported" {
  let mut clock = 100L
  let (monitor, target) = monitor_fixture(now=() => clock)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let client = @moonnut.Client::new(
    "127.0.0.1",
    port=server.addr.port(),
    security=@moonnut.Plaintext,
  )
  let replies = [
    "ERR DATA-STALE\n", "VAR demo ups.status OB\n", "VAR demo ups.status OB\n", "VAR demo ups.status OL\n",
  ]
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let peer = group.spawn(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        let mut sample = 0
        while tcp.read_until("\n") is Some(request) {
          match request {
            "GET VAR demo ups.status" => {
              tcp.write(replies[sample])
              sample += 1
            }
            "GET VAR demo ups.mode.buzzwords"
            | "GET VAR demo experimental.ups.mode.buzzwords" =>
              tcp.write("ERR VAR-NOT-SUPPORTED\n")
            "LOGOUT" => {
              assert_eq(tcp.read_some(), None)
              return
            }
            _ => fail("unexpected request in read-only fixture")
          }
        }
        fail("fixture connection closed before LOGOUT")
      })
      let session = client.connect()
      defer session.close()
      // Exercise status processing on a connected session without logging in.
      for now in [100L, 101L, 102L, 103L] {
        clock = now
        monitor.poll_connected(target, session)
      }
      session.disconnect()
      peer.wait()
    })
  })
  assert_eq(monitor.events.map(event => event.kind), [
    "COMMBAD", "COMMOK", "ONBATT", "ONLINE",
  ])
  assert_eq(target.last_success, 103L)
}

///|
test "custom notification formatting preserves UPS and extra values" {
  let (_, target) = monitor_fixture()
  let config : MonitorConfig = {
    targets: [target],
    min_supplies: 1,
    poll_interval: 5L,
    alert_interval: 1L,
    deadtime: 15L,
    nocomm_warning: 5L,
    rb_warning: 10L,
    notify_cmd: None,
    rules: {
      "ONBATT": { message: Some("custom %s"), exec: false, ignore: false, },
      "OTHER": { message: Some("status %s [%s]"), exec: false, ignore: false, },
    },
  }
  assert_eq(
    format_notification(config, "ONBATT", target.sys, ""),
    "custom demo",
  )
  assert_eq(
    format_notification(config, "OTHER", target.sys, "X Y"),
    "status demo [X Y]",
  )
}

///|
async test "extended status tokens ignore case and alarm text changes emit reference events" {
  let (monitor, target) = monitor_fixture(now=() => 100L)
  monitor.parse_status(
    target,
    "ob cal off bypass eco alarm over trim boost fsd rb",
    () => Some("first"),
    "",
    "",
  )
  monitor.parse_status(target, "ol", () => None, "", "")
  monitor.parse_status(target, "ALARM", () => Some("second"), "", "")
  monitor.parse_status(target, "OL", () => None, "", "")
  assert_eq(monitor.events.map(event => event.kind), [
    "ONBATT", "CAL", "OFF", "BYPASS", "ECO", "ALARM", "OVER", "TRIM", "BOOST", "FSD",
    "REPLBATT", "NOTCAL", "NOTOFF", "NOTBYPASS", "NOTALARM", "NOTOVER", "NOTTRIM",
    "NOTBOOST", "NOTECO", "ONLINE", "ALARM", "NOTALARM",
  ])
  assert_eq(
    monitor.events[5].message,
    "UPS demo: one or more active alarms: [first]",
  )
  assert_eq(
    monitor.events[20].message,
    "UPS demo: one or more active alarms: [second]",
  )
}

///|
async test "alarm read failures and replacement battery warnings follow reference timing" {
  let mut clock = 200L
  let (monitor, target) = monitor_fixture(now=() => clock)
  monitor.parse_status(target, "ALARM", () => None, "", "")
  monitor.parse_status(target, "ALARM", () => None, "", "")
  monitor.parse_status(target, "ALARM", () => Some(""), "", "")
  monitor.parse_status(target, "ALARM", () => Some("changed"), "", "")
  monitor.parse_status(target, "OL", () => None, "", "")
  for observed in [200L, 210L, 211L] {
    clock = observed
    monitor.parse_status(target, "OL RB", () => None, "", "")
  }
  assert_eq(monitor.events.map(event => event.kind), [
    "ALARM", "ALARM", "NOTALARM", "REPLBATT", "REPLBATT",
  ])
  assert_eq(
    monitor.events[0].message,
    "UPS demo: one or more active alarms: [n/a]",
  )
  assert_eq(
    monitor.events[1].message,
    "UPS demo: one or more active alarms: [changed]",
  )
}

///|
async test "replacement battery warnings use the time the RB token is processed" {
  let mut clock = 109L
  let (monitor, target) = monitor_fixture(now=() => clock)
  target.last_rb_warning = 100L
  let saved = "ups.status: OL ALARM RB\n"
  monitor.parse_status(
    target,
    @moonnut.status_from_upsc_snapshot(saved).unwrap(),
    () => {
      clock = 111L
      Some("Fan service")
    },
    "",
    "",
  )
  assert_eq(target.last_success, 109L)
  assert_eq(target.last_rb_warning, 111L)
  clock = 121L
  monitor.parse_status(target, "OL RB", () => None, "", "")
  assert_eq(target.last_rb_warning, 111L)
  clock = 122L
  monitor.parse_status(target, "OL RB", () => None, "", "")
  assert_eq(target.last_rb_warning, 122L)
  assert_eq(monitor.events.map(event => event.kind), [
    "ALARM", "REPLBATT", "NOTALARM", "REPLBATT",
  ])
}

///|
async test "eco buzzwords preserve the selected upstream predicate" {
  let (monitor, target) = monitor_fixture()
  monitor.parse_status(target, "OL", () => None, "VENDOR:NORMAL", "")
  monitor.parse_status(target, "OL", () => None, ":ECO:ESS:HE:SMART", "")
  monitor.parse_status(target, "OL", () => None, "", "vendor:HE")
  monitor.parse_status(target, "OL", () => None, "", "")
  assert_eq(monitor.events.map(event => event.kind), [
    "ECO", "NOTECO", "ECO", "NOTECO",
  ])
}

///|
async test "mode-derived ECO precedes ONBATT and deduplicates status tokens" {
  let (monitor, target) = monitor_fixture()
  monitor.parse_status(target, "OL", () => None, "", "")
  monitor.parse_status(target, "OB", () => None, "fixture:ECO", "")
  assert_eq(monitor.events.map(event => event.kind), ["ECO", "ONBATT"])

  monitor.parse_status(target, "OB ECO", () => None, "fixture:ECO", "")
  assert_eq(monitor.events.map(event => event.kind), ["ECO", "ONBATT"])
}

///|
async test "early clearing uses case-sensitive substrings before token processing" {
  let (monitor, target) = monitor_fixture()
  monitor.parse_status(
    target,
    "CAL OFF BYPASS ALARM OVER TRIM BOOST ECO LB",
    () => Some("first"),
    "",
    "",
  )
  monitor.parse_status(
    target,
    "cal off bypass alarm over trim boost eco lb",
    () => Some("second"),
    "",
    "",
  )
  monitor.parse_status(
    target,
    "OL XCAL XOFF XBYPASS XALARM XOVER XTRIM XBOOST XECO",
    () => None,
    "",
    "",
  )
  assert_eq(monitor.events.map(event => event.kind), [
    "CAL", "OFF", "BYPASS", "ALARM", "OVER", "TRIM", "BOOST", "ECO", "LOWBATT", "NOTCAL",
    "NOTOFF", "NOTBYPASS", "NOTALARM", "NOTOVER", "NOTTRIM", "NOTBOOST", "NOTECO",
    "CAL", "OFF", "BYPASS", "ALARM", "OVER", "TRIM", "BOOST", "ECO", "LOWBATT", "OTHER",
  ])
  assert_true(target.cal)
  assert_true(target.off)
  assert_true(target.bypass)
  assert_true(target.alarm)
  assert_true(target.over)
  assert_true(target.trim)
  assert_true(target.boost)
  assert_true(target.eco)
  assert_eq(
    monitor.events[26].message,
    "UPS demo: has at least one unclassified status token: [XCAL XOFF XBYPASS XALARM XOVER XTRIM XBOOST XECO]",
  )
}

///|
async test "other notifications preserve duplicates and input order while tracking unique tokens" {
  let (monitor, target) = monitor_fixture()
  monitor.parse_status(target, "OL zebra dup alpha dup", () => None, "", "")
  monitor.parse_status(target, "OL dup zebra alpha dup", () => None, "", "")
  monitor.parse_status(target, "OL alpha", () => None, "", "")
  monitor.parse_status(target, "OL alpha alpha", () => None, "", "")
  monitor.parse_status(target, "OL", () => None, "", "")
  monitor.parse_status(target, "OL CuStOm dup", () => None, "", "")
  monitor.parse_status(target, "OL custom dup", () => None, "", "")
  monitor.parse_status(target, "OL custom dup beta", () => None, "", "")
  monitor.parse_status(target, "OL beta custom dup", () => None, "", "")
  assert_eq(monitor.events.map(event => event.kind), [
    "OTHER", "OTHER", "NOTOTHER", "OTHER", "OTHER",
  ])
  assert_eq(
    monitor.events[0].message,
    "UPS demo: has at least one unclassified status token: [zebra dup alpha dup]",
  )
  assert_eq(
    monitor.events[1].message,
    "UPS demo: has at least one unclassified status token: [alpha]",
  )
  assert_eq(
    monitor.events[3].message,
    "UPS demo: has at least one unclassified status token: [CuStOm dup]",
  )
  assert_eq(
    monitor.events[4].message,
    "UPS demo: has at least one unclassified status token: [custom dup beta]",
  )
}

///|
async test "alarm text history is shared by targets in monitor order" {
  let (monitor, first) = monitor_fixture()
  let second = new_target("second", "1", "user", "pass", "secondary", 1000)
  monitor.config.targets.push(second)
  monitor.parse_status(first, "ALARM", () => Some("first"), "", "")
  monitor.parse_status(first, "ALARM", () => Some("first"), "", "")
  monitor.parse_status(second, "ALARM", () => Some("second"), "", "")
  monitor.parse_status(first, "ALARM", () => Some("first"), "", "")
  monitor.parse_status(second, "ALARM", () => Some("second"), "", "")
  assert_eq(monitor.events.map(event => event.kind), [
    "ALARM", "ALARM", "ALARM", "ALARM",
  ])
  assert_eq(monitor.events.map(event => event.message), [
    "UPS demo: one or more active alarms: [first]", "UPS second: one or more active alarms: [second]",
    "UPS demo: one or more active alarms: [first]", "UPS second: one or more active alarms: [second]",
  ])
}

///|
async test "line power transitions follow status token order" {
  let (monitor, target) = monitor_fixture()
  monitor.parse_status(target, "OL OB", () => None, "", "")
  monitor.parse_status(target, "OL OB OL", () => None, "", "")
  assert_eq(monitor.events.map(event => event.kind), [
    "ONBATT", "ONLINE", "ONBATT", "ONLINE",
  ])
}
