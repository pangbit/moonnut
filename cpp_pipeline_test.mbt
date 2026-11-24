///|
async test "C++ pipeline sends the UTF-8 sorted set before reading complete maps" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        // No response is sent until the entire distinct selection arrives.
        for name in ["aa", "zeta", "Ω", "机房 UPS"] {
          assert_eq(tcp.read_until("\n"), Some("LIST VAR " + name))
        }
        tcp.write(
          "BEGIN LIST VAR aa\nVAR aa ups.status OLD ignored\nVAR aa ups.status NEW \"\" NEW 001.50\nVAR aa \"\" \"\"\nVAR aa ups.none\nEND LIST VAR aa\nBEGIN LIST VAR zeta\nEND LIST VAR zeta\nBEGIN LIST VAR Ω\nVAR Ω ups.words A=B A#B A\tB \"X\\ Y\"\nEND LIST VAR Ω\nBEGIN LIST VAR 机房 UPS\nVAR 机房 UPS ups.标签 \"电源 #1=A\"\nEND LIST VAR 机房 UPS\n",
        )
        assert_eq(tcp.read_until("\n"), Some("LIST VAR aa"))
        tcp.write("BEGIN LIST VAR aa\nVAR aa ups.status OL\nEND LIST VAR aa\n")
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let names = ["机房 UPS", "zeta", "Ω", "aa", "zeta"]
      let values = session.get_multi_ups_var_values_cpp(names)
      assert_eq(names, ["机房 UPS", "zeta", "Ω", "aa", "zeta"])
      assert_eq(values.length(), 4)
      assert_eq(values["aa"]["ups.status"], ["NEW", "", "NEW", "001.50"])
      assert_eq(values["aa"][""], [""])
      assert_eq(values["aa"]["ups.none"], [])
      assert_true(values["zeta"].is_empty())
      assert_eq(values["Ω"]["ups.words"], ["A=B", "A#B", "A\tB", "X|Y"])
      assert_eq(values["机房 UPS"]["ups.标签"], ["电源 #1=A"])
      assert_true(session.get_multi_ups_var_values_cpp([]).is_empty())
      assert_eq(session.get_all_var_values_cpp("aa")["ups.status"], ["OL"])
      session.disconnect()
    })
  })
}

///|
async test "C++ complete pipeline errors omit devices and leave no response backlog" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for name in ["alpha", "beta", "zeta"] {
          assert_eq(tcp.read_until("\n"), Some("LIST VAR " + name))
        }
        tcp.write(
          "ERR UNKNOWN-UPS\nBEGIN LIST VAR beta\nEND LIST VAR beta\nERR DATA-STALE\n",
        )
        for name in ["alpha", "zeta"] {
          assert_eq(tcp.read_until("\n"), Some("LIST VAR " + name))
        }
        tcp.write("ERR ACCESS-DENIED\nERR UNKNOWN-UPS\n")
        assert_eq(tcp.read_until("\n"), Some("GET VAR beta ups.status"))
        tcp.write("VAR beta ups.status OL \"\"\n")
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let values = session.get_multi_ups_var_values_cpp([
        "zeta", "alpha", "beta",
      ])
      assert_eq(values.length(), 1)
      assert_true(values["beta"].is_empty())
      let failed = try {
        ignore(session.get_multi_ups_var_values_cpp(["zeta", "alpha"]))
        false
      } catch {
        @moonnut.NutError::NoDeviceData => true
        error => raise error
      }
      assert_true(failed)
      assert_false(session.is_closed())
      assert_eq(session.get_var_values_cpp("beta", "ups.status"), ["OL", ""])
      session.disconnect()
    })
  })
}

///|
async test "fresh C++ pipeline stays offline when empty and retains raw aggregate names" {
  let offline = @moonnut.Client::new("unused.example.invalid")
  assert_true(offline.get_multi_ups_var_values_cpp([]).is_empty())
  let rejected = try {
    ignore(offline.get_multi_ups_var_values_cpp(["alpha", "bad\n"]))
    false
  } catch {
    @moonnut.NutError::InvalidArgument(_) => true
    error => raise error
  }
  assert_true(rejected)
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST VAR "))
        assert_eq(tcp.read_until("\n"), Some("LIST VAR \"机房 UPS\""))
        tcp.write(
          "BEGIN LIST VAR \nVAR  ups.status OL\nEND LIST VAR \nBEGIN LIST VAR \"机房 UPS\"\nEND LIST VAR \"机房 UPS\"\n",
        )
        assert_eq(tcp.read_some(), None)
      })
      let values = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).get_multi_ups_var_values_cpp(["\"机房 UPS\"", "", ""])
      assert_eq(values.length(), 2)
      assert_eq(values[""]["ups.status"], ["OL"])
      assert_true(values["\"机房 UPS\""].is_empty())
    })
  })
}

