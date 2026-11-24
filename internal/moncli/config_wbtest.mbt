///|
async fn with_config(text : String, run : async (String) -> Unit) -> Unit {
  let dir = @fs.tmpdir(prefix="moonnut-upsmon-config-")
  defer @fs.rmdir(dir, recursive=true)
  let path = dir + "/upsmon.conf"
  @fs.write_file(path, text)
  run(path)
}

///|
async test "secondary monitoring config preserves selected directives" {
  with_config(
    "MONITOR demo@localhost:3494 1 fixture-user fixture-pass secondary\n" +
    "MINSUPPLIES 2\nPOLLFREQ 0\nPOLLFREQALERT 1\nDEADTIME 10\nNOCOMMWARNTIME 2\nRBWARNTIME 2\n" +
    "NOTIFYCMD /bin/echo\nNOTIFYMSG ONBATT \"custom %s\"\n" +
    "NOTIFYFLAG ONBATT EXEC\nNOTIFYFLAG ONLINE IGNORE\n",
    path => {
      let config = load_config(path, 1000)
      assert_eq(config.targets.length(), 1)
      let target = config.targets[0]
      assert_eq(target.ups, "demo")
      assert_eq(target.host, "localhost")
      assert_eq(target.port, 3494)
      assert_eq(config.min_supplies, 2)
      assert_eq(config.poll_interval, 0L)
      assert_eq(config.alert_interval, 1L)
      assert_eq(config.deadtime, 10L)
      assert_eq(config.nocomm_warning, 2L)
      assert_eq(config.rb_warning, 2L)
      assert_eq(config.notify_cmd, Some("/bin/echo"))
      assert_eq(config.rules["ONBATT"].message, Some("custom %s"))
      assert_true(config.rules["ONBATT"].exec)
      assert_true(config.rules["ONLINE"].ignore)
    },
  )
}

///|
async test "secondary notification-only config accepts zero power values" {
  with_config(
    "MONITOR demo 0 fixture-user fixture-pass secondary\nMINSUPPLIES 0\n",
    path => {
      let config = load_config(path, 1000)
      assert_eq(config.targets[0].power_value, 0)
      assert_eq(config.min_supplies, 0)
    },
  )
}

///|
async test "notification rules merge event names regardless of ASCII case" {
  with_config(
    "MONITOR demo 0 user pass secondary\nNOTIFYCMD /bin/echo\n" +
    "NOTIFYFLAG OnBatt IGNORE\nNOTIFYMSG onbatt \"custom %s\"\n" +
    "NOTIFYFLAG onBATT EXEC\n",
    path => {
      let config = load_config(path, 1000)
      assert_eq(config.rules.length(), 1)
      let rule = config.rules["ONBATT"]
      assert_true(rule.exec)
      assert_false(rule.ignore)
      assert_eq(
        format_notification(config, "ONBATT", "demo", ""),
        "custom demo",
      )
    },
  )
}

///|
async test "notification rules suppress combined EXEC and IGNORE in either order" {
  for flags in ["EXEC+IGNORE", "IGNORE+EXEC", "EXEC|IGNORE", "IGNORE|EXEC"] {
    with_config(
      "MONITOR demo 0 user pass secondary\nNOTIFYFLAG ONBATT " + flags + "\n",
      path => {
        let config = load_config(path, 1000)
        let rule = config.rules["ONBATT"]
        assert_true(rule.exec && rule.ignore)
        let monitor = Monitor::new(config, () => 0L)
        monitor.parse_status(config.targets[0], "OB", () => None, "", "", 0L)
        monitor.parse_status(config.targets[0], "OL", () => None, "", "", 0L)
        assert_eq(monitor.events.map(event => event.kind), ["ONLINE"])
      },
    )
  }
}

///|
test "notification rules reject unsupported or incorrectly cased flags" {
  for flags in ["IGNORE+WALL", "SYSLOG+IGNORE", "IGNORE+unknown", "exec"] {
    let rejected = try {
      ignore(parse_rule_flags("ONBATT", flags))
      false
    } catch {
      CliFailure(_) => true
    }
    assert_true(rejected)
  }
}

///|
async test "unsafe and unknown monitoring configuration is rejected" {
  let cases = [
    "MONITOR demo 1 user pass primary\n", "SHUTDOWNCMD /sbin/shutdown\n", "MONITOR demo 1 user pass secondary\nNOTIFYFLAG ONBATT WALL\n",
    "MONITOR demo 1 user pass secondary\nUNKNOWN_SETTING 1\n", "MONITOR demo 1 user pass secondary\nNOTIFYFLAG ONBATT EXEC\n",
  ]
  for text in cases {
    let rejected = try {
      with_config(text, path => ignore(load_config(path, 1000)))
      false
    } catch {
      CliFailure(_) => true
      error => raise error
    }
    assert_true(rejected)
  }
  let cli = try {
    ignore(parse_cli(["upsmon", "-K"]))
    false
  } catch {
    CliFailure(_) => true
  }
  assert_true(cli)
  let opt = parse_cli(["upsmon", "-f", "fixture.conf", "-F", "-W", "0.5"]).unwrap()
  assert_eq(opt.config_path, Some("fixture.conf"))
  assert_eq(opt.connect_timeout, Some("0.5"))
}
