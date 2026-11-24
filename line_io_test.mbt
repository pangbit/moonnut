///|
async test "independent sends pipeline and raw reads retain every byte before LF" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        // Waiting for both requests proves sendline does not wait for a reply.
        assert_eq(tcp.read_until("\n"), Some("VER"))
        assert_eq(tcp.read_until("\n"), Some("LIST VAR demo"))
        tcp.write(
          "upsd 电源\r\nBEGIN LIST VAR demo\nVAR demo x \"A B\"\n\nERR UNKNOWN-UPS\nEND LIST VAR demo\n",
        )
        assert_eq(tcp.read_until("\n"), Some("GET VAR demo x"))
        tcp.write("VAR demo x AFTER\n")
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      session.sendline(b"VER\n")
      session.sendline(b"LI", write_timeout_ms=500)
      session.sendline(b"ST VAR demo\n")
      for
        expected in [
          "upsd 电源\r", "BEGIN LIST VAR demo", "VAR demo x \"A B\"", "", "ERR UNKNOWN-UPS",
          "END LIST VAR demo",
        ] {
        assert_eq(session.readline(), @utf8.encode(expected))
      }
      assert_false(session.is_closed())
      assert_eq(session.get_var_values_cpp("demo", "x"), ["AFTER"])
      try session.sendline(b"") catch {
        @moonnut.NutError::InvalidArgument(_) => ()
        error => raise error
      } noraise {
        _ => fail("empty send must stay offline")
      }
      try session.readline(read_timeout_ms=0) catch {
        @moonnut.NutError::InvalidArgument(_) => ()
        error => raise error
      } noraise {
        _ => fail("invalid timeout must stay offline")
      }
      session.close()
      try session.sendline(b"VER\n") catch {
        @moonnut.NutError::ConnectionClosed => ()
        error => raise error
      } noraise {
        _ => fail("closed send must fail")
      }
      try session.readline() catch {
        @moonnut.NutError::ConnectionClosed => ()
        error => raise error
      } noraise {
        _ => fail("closed read must fail")
      }
    })
  })
}

///|
async test "raw read EOF discards an unterminated line and closes the Session" {
  for partial in ["", "unfinished"] {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    @async.with_timeout(3000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("VER"))
          if !partial.is_empty() {
            tcp.write(partial)
          }
        })
        let session = @moonnut.Client::new(
          "127.0.0.1",
          port=server.addr.port(),
          security=@moonnut.Plaintext,
        ).connect()
        defer session.close()
        session.sendline(b"VER\n")
        try session.readline() catch {
          @moonnut.NutError::UnexpectedEof => ()
          error => raise error
        } noraise {
          _ => fail("EOF must not return a partial line")
        }
        assert_true(session.is_closed())
      })
    })
  }
}

///|
async test "raw read timeout overrides restart per transport read and failure closes" {
  for respond in [true, false] {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    @async.with_timeout(3000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("VER"))
          if respond {
            for part in ["A", "B", "C", "\n"] {
              @async.sleep(40)
              tcp.write(part)
            }
          } else {
            assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
          }
          assert_eq(tcp.read_some(), None)
        })
        let session = @moonnut.Client::new(
          "127.0.0.1",
          port=server.addr.port(),
          security=@moonnut.Plaintext,
          read_timeout_ms=20,
        ).connect()
        defer session.close()
        session.sendline(b"VER\n")
        if respond {
          assert_eq(session.readline(read_timeout_ms=120), b"ABC")
          assert_false(session.is_closed())
        } else {
          try session.readline(read_timeout_ms=80) catch {
            @async.TimeoutError => ()
            error => raise error
          } noraise {
            _ => fail("expected a bounded raw read timeout")
          }
          assert_true(session.is_closed())
        }
        session.close()
      })
    })
  }
}

///|
async test "cancelling a queued raw read leaves the current query intact" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let received = @async.Semaphore(1, initial_value=0)
  let finish = @async.Semaphore(1, initial_value=0)
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("GET VAR demo x"))
        received.release()
        finish.acquire()
        tcp.write("VAR demo x KEPT\n")
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let query = group.spawn(() => session.get_var_values_cpp("demo", "x"))
      received.acquire()
      let queued = group.spawn(() => {
        ignore(@async.handle_cancellation(() => ignore(session.readline())))
      })
      @async.sleep(10)
      queued.cancel()
      queued.wait()
      assert_false(session.is_closed())
      finish.release()
      assert_eq(query.wait(), ["KEPT"])
    })
  })
}

///|
async test "cancelling a raw read closes through the existing bounded cleanup" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let waiting = @async.Semaphore(1, initial_value=0)
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("VER"))
        waiting.release()
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      session.sendline(b"VER\n")
      let read = group.spawn(() => {
        ignore(@async.handle_cancellation(() => ignore(session.readline())))
      })
      waiting.acquire()
      @async.sleep(10)
      read.cancel()
      read.wait()
      assert_true(session.is_closed())
    })
  })
}

///|
async test "write timeout closes a backpressured raw send" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        @async.sleep(500)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
        read_timeout_ms=20,
      ).connect()
      defer session.close()
      let expired = try {
        session.sendline(Bytes::make(16777216, b'x'), write_timeout_ms=20)
        false
      } catch {
        @async.TimeoutError => true
        error => raise error
      }
      assert_true(expired)
      assert_true(session.is_closed())
    })
  })
}
