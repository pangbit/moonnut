///|
async test "reconnect keeps object bindings and discards old buffered replies" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (first, _) = server.accept()
        defer first.close()
        for
          (request, reply) in [
            ("GET UPSDESC demo", "UPSDESC demo desc\n"),
            (
              "LIST VAR demo", "BEGIN LIST VAR demo\nVAR demo x ignored\nEND LIST VAR demo\n",
            ),
            (
              "LIST CMD demo", "BEGIN LIST CMD demo\nCMD demo x\nEND LIST CMD demo\n",
            ),
            ("GET VAR demo x", "VAR demo x BEFORE\nVAR demo x STALE\n"),
          ] {
          assert_eq(first.read_until("\n"), Some(request))
          first.write(reply)
        }
        assert_eq(first.read_some(), None)
        let (second, _) = server.accept()
        defer second.close()
        for
          (request, reply) in [
            ("GET VAR demo x", "VAR demo x AFTER\n"),
            ("GET DESC demo x", "DESC demo x VariableAfter\n"),
            ("GET CMDDESC demo x", "CMDDESC demo x CommandAfter\n"),
            (
              "LIST VAR demo", "BEGIN LIST VAR demo\nVAR demo x ignored\nEND LIST VAR demo\n",
            ),
          ] {
          assert_eq(second.read_until("\n"), Some(request))
          second.write(reply)
        }
        assert_eq(second.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let device = session.get_device_cpp("demo")
      let variable = device.get_variable("x")
      let command = device.get_command("x")
      assert_eq(variable.get_value(), ["BEFORE"])
      session.close()
      assert_true(variable.is_ok() && command.is_ok())
      session.reconnect()
      assert_false(session.is_closed())
      assert_eq(variable.get_value(), ["AFTER"])
      assert_eq(variable.get_description(), "VariableAfter")
      assert_eq(command.get_description(), "CommandAfter")
      assert_true(variable == device.get_variable("x"))
    })
  })
}

///|
async test "reconnect retries after timeout without retaining credentials" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (first, _) = server.accept()
        defer first.close()
        for
          (request, reply) in [
            ("STARTTLS", "ERR FEATURE-NOT-SUPPORTED\n"),
            ("USERNAME \"synthetic-user\"", "OK\n"),
            ("PASSWORD \"synthetic-pass\"", "OK\n"),
            ("GET VAR demo x", "VAR demo x BEFORE\n"),
          ] {
          assert_eq(first.read_until("\n"), Some(request))
          first.write(reply)
        }
        assert_eq(first.read_some(), None)
        let (second, _) = server.accept()
        defer second.close()
        assert_eq(second.read_until("\n"), Some("STARTTLS"))
        // No negotiation reply: the attempted transport must close on timeout.
        assert_eq(second.read_some(), None)
        let (third, _) = server.accept()
        defer third.close()
        assert_eq(third.read_until("\n"), Some("STARTTLS"))
        third.write("ERR FEATURE-NOT-SUPPORTED\n")
        // Neither credentials nor the previous request are replayed.
        assert_eq(third.read_until("\n"), Some("GET VAR demo x"))
        third.write("VAR demo x AFTER\n")
        assert_eq(third.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        read_timeout_ms=80,
        username="synthetic-user",
        password="synthetic-pass",
      ).connect()
      defer session.close()
      assert_eq(session.get_var("demo", "x"), "BEFORE")
      session.close()
      try session.reconnect() catch {
        @async.TimeoutError => ()
        error => raise error
      } noraise {
        _ => fail("expected reconnect negotiation timeout")
      }
      assert_true(session.is_closed())
      session.reconnect()
      assert_false(session.is_tls())
      assert_eq(session.get_var("demo", "x"), "AFTER")
    })
  })
}

