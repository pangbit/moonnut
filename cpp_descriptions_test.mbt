///|
async test "C++ descriptions return the first value and share the values path" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          (request, reply) in [
            ("GET UPSDESC demo", "UPSDESC demo \"机房 #1=A\" ignored"),
            ("GET DESC demo ups.model", "DESC demo ups.model \"\" ignored"),
            (
              "GET CMDDESC demo test.battery.start", "CMDDESC demo test.battery.start \"Start \\\"battery\\\" \\\\ test\"",
            ),
            (
              "GET VAR demo ups.model", "VAR demo ups.model \"电源 #1=A\" \"\"",
            ),
          ] {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(reply + "\n")
        }
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      assert_eq(session.get_ups_description_cpp("demo"), "机房 #1=A")
      assert_eq(session.get_var_description_cpp("demo", "ups.model"), "")
      assert_eq(
        session.get_command_description_cpp("demo", "test.battery.start"),
        "Start \"battery\" \\ test",
      )
      assert_eq(session.get_var_values_cpp("demo", "ups.model"), [
        "电源 #1=A", "",
      ])
      session.disconnect()
    })
  })
}

///|
async test "complete description errors and missing values leave the session usable" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          (request, reply) in [
            ("GET DESC demo ups.model", "ERR VAR-NOT-SUPPORTED"),
            (
              "GET CMDDESC demo test.battery.start", "CMDDESC demo test.battery.start",
            ),
            ("GET UPSDESC demo", "UPSDESC demo \"\""),
            ("GET VAR demo ups.status", "var DEMO UPS.STATUS OL"),
          ] {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(reply + "\n")
        }
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let denied = try {
        ignore(session.get_var_description_cpp("demo", "ups.model"))
        false
      } catch {
        @moonnut.NutError::Server("VAR-NOT-SUPPORTED") => true
        error => raise error
      }
      assert_true(denied)
      // Do not invoke the reference's unchecked vector[0] for a missing value.
      let missing = try {
        ignore(
          session.get_command_description_cpp("demo", "test.battery.start"),
        )
        false
      } catch {
        @moonnut.NutError::Protocol("missing C++ GET value") => true
        error => raise error
      }
      assert_true(missing)
      assert_false(session.is_closed())
      assert_eq(session.get_ups_description_cpp("demo"), "")
      assert_eq(session.get_var("demo", "ups.status"), "OL")
      session.disconnect()
    })
  })
}

///|
async test "fresh C++ descriptions validate before connecting and retain raw names" {
  let offline = @moonnut.Client::new("unused.example.invalid")
  for kind in 0..<3 {
    let rejected = try {
      ignore(
        match kind {
          0 => offline.get_ups_description_cpp("bad\n")
          1 => offline.get_var_description_cpp("demo", "bad\r")
          _ =>
            offline.get_command_description_cpp("bad\n", "test.battery.start")
        },
      )
      false
    } catch {
      @moonnut.NutError::InvalidArgument(_) => true
      error => raise error
    }
    assert_true(rejected)
  }
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        for
          (request, reply) in [
            ("GET UPSDESC", "UPSDESC \"Unavailable\""),
            (
              "GET DESC \"lab UPS\" ups.标签#1", "DESC \"lab UPS\" ups.标签#1 \"标签 #1\"",
            ),
            (
              "GET CMDDESC demo test.电池#1", "CMDDESC demo test.电池#1 \"测试\"",
            ),
          ] {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(reply + "\n")
          assert_eq(tcp.read_some(), None)
        }
      })
      let client = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      )
      assert_eq(client.get_ups_description_cpp(""), "Unavailable")
      assert_eq(
        client.get_var_description_cpp("\"lab UPS\"", "ups.标签#1"),
        "标签 #1",
      )
      assert_eq(
        client.get_command_description_cpp("demo", "test.电池#1"),
        "测试",
      )
    })
  })
}
