///|
async test "C++ devices discover once, probe lookup and retain binding after close" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          request in [
            "LIST UPS", "GET UPSDESC demo", "LIST UPS", "LIST UPS", "GET UPSDESC DEMO",
            "GET UPSDESC",
          ] {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(
            if request == "LIST UPS" {
              "BEGIN LIST UPS\nUPS z last\nUPS demo first\nUPS demo duplicate\nUPS \"\" empty\nUPS 电源 unicode\nEND LIST UPS\n"
            } else if request == "GET UPSDESC demo" {
              "UPSDESC demo desc\n"
            } else {
              "ERR UNKNOWN-UPS\n"
            },
          )
        }
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let devices = session.get_devices_cpp()
      assert_eq(devices.map(device => device.get_name()), [
        "demo", "z", "电源",
      ])
      let found = session.get_device_cpp("demo")
      assert_true(found == devices[0])
      assert_true(found.is_ok())
      assert_true(physical_equal(found.get_session().unwrap(), session))
      assert_true(session.has_device_cpp("demo"))
      assert_false(session.has_device_cpp("DEMO"))
      let absent = session.get_device_cpp("DEMO")
      let empty = session.get_device_cpp("")
      assert_false(absent.is_ok())
      assert_eq(absent.get_name(), "")
      assert_true(absent.get_session() is None)
      assert_true(absent == empty)
      try absent.get_description() catch {
        @moonnut.NutError::InvalidDevice => ()
        error => raise error
      } noraise {
        _ => fail("missing device must not query")
      }
      session.close()
      assert_true(found.is_ok())
      assert_true(physical_equal(found.get_session().unwrap(), session))
      try found.get_var_values("ups.status") catch {
        @moonnut.NutError::ConnectionClosed => ()
        error => raise error
      } noraise {
        _ => fail("bound session stays closed")
      }
    })
  })
}

///|
async test "C++ device direct reads delegate on the original session and propagate errors" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          (request, reply) in [
            ("GET UPSDESC 电源", "UPSDESC 电源 lookup\n"),
            ("GET UPSDESC 电源", "UPSDESC 电源 \"电源 #1=A\" ignored\n"),
            ("GET VAR 电源 ups.status", "VAR 电源 ups.status OL \"\" OL\n"),
            (
              "LIST VAR 电源", "BEGIN LIST VAR 电源\nVAR 电源 ups.status OLD\nVAR 电源 ups.status OL \"\"\nEND LIST VAR 电源\n",
            ),
            (
              "LIST VAR 电源", "BEGIN LIST VAR 电源\nVAR 电源 z 1\nVAR 电源 a 2\nVAR 电源 z 3\nEND LIST VAR 电源\n",
            ),
            (
              "LIST RW 电源", "BEGIN LIST RW 电源\nRW 电源 voltage 1\nEND LIST RW 电源\n",
            ),
            (
              "LIST CMD 电源", "BEGIN LIST CMD 电源\nCMD 电源 test.one\nEND LIST CMD 电源\n",
            ),
            (
              "LIST CMD 电源", "BEGIN LIST CMD 电源\nCMD 电源 test.one\nERR DATA-STALE\n",
            ),
            ("GET VAR 电源 ups.status", "VAR 电源 ups.status AFTER\n"),
          ] {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(reply)
        }
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let device = session.get_device_cpp("电源")
      assert_eq(device.get_description(), "电源 #1=A")
      assert_eq(device.get_var_values("ups.status"), ["OL", "", "OL"])
      let values = device.get_all_var_values()
      assert_eq(values.get("ups.status"), Some(["OL", ""]))
      assert_eq(device.get_var_names(), ["a", "z"])
      assert_eq(device.get_rw_var_names(), ["voltage"])
      assert_eq(device.get_command_names(), ["test.one"])
      try device.get_command_names() catch {
        @moonnut.NutError::Server("DATA-STALE") => ()
        error => raise error
      } noraise {
        _ => fail("LIST error must propagate without partial names")
      }
      assert_false(session.is_closed())
      assert_eq(device.get_var_values("ups.status"), ["AFTER"])
    })
  })
}

///|
async test "C++ device equality distinguishes sessions and dropping a handle does not close" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        for index in 0..<2 {
          let (tcp, _) = server.accept()
          group.spawn_bg(() => {
            defer tcp.close()
            for
              request in [
                "GET UPSDESC demo",
                if index == 0 {
                  "GET UPSDESC demo"
                } else {
                  "LIST UPS"
                },
              ] {
              assert_eq(tcp.read_until("\n"), Some(request))
              tcp.write(
                if request == "LIST UPS" {
                  "BEGIN LIST UPS\nUPS demo desc\nEND LIST UPS\n"
                } else {
                  "UPSDESC demo desc\n"
                },
              )
            }
            assert_eq(tcp.read_some(), None)
          })
        }
      })
      let client = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      )
      let first = client.connect()
      defer first.close()
      let second = client.connect()
      defer second.close()
      let a = first.get_device_cpp("demo")
      let b = second.get_device_cpp("demo")
      assert_false(a == b)
      assert_true(a == first.get_device_cpp("demo"))
      ignore(second.get_devices_cpp())
      assert_false(second.is_closed())
    })
  })
}

///|
async test "C++ TCP device lookup only maps UNKNOWN-UPS and accepts no description values" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          (request, reply) in [
            ("GET UPSDESC missing", "ERR UNKNOWN-UPS\n"),
            ("GET UPSDESC stale", "ERR DATA-STALE\n"),
            ("GET UPSDESC demo", "UPSDESC demo\n"),
            ("GET UPSDESC", "UPSDESC\n"),
          ] {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(reply)
        }
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      assert_false(session.get_device_cpp("missing").is_ok())
      try session.get_device_cpp("stale") catch {
        @moonnut.NutError::Server("DATA-STALE") => ()
        error => raise error
      } noraise {
        _ => fail("only UNKNOWN-UPS is a missing device")
      }
      assert_false(session.is_closed())
      assert_true(session.get_device_cpp("demo").is_ok())
      let empty = session.get_device_cpp("")
      assert_false(empty.is_ok())
      assert_true(empty.get_session() is Some(_))
    })
  })
}