///|
async test "cancelled reconnect closes its attempt and permits explicit retry" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let negotiating = @async.Semaphore(1, initial_value=0)
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (first, _) = server.accept()
        defer first.close()
        assert_eq(first.read_until("\n"), Some("STARTTLS"))
        first.write("ERR FEATURE-NOT-SUPPORTED\n")
        assert_eq(first.read_some(), None)
        let (second, _) = server.accept()
        defer second.close()
        assert_eq(second.read_until("\n"), Some("STARTTLS"))
        negotiating.release()
        assert_eq(second.read_some(), None)
        let (third, _) = server.accept()
        defer third.close()
        assert_eq(third.read_until("\n"), Some("STARTTLS"))
        third.write("ERR FEATURE-NOT-SUPPORTED\n")
        assert_eq(third.read_until("\n"), Some("GET VAR demo x"))
        third.write("VAR demo x RETRIED\n")
        assert_eq(third.read_some(), None)
      })
      let session = @moonnut.Client::new("127.0.0.1", port=server.addr.port()).connect()
      defer session.close()
      session.close()
      let attempt = group.spawn(() => {
        ignore(@async.handle_cancellation(() => session.reconnect()))
      })
      negotiating.acquire()
      attempt.cancel()
      attempt.wait()
      assert_true(session.is_closed())
      session.reconnect()
      assert_eq(session.get_var("demo", "x"), "RETRIED")
    })
  })
}

///|
async test "live reconnect waits for an active query then replaces its stream" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let received = @async.Semaphore(1, initial_value=0)
  let finish = @async.Semaphore(1, initial_value=0)
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (first, _) = server.accept()
        defer first.close()
        assert_eq(first.read_until("\n"), Some("GET VAR demo x"))
        received.release()
        finish.acquire()
        first.write("VAR demo x BEFORE\n")
        assert_eq(first.read_some(), None)
        let (second, _) = server.accept()
        defer second.close()
        assert_eq(second.read_until("\n"), Some("GET VAR demo x"))
        second.write("VAR demo x AFTER\n")
        assert_eq(second.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let query = group.spawn(() => session.get_var("demo", "x"))
      received.acquire()
      let replacement = group.spawn(() => session.reconnect())
      finish.release()
      assert_eq(query.wait(), "BEFORE")
      replacement.wait()
      assert_eq(session.get_var("demo", "x"), "AFTER")
    })
  })
}

///|
async test "refused reconnect leaves the original Session closed" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (first, _) = server.accept()
        defer first.close()
        assert_eq(first.read_until("\n"), Some("GET VAR demo x"))
        server.close()
        first.write("VAR demo x BEFORE\n")
        assert_eq(first.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      assert_eq(session.get_var("demo", "x"), "BEFORE")
      session.close()
      let failed = try {
        session.reconnect()
        false
      } catch {
        _ => true
      }
      assert_true(failed)
      assert_true(session.is_closed())
    })
  })
}

///|
test "configured endpoint preserves host spelling and default port before connect" {
  let client = @moonnut.Client::new("LOCALHOST")
  assert_eq(client.get_endpoint(), { host: "LOCALHOST", port: 3493, })
}

///|
async test "configured endpoint survives close and same-target reconnect without requests" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let endpoint : @moonnut.HostEndpoint = {
    host: "localhost",
    port: server.addr.port(),
  }
  let client = @moonnut.Client::new(
    endpoint.host,
    port=endpoint.port,
    security=@moonnut.Plaintext,
  )
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let peer = group.spawn(() => {
        for _ in 0..<2 {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_some(), None)
        }
      })
      assert_eq(client.get_endpoint(), endpoint)
      let session = client.connect()
      defer session.close()
      assert_false(session.is_closed())
      assert_eq(session.get_endpoint(), endpoint)
      session.close()
      assert_true(session.is_closed())
      assert_eq(session.get_endpoint(), endpoint)
      session.reconnect()
      assert_false(session.is_closed())
      assert_eq(session.get_endpoint(), endpoint)
      session.close()
      peer.wait()
    })
  })
}

///|
test "C++ timeout round-trips signed seconds independently for each client" {
  let client = @moonnut.Client::new("localhost")
  let other = @moonnut.Client::new("localhost")
  assert_eq(client.get_timeout_cpp(), 0L)
  for seconds in [1L, -1L, -7L, 4294967296L, 0L] {
    client.set_timeout_cpp(seconds)
    assert_eq(client.get_timeout_cpp(), seconds)
    assert_eq(other.get_timeout_cpp(), 0L)
  }
}

