///|
async test "device pipeline sends the sorted set before reading and reuses the session" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        // Deliberately send nothing until both requests have arrived.
        assert_eq(tcp.read_until("\n"), Some("LIST VAR alpha"))
        assert_eq(tcp.read_until("\n"), Some("LIST VAR zeta"))
        tcp.write(
          "BEGIN LIST VAR alpha\nVAR alpha ups.status OLD\nVAR alpha ups.status \"\" OL OL 001.50\nEND LIST VAR alpha\nBEGIN LIST VAR zeta\nEND LIST VAR zeta\n",
        )
        assert_eq(tcp.read_until("\n"), Some("GET VAR alpha ups.status"))
        tcp.write("VAR alpha ups.status OL\n")
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let names = ["zeta", "alpha", "zeta"]
      let values = session.get_multi_ups_var_values(names)
      assert_eq(names, ["zeta", "alpha", "zeta"])
      assert_eq(values.length(), 2)
      assert_eq(values["alpha"]["ups.status"], ["", "OL", "OL", "001.50"])
      assert_true(values["zeta"].is_empty())
      assert_true(session.get_multi_ups_var_values([]).is_empty())
      assert_eq(session.get_var("alpha", "ups.status"), "OL")
      session.disconnect()
    })
  })
}

///|
async test "complete device errors are omitted and all errors leave no backlog" {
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
        tcp.write("VAR beta ups.status OL\n")
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let values = session.get_multi_ups_var_values(["zeta", "alpha", "beta"])
      assert_eq(values.length(), 1)
      assert_true(values["beta"].is_empty())
      let all_failed = try {
        ignore(session.get_multi_ups_var_values(["zeta", "alpha"]))
        false
      } catch {
        @moonnut.NutError::NoDeviceData => true
        error => raise error
      }
      assert_true(all_failed)
      assert_false(session.is_closed())
      assert_eq(session.get_var("beta", "ups.status"), "OL")
      session.disconnect()
    })
  })
}

///|
async test "fresh device pipeline validates all names and empty selection stays offline" {
  let offline = @moonnut.Client::new("unused.example.invalid")
  assert_true(offline.get_multi_ups_var_values([]).is_empty())
  let rejected = try {
    ignore(offline.get_multi_ups_var_values(["alpha", "bad\n"]))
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
        assert_eq(tcp.read_until("\n"), Some("LIST VAR alpha"))
        assert_eq(tcp.read_until("\n"), Some("LIST VAR zeta"))
        tcp.write(
          "BEGIN LIST VAR alpha\nEND LIST VAR alpha\nBEGIN LIST VAR zeta\nEND LIST VAR zeta\n",
        )
        assert_eq(tcp.read_some(), None)
      })
      let values = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).get_multi_ups_var_values(["zeta", "alpha"])
      assert_eq(values.length(), 2)
    })
  })
}

///|
async test "an interrupted pipelined list propagates its error and closes once" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST VAR alpha"))
        assert_eq(tcp.read_until("\n"), Some("LIST VAR zeta"))
        tcp.write(
          "BEGIN LIST VAR alpha\nEND LIST VAR alpha\nBEGIN LIST VAR zeta\nVAR zeta ups.status OL\nERR DATA-STALE\n",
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
      let failed = try {
        ignore(session.get_multi_ups_var_values(["alpha", "zeta"]))
        false
      } catch {
        @moonnut.NutError::Server("DATA-STALE") => true
        error => raise error
      }
      assert_true(failed)
      assert_true(session.is_closed())
    })
  })
}
