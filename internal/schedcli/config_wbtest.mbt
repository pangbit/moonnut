///|
async fn with_config(text : String, run : async (String) -> Unit) -> Unit {
  let dir = @fs.tmpdir(prefix="moonnut-upssched-config-")
  defer @fs.rmdir(dir, recursive=true)
  let path = dir + "/upssched.conf"
  @fs.write_file(path, text)
  run(path)
}

///|
async test "scheduler config preserves matching rules and safe options" {
  with_config(
    "CMDSCRIPT /bin/echo\nPIPEFN /tmp/upssched-test.sock\nLOCKFN /tmp/upssched-test.lock\n" +
    "AT ONBATT * START-TIMER \"shared timer\" 2\n" +
    "AT onbatt demo CANCEL-TIMER \"shared timer\" \"fallback command\"\n" +
    "AT ONBATT other EXECUTE ignored\nAT ONLINE demo EXECUTE immediate\n",
    path => {
      let config = load_config(path)
      assert_eq(config.cmdscript, "/bin/echo")
      assert_eq(config.pipefn, "/tmp/upssched-test.sock")
      assert_eq(config.lockfn, "/tmp/upssched-test.lock")
      let actions = matching_actions(config, "demo", "onbatt")
      assert_eq(actions.length(), 2)
      assert_true(actions[0].command is Start)
      assert_true(actions[1].command is Cancel)
      assert_eq(actions[0].arg1, "shared timer")
      assert_eq(actions[1].arg2, Some("fallback command"))
      assert_eq(matching_actions(config, "demo", "ONLINE").length(), 1)
      assert_eq(matching_actions(config, "other", "ONBATT").length(), 2)
      assert_eq(matching_actions(config, "missing", "ONBATT").length(), 1)
      assert_eq(matching_actions(config, "demo", "COMMOK").length(), 0)
    },
  )
  let opt = parse_cli(["upssched", "-f", "fixture.conf", "--serve"]).unwrap()
  assert_eq(opt.config_path, Some("fixture.conf"))
  assert_true(opt.serve)
}

///|
async test "invalid scheduler configuration and options are rejected" {
  let cases = [
    "AT ONBATT * EXECUTE command\n", "CMDSCRIPT /bin/echo\nCMDSCRIPT /bin/true\n",
    "CMDSCRIPT /bin/echo\nPIPEFN /tmp/pipe\nLOCKFN /tmp/lock\nAT ONBATT * START-TIMER name\n",
    "CMDSCRIPT /bin/echo\nPIPEFN /tmp/pipe\nLOCKFN /tmp/lock\nAT ONBATT * UNKNOWN name\n",
    "UNKNOWN value\n",
  ]
  for text in cases {
    let rejected = try {
      with_config(text, path => ignore(load_config(path)))
      false
    } catch {
      SchedFailure(_) => true
      error => raise error
    }
    assert_true(rejected)
  }
  let rejected = try {
    ignore(parse_cli(["upssched", "-K"]))
    false
  } catch {
    SchedFailure(_) => true
  }
  assert_true(rejected)
}
