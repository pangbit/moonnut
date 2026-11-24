///|
async test "C++ variable values retain UTF-8 and use independent word rules" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          reply in [
            "VAR demo ups.model \"电源 #1=A\" A=B A#B A\tB", "VAR demo ups.model \"\" \"\" A\"BC\"D \"X\\ Y\"",
            "var DEMO UPS.MODEL OL",
          ] {
          assert_eq(tcp.read_until("\n"), Some("GET VAR demo ups.model"))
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
      assert_eq(session.get_var_values_cpp("demo", "ups.model"), [
        "电源 #1=A", "A=B", "A#B", "A\tB",
      ])
      assert_eq(session.get_var_values_cpp("demo", "ups.model"), [
        "", "", "A", "BC", "D", "X|Y",
      ])
      // The established C getter retains its case-insensitive echo behavior.
      assert_eq(session.get_var_values("demo", "ups.model"), ["OL"])
      session.disconnect()
    })
  })
}

///|
async test "complete C++ replies validate exact prefixes without a backlog" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          reply in [
            "ERR VAR-NOT-SUPPORTED", "var demo ups.status OL", "VAR demo ups.statussuffix \"\"",
            "VAR demo ups.status OL\r", "VAR demo ups.status",
          ] {
          assert_eq(tcp.read_until("\n"), Some("GET VAR demo ups.status"))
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
        ignore(session.get_var_values_cpp("demo", "ups.status"))
        false
      } catch {
        @moonnut.NutError::Server("VAR-NOT-SUPPORTED") => true
        error => raise error
      }
      assert_true(denied)
      let rejected = try {
        ignore(session.get_var_values_cpp("demo", "ups.status"))
        false
      } catch {
        @moonnut.NutError::Protocol("invalid C++ GET response") => true
        error => raise error
      }
      assert_true(rejected)
      assert_false(session.is_closed())
      // C++ checks a raw prefix, not a complete echoed token or delimiter.
      assert_eq(session.get_var_values_cpp("demo", "ups.status"), ["suffix", ""])
      assert_eq(session.get_var_values_cpp("demo", "ups.status"), ["OL\r"])
      assert_eq(session.get_var_values_cpp("demo", "ups.status"), [])
      session.disconnect()
    })
  })
}

///|
async test "fresh C++ values validate controls and preserve raw name spelling" {
  let offline = @moonnut.Client::new("unused.example.invalid")
  for (ups, name) in [("bad\n", "ups.model"), ("demo", "bad\r")] {
    let rejected = try {
      ignore(offline.get_var_values_cpp(ups, name))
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
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(
          tcp.read_until("\n"),
          Some("GET VAR \"lab UPS\" ups.custom#1"),
        )
        tcp.write("VAR \"lab UPS\" ups.custom#1 \"é电源\" \"\"\n")
        assert_eq(tcp.read_some(), None)
      })
      let values = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).get_var_values_cpp("\"lab UPS\"", "ups.custom#1")
      assert_eq(values, ["é电源", ""])
    })
  })
}
