///|
async test "C++ name lists sort unique first columns with independent word rules" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          (request, reply) in [
            (
              "LIST UPS", "BEGIN LIST UPS\nUPS z ignored\nUPS \"\" ignored\nUPS aa\nUPS 中\nUPS a\nUPS 😀\nUPS é\nUPS z duplicate\nEND LIST UPS\n",
            ),
            (
              "LIST VAR demo", "BEGIN LIST VAR demo\nVAR demo ups.标签 \"\" extra\nVAR demo A=B\nVAR demo A#B\nVAR demo A\tB\nVAR demo \"X\\ Y\"\nVAR demo \"\"\nVAR demo A=B duplicate\nEND LIST VAR demo\n",
            ),
            (
              "LIST RW demo", "BEGIN LIST RW demo\nRW demo rw.one 1 2\nRW demo \"a\\\"b\"\nRW demo \"a\\\\b\"\nRW demo \"\"\nEND LIST RW demo\n",
            ),
            (
              "LIST CMD demo", "BEGIN LIST CMD demo\nCMD demo 测试\nCMD demo test.z\nCMD demo test.a extra\nCMD demo \"\"\nCMD demo test.z\nEND LIST CMD demo\n",
            ),
          ] {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(reply)
        }
        assert_eq(tcp.read_until("\n"), Some("GET VAR demo ups.status"))
        tcp.write("var DEMO UPS.STATUS OL\n")
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      assert_eq(session.get_ups_names_cpp(), [
        "a", "aa", "z", "é", "中", "😀",
      ])
      assert_eq(session.get_var_names_cpp("demo"), [
        "", "A\tB", "A#B", "A=B", "X|Y", "ups.标签",
      ])
      assert_eq(session.get_rw_var_names_cpp("demo"), [
        "", "a\"b", "a\\b", "rw.one",
      ])
      assert_eq(session.get_command_names_cpp("demo"), [
        "", "test.a", "test.z", "测试",
      ])
      assert_eq(session.get_var("demo", "ups.status"), "OL")
      session.disconnect()
    })
  })
}

///|
async test "complete C++ list errors and local missing-name policy allow reuse" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for
          (request, reply) in [
            ("LIST CMD demo", "ERR UNKNOWN-UPS\n"),
            ("LIST CMD demo", "BEGIN LIST CMD demo\nEND LIST CMD demo\n"),
            (
              "LIST VAR demo", "BEGIN LIST VAR demo\nVAR demo\nEND LIST VAR demo\n",
            ),
            ("GET UPSDESC demo", "UPSDESC demo \"电源\"\n"),
          ] {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(reply)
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
        ignore(session.get_command_names_cpp("demo"))
        false
      } catch {
        @moonnut.NutError::Server("UNKNOWN-UPS") => true
        error => raise error
      }
      assert_true(denied)
      assert_eq(session.get_command_names_cpp("demo"), [])
      // Native-only policy: do not execute the reference's unchecked row[0].
      let missing = try {
        ignore(session.get_var_names_cpp("demo"))
        false
      } catch {
        @moonnut.NutError::Protocol("missing C++ LIST name") => true
        error => raise error
      }
      assert_true(missing)
      assert_false(session.is_closed())
      assert_eq(session.get_ups_description_cpp("demo"), "电源")
      session.disconnect()
    })
  })
}

///|
async test "fresh C++ name lists validate controls and retain raw UPS parameters" {
  let offline = @moonnut.Client::new("unused.example.invalid")
  for kind in 0..<3 {
    let rejected = try {
      ignore(
        match kind {
          0 => offline.get_var_names_cpp("bad\n")
          1 => offline.get_rw_var_names_cpp("bad\r")
          _ => offline.get_command_names_cpp("bad\n")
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
        for request in ["UPS", "VAR \"机房 UPS\"", "RW", "CMD demo#1"] {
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
      assert_eq(client.get_ups_names_cpp(), [])
      assert_eq(client.get_var_names_cpp("\"机房 UPS\""), [])
      assert_eq(client.get_rw_var_names_cpp(""), [])
      assert_eq(client.get_command_names_cpp("demo#1"), [])
    })
  })
}

///|
async test "C++ single LIST semantic errors propagate without closing or LOGOUT" {
  for
    (reply, server_error) in [
      ("begin LIST CMD demo\n", false),
      ("BEGIN LIST CMD demo\r\n", false),
      ("BEGIN LIST CMD demo\nCMD demo test.one\nERR DATA-STALE\n", true),
      ("BEGIN LIST CMD demo\nCMD other test.one\n", false),
      ("BEGIN LIST CMD demo\nend LIST CMD demo\n", false),
    ] {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    @async.with_timeout(3000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("LIST CMD demo"))
          tcp.write(reply)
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
        let rejected = try {
          ignore(session.get_command_names_cpp("demo"))
          false
        } catch {
          @moonnut.NutError::Server("DATA-STALE") => server_error
          @moonnut.NutError::Protocol("invalid C++ LIST response") =>
            !server_error
          error => raise error
        }
        assert_true(rejected)
        assert_false(session.is_closed())
        assert_eq(session.get_var_values_cpp("demo", "ups.status"), ["OL"])
        session.disconnect()
      })
    })
  }
}

///|
async test "C++ single LIST decoding validation limits and truncated EOF still close" {
  for
    (reply, expected) in [
      (b"BEGIN LIST CMD demo\nCMD demo \xff\n", "utf8"),
      (b"BEGIN LIST CMD demo\nERR lowercase\n", "code"),
      (b"BEGIN LIST CMD demo\nCMD demo one\nCMD demo two\n", "rows"),
      (b"BEGIN LIST CMD demo\nERR DATA-STALE", "eof"),
    ] {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    @async.with_timeout(3000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("LIST CMD demo"))
          tcp.write(reply)
          if expected != "eof" {
            assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
            assert_eq(tcp.read_some(), None)
          }
        })
        let session = @moonnut.Client::new(
          "127.0.0.1",
          port=server.addr.port(),
          security=@moonnut.Plaintext,
          max_rows=1,
        ).connect()
        defer session.close()
        try session.get_command_names_cpp("demo") catch {
          @moonnut.NutError::Protocol("invalid UTF-8 C++ value") =>
            assert_eq(expected, "utf8")
          @moonnut.NutError::Protocol("invalid server error code") =>
            assert_eq(expected, "code")
          @moonnut.NutError::LimitExceeded("rows") =>
            assert_eq(expected, "rows")
          @moonnut.NutError::UnexpectedEof => assert_eq(expected, "eof")
          error => raise error
        } noraise {
          _ => fail("expected local LIST failure")
        }
        assert_true(session.is_closed())
      })
    })
  }
}
