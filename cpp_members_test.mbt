///|
async test "C++ child collections keep sorted unique names, empty bindings and parent" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          (request, reply) in [
            ("GET UPSDESC demo", "UPSDESC demo desc\n"),
            (
              "LIST VAR demo", "BEGIN LIST VAR demo\nVAR demo z 1\nVAR demo \"\" 0\nVAR demo 电源 2\nVAR demo z 3\nEND LIST VAR demo\n",
            ),
            (
              "LIST RW demo", "BEGIN LIST RW demo\nRW demo voltage 1\nRW demo voltage 2\nEND LIST RW demo\n",
            ),
            (
              "LIST CMD demo", "BEGIN LIST CMD demo\nCMD demo test.two\nCMD demo \"\"\nCMD demo test.one\nEND LIST CMD demo\n",
            ),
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
      let device = session.get_device_cpp("demo")
      let variables = device.get_variables()
      assert_eq(variables.map(v => v.get_name()), ["", "z", "电源"])
      assert_false(variables[0].is_ok())
      assert_true(variables[0].get_device() is Some(_))
      assert_true(variables[1].get_device().unwrap() == device)
      let writable = device.get_rw_variables()
      assert_eq(writable.map(v => v.get_name()), ["voltage"])
      let commands = device.get_commands()
      assert_eq(commands.map(c => c.get_name()), ["", "test.one", "test.two"])
      assert_false(commands[0].is_ok())
      session.close()
      assert_true(variables[1].is_ok())
      assert_true(commands[1].is_ok())
      try variables[1].get_value() catch {
        @moonnut.NutError::ConnectionClosed => ()
        error => raise error
      } noraise {
        _ => fail("child reads must use the closed original session")
      }
    })
  })
}

///|
async test "C++ child value and descriptions delegate and preserve query errors" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          (request, reply) in [
            ("GET UPSDESC demo", "UPSDESC demo desc\n"),
            (
              "LIST VAR demo", "BEGIN LIST VAR demo\nVAR demo ups.标签 ignored\nEND LIST VAR demo\n",
            ),
            (
              "LIST CMD demo", "BEGIN LIST CMD demo\nCMD demo test.标签\nEND LIST CMD demo\n",
            ),
            ("GET VAR demo ups.标签", "VAR demo ups.标签 OL \"\" OL\n"),
            (
              "GET DESC demo ups.标签", "DESC demo ups.标签 \"电源 #1=A\" ignored\n",
            ),
            (
              "GET CMDDESC demo test.标签", "CMDDESC demo test.标签 \"只读命令描述\"\n",
            ),
            ("GET VAR demo ups.标签", "ERR DATA-STALE\n"),
            ("GET VAR demo ups.标签", "VAR demo ups.标签 AFTER\n"),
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
      let device = session.get_device_cpp("demo")
      let variable = device.get_variable("ups.标签")
      let command = device.get_command("test.标签")
      assert_true(variable.is_ok())
      assert_true(command.is_ok())
      assert_eq(variable.get_value(), ["OL", "", "OL"])
      assert_eq(variable.get_description(), "电源 #1=A")
      assert_eq(command.get_description(), "只读命令描述")
      try variable.get_value() catch {
        @moonnut.NutError::Server("DATA-STALE") => ()
        error => raise error
      } noraise {
        _ => fail("query error must propagate")
      }
      assert_false(session.is_closed())
      assert_eq(variable.get_value(), ["AFTER"])
    })
  })
}

///|
async test "C++ child equality uses parent handle identity, not equal device values" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          request in [
            "GET UPSDESC demo", "GET UPSDESC demo", "LIST VAR demo", "LIST VAR demo",
            "LIST VAR demo", "LIST CMD demo", "LIST CMD demo", "LIST CMD demo",
          ] {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(
            if request == "LIST VAR demo" {
              "BEGIN LIST VAR demo\nVAR demo x value\nEND LIST VAR demo\n"
            } else if request == "LIST CMD demo" {
              "BEGIN LIST CMD demo\nCMD demo x\nEND LIST CMD demo\n"
            } else {
              "UPSDESC demo desc\n"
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
      let a = session.get_device_cpp("demo")
      let b = session.get_device_cpp("demo")
      assert_true(a == b)
      let same_device = a
      let variable = a.get_variable("x")
      let same_variable = same_device.get_variable("x")
      let other = b.get_variable("x")
      assert_true(variable == same_variable)
      assert_false(variable == other)
      let devices : Map[@moonnut.CppDevice, String] = Map([])
      devices[a] = "rack"
      assert_eq(devices.get(b), Some("rack"))
      let readings : Map[@moonnut.CppVariable, String] = Map([])
      readings[variable] = "OL"
      readings[other] = "OB"
      assert_eq(readings.length(), 2)
      assert_eq(readings.get(same_variable), Some("OL"))
      assert_eq(readings.get(other), Some("OB"))
      let command = a.get_command("x")
      assert_true(command == same_device.get_command("x"))
      assert_false(command == b.get_command("x"))
    })
  })
}

///|
async test "C++ empty bound children still query; missing children and devices fail locally" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          (request, reply) in [
            ("GET UPSDESC demo", "UPSDESC demo desc\n"),
            (
              "LIST VAR demo", "BEGIN LIST VAR demo\nVAR demo \"\" value\nEND LIST VAR demo\n",
            ),
            ("GET VAR demo ", "VAR demo  EMPTY\n"),
            ("GET DESC demo ", "DESC demo  EmptyVariable\n"),
            (
              "LIST CMD demo", "BEGIN LIST CMD demo\nCMD demo \"\"\nEND LIST CMD demo\n",
            ),
            ("GET CMDDESC demo ", "CMDDESC demo  EmptyCommand\n"),
            ("LIST VAR demo", "BEGIN LIST VAR demo\nEND LIST VAR demo\n"),
            ("LIST CMD demo", "BEGIN LIST CMD demo\nEND LIST CMD demo\n"),
            ("GET UPSDESC missing", "ERR UNKNOWN-UPS\n"),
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
      let device = session.get_device_cpp("demo")
      let empty_var = device.get_variable("")
      assert_false(empty_var.is_ok())
      assert_eq(empty_var.get_value(), ["EMPTY"])
      assert_eq(empty_var.get_description(), "EmptyVariable")
      let empty_cmd = device.get_command("")
      assert_false(empty_cmd.is_ok())
      assert_eq(empty_cmd.get_description(), "EmptyCommand")
      let missing_var = device.get_variable("missing")
      let missing_cmd = device.get_command("missing")
      assert_true(missing_var.get_device() is None)
      assert_true(missing_cmd.get_device() is None)
      try missing_var.get_value() catch {
        @moonnut.NutError::InvalidVariable => ()
        error => raise error
      } noraise {
        _ => fail("expected local unbound variable guard")
      }
      try missing_var.get_description() catch {
        @moonnut.NutError::InvalidVariable => ()
        error => raise error
      } noraise {
        _ => fail("expected local unbound variable guard")
      }
      try missing_cmd.get_description() catch {
        @moonnut.NutError::InvalidCommand => ()
        error => raise error
      } noraise {
        _ => fail("expected local unbound command guard")
      }
      let missing_device = session.get_device_cpp("missing")
      try missing_device.get_variables() catch {
        @moonnut.NutError::InvalidDevice => ()
        error => raise error
      } noraise {
        _ => fail("expected existing device guard")
      }
      try missing_device.get_command("x") catch {
        @moonnut.NutError::InvalidDevice => ()
        error => raise error
      } noraise {
        _ => fail("expected existing device guard")
      }
    })
  })
}