///|
async test "C++ pipeline semantic failures omit a device and preserve subsequent GETs" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        for
          ending in [
            "begin LIST VAR zeta\n", "BEGIN LIST VAR zeta\nVAR zeta ups.status OL\nERR DATA-STALE\n",
          ] {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("LIST VAR alpha"))
          assert_eq(tcp.read_until("\n"), Some("LIST VAR zeta"))
          tcp.write("BEGIN LIST VAR alpha\nEND LIST VAR alpha\n" + ending)
          assert_eq(tcp.read_until("\n"), Some("GET VAR alpha ups.status"))
          tcp.write("VAR alpha ups.status OL\n")
          assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
          assert_eq(tcp.read_some(), None)
        }
      })
      for _ in 0..<2 {
        let session = @moonnut.Client::new(
          "127.0.0.1",
          port=server.addr.port(),
          security=@moonnut.Plaintext,
        ).connect()
        defer session.close()
        let values = session.get_multi_ups_var_values_cpp(["zeta", "alpha"])
        assert_eq(values.length(), 1)
        assert_true(values["alpha"].is_empty())
        assert_false(session.is_closed())
        assert_eq(session.get_var_values_cpp("alpha", "ups.status"), ["OL"])
        session.disconnect()
      }
    })
  })
}

///|
async test "C++ aggregate does not drain leftover END before later device or GET reads" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST VAR alpha"))
        assert_eq(tcp.read_until("\n"), Some("LIST VAR beta"))
        tcp.write(
          "BEGIN LIST VAR alpha\nVAR alpha ups.status OLD\nERR DATA-STALE\nEND LIST VAR alpha\nBEGIN LIST VAR beta\nVAR beta ups.status OL\nEND LIST VAR beta\n",
        )
        for _ in 0..<2 {
          assert_eq(tcp.read_until("\n"), Some("GET VAR alpha ups.status"))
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
      let empty = try {
        ignore(session.get_multi_ups_var_values_cpp(["beta", "alpha"]))
        false
      } catch {
        @moonnut.NutError::NoDeviceData => true
        error => raise error
      }
      assert_true(empty)
      assert_false(session.is_closed())
      for _ in 0..<2 {
        let wrong_reply = try {
          ignore(session.get_var_values_cpp("alpha", "ups.status"))
          false
        } catch {
          @moonnut.NutError::Protocol("invalid C++ GET response") => true
          error => raise error
        }
        assert_true(wrong_reply)
      }
      assert_false(session.is_closed())
      session.disconnect()
    })
  })
}

///|
async test "C++ aggregate invalid UTF-8 and malformed ERR keep local cleanup" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        for
          reply in [
            b"BEGIN LIST VAR alpha\nEND LIST VAR alpha\nBEGIN LIST VAR zeta\nVAR zeta ups.status \xff\n",
            b"BEGIN LIST VAR alpha\nEND LIST VAR alpha\nERR lowercase\n",
          ] {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("LIST VAR alpha"))
          assert_eq(tcp.read_until("\n"), Some("LIST VAR zeta"))
          tcp.write(reply)
          assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
          assert_eq(tcp.read_some(), None)
        }
      })
      for utf8_error in [true, false] {
        let session = @moonnut.Client::new(
          "127.0.0.1",
          port=server.addr.port(),
          security=@moonnut.Plaintext,
        ).connect()
        defer session.close()
        let failed = try {
          ignore(session.get_multi_ups_var_values_cpp(["zeta", "alpha"]))
          false
        } catch {
          @moonnut.NutError::Protocol("invalid UTF-8 C++ value") => utf8_error
          @moonnut.NutError::Protocol("invalid server error code") =>
            !utf8_error
          error => raise error
        }
        assert_true(failed)
        assert_true(session.is_closed())
      }
    })
  })
}