///|
async test "C++ timeout belongs to each session across close and reconnect" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let client = @moonnut.Client::new(
    "127.0.0.1",
    port=server.addr.port(),
    security=@moonnut.Plaintext,
  )
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let peer = group.spawn(() => {
        for _ in 0..<3 {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_some(), None)
        }
      })
      client.set_timeout_cpp(9L)
      let first = client.connect()
      defer first.close()
      client.set_timeout_cpp(2L)
      let other = client.connect()
      defer other.close()
      assert_eq(first.get_timeout_cpp(), 9L)
      assert_eq(other.get_timeout_cpp(), 2L)
      first.set_timeout_cpp(-7L)
      first.close()
      assert_eq(first.get_timeout_cpp(), -7L)
      first.set_timeout_cpp(4294967296L)
      first.reconnect()
      assert_eq(first.get_timeout_cpp(), 4294967296L)
      assert_eq(client.get_timeout_cpp(), 2L)
      assert_eq(other.get_timeout_cpp(), 2L)
      other.close()
      first.close()
      peer.wait()
    })
  })
}

///|
async test "negative C++ timeout preserves the configured transport read deadline" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let peer = group.spawn(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("GET VAR demo ups.status"))
        // Leave the read pending until the client's ordinary timeout cleanup.
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
        read_timeout_ms=80,
      ).connect()
      defer session.close()
      session.set_timeout_cpp(-7L)
      try session.get_var_values_cpp("demo", "ups.status") catch {
        @async.TimeoutError => ()
        error => raise error
      } noraise {
        _ => fail("expected transport read timeout")
      }
      assert_true(session.is_closed())
      assert_eq(session.get_timeout_cpp(), -7L)
      peer.wait()
    })
  })
}

///|
async test "retargeting updates the bound device and the next same-target reconnect" {
  let a = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer a.close()
  let b = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer b.close()
  let old : @moonnut.HostEndpoint = { host: "127.0.0.1", port: a.addr.port(), }
  let target : @moonnut.HostEndpoint = {
    host: "127.0.0.1",
    port: b.addr.port(),
  }
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let first = group.spawn(() => {
        let (tcp, _) = a.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("GET UPSDESC demo"))
        tcp.write("UPSDESC demo First\n")
        assert_eq(tcp.read_until("\n"), Some("GET VAR demo ups.model"))
        tcp.write("VAR demo ups.model First\n")
        assert_eq(tcp.read_some(), None)
      })
      let second = group.spawn(() => {
        let (tcp, _) = b.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("GET VAR demo ups.model"))
        tcp.write("VAR demo ups.model Second\n")
        assert_eq(tcp.read_until("\n"), Some("GET UPSDESC demo"))
        tcp.write("UPSDESC demo Second\n")
        assert_eq(tcp.read_some(), None)
        let (again, _) = b.accept()
        defer again.close()
        assert_eq(again.read_until("\n"), Some("GET VAR demo ups.model"))
        again.write("VAR demo ups.model SecondAgain\n")
        assert_eq(again.read_some(), None)
      })
      let client = @moonnut.Client::new(
        old.host,
        port=old.port,
        security=Plaintext,
      )
      let session = client.connect()
      defer session.close()
      let device = session.get_device_cpp("demo")
      try session.reconnect_to({ host: "", port: target.port, }) catch {
        @moonnut.NutError::InvalidArgument(_) => ()
        error => raise error
      } noraise {
        _ => fail("expected invalid endpoint")
      }
      assert_eq(session.get_endpoint(), old)
      assert_eq(device.get_var_values("ups.model"), ["First"])
      session.set_timeout_cpp(-7L)
      session.reconnect_to(target)
      assert_eq(session.get_endpoint(), target)
      assert_eq(client.get_endpoint(), old)
      assert_eq(session.get_timeout_cpp(), -7L)
      assert_eq(device.get_var_values("ups.model"), ["Second"])
      assert_eq(session.get_ups_description_cpp("demo"), "Second")
      session.close()
      session.reconnect()
      assert_eq(device.get_var_values("ups.model"), ["SecondAgain"])
      session.close()
      first.wait()
      second.wait()
    })
  })
}
