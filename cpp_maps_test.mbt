///|
async test "C++ variable maps preserve UTF-8 keys and complete value vectors" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST VAR demo"))
        tcp.write(
          "BEGIN LIST VAR demo\nVAR demo ups.标签 \"电源 #1=A\" \"\" A=B A#B A\tB\nVAR demo ups.words \"\" \"\" A\"BC\"D \"X\\ Y\"\nVAR demo ups.none\nVAR demo ups.status OLD ignored\nVAR demo UPS.STATUS separate\nVAR demo ups.status NEW \"\" NEW\nVAR demo \"\" old\nVAR demo \"\" \"\"\nEND LIST VAR demo\n",
        )
        // C start/row echoes ignore case; END LIST itself remains uppercase.
        assert_eq(tcp.read_until("\n"), Some("LIST VAR demo"))
        tcp.write(
          "begin list var DEMO\nvar DEMO ups.status OL\nEND LIST var DEMO\n",
        )
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let values = session.get_all_var_values_cpp("demo")
      assert_eq(values.length(), 6)
      assert_eq(values["ups.标签"], ["电源 #1=A", "", "A=B", "A#B", "A\tB"])
      assert_eq(values["ups.words"], ["", "", "A", "BC", "D", "X|Y"])
      assert_eq(values["ups.none"], [])
      assert_eq(values["ups.status"], ["NEW", "", "NEW"])
      assert_eq(values["UPS.STATUS"], ["separate"])
      assert_eq(values[""], [""])
      assert_eq(session.get_all_var_values("demo")["ups.status"], ["OL"])
      session.disconnect()
    })
  })
}

///|
async test "fresh C++ variable maps validate before connecting and keep raw UPS spelling" {
  let offline = @moonnut.Client::new("unused.example.invalid")
  let invalid = try {
    ignore(offline.get_all_var_values_cpp("bad\n"))
    false
  } catch {
    @moonnut.NutError::InvalidArgument(_) => true
    error => raise error
  }
  assert_true(invalid)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        for request in ["VAR \"机房 UPS\"", "VAR"] {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("LIST " + request))
          tcp.write("BEGIN LIST " + request + "\nEND LIST " + request + "\n")
          assert_eq(tcp.read_some(), None)
        }
      })
      let client = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      )
      assert_true(client.get_all_var_values_cpp("\"机房 UPS\"").is_empty())
      assert_true(client.get_all_var_values_cpp("").is_empty())
    })
  })
}

///|
async test "C++ single map semantic failures propagate and keep the current connection" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          reply in [
            "ERR UNKNOWN-UPS\n", "BEGIN LIST VAR demo\nVAR demo\nEND LIST VAR demo\n",
            "BEGIN LIST VAR demo\nVAR demo ups.status OL\nEND LIST VAR demo\n", "BEGIN LIST VAR demo\nVAR demo ups.status OL\nERR DATA-STALE\n",
          ] {
          assert_eq(tcp.read_until("\n"), Some("LIST VAR demo"))
          tcp.write(reply)
        }
        assert_eq(tcp.read_until("\n"), Some("GET VAR demo ups.status"))
        tcp.write("VAR demo ups.status OL\n")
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
        ignore(session.get_all_var_values_cpp("demo"))
        false
      } catch {
        @moonnut.NutError::Server("UNKNOWN-UPS") => true
        error => raise error
      }
      assert_true(denied)
      // This local guard is not a comparison with unchecked reference row[0].
      let missing = try {
        ignore(session.get_all_var_values_cpp("demo"))
        false
      } catch {
        @moonnut.NutError::Protocol("missing C++ LIST name") => true
        error => raise error
      }
      assert_true(missing)
      assert_false(session.is_closed())
      assert_eq(session.get_var_names_cpp("demo"), ["ups.status"])
      let stale = try {
        ignore(session.get_all_var_values_cpp("demo"))
        false
      } catch {
        @moonnut.NutError::Server("DATA-STALE") => true
        error => raise error
      }
      assert_true(stale)
      assert_false(session.is_closed())
      assert_eq(session.get_var_values_cpp("demo", "ups.status"), ["OL"])
      session.disconnect()
    })
  })
}

///|
async test "C++ single map bad BEGIN leaves queued value and END for later GETs" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST VAR demo"))
        tcp.write(
          "begin LIST VAR demo\nVAR demo ups.status OLD\nEND LIST VAR demo\n",
        )
        for _ in 0..<2 {
          assert_eq(tcp.read_until("\n"), Some("GET VAR demo ups.status"))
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
      try session.get_all_var_values_cpp("demo") catch {
        @moonnut.NutError::Protocol("invalid C++ LIST response") => ()
        error => raise error
      } noraise {
        _ => fail("expected bad BEGIN")
      }
      assert_false(session.is_closed())
      assert_eq(session.get_var_values_cpp("demo", "ups.status"), ["OLD"])
      try session.get_var_values_cpp("demo", "ups.status") catch {
        @moonnut.NutError::Protocol("invalid C++ GET response") => ()
        error => raise error
      } noraise {
        _ => fail("expected queued END instead of GET reply")
      }
      assert_false(session.is_closed())
      session.disconnect()
    })
  })
}
