///|
async test "all variable values preserve vectors and last duplicate rows" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST VAR demo"))
        tcp.write(
          "BEGIN LIST VAR demo\nVAR demo ups.status OLD\nVAR demo ups.status \"OL CHRG\" \"\" OL OL\nVAR demo UPS.STATUS separate\nVAR demo ups.none\nVAR demo battery.charge 001.50\nEND LIST VAR demo\n",
        )
        assert_eq(tcp.read_until("\n"), Some("LIST VAR demo"))
        tcp.write("BEGIN LIST VAR demo\nEND LIST VAR demo\n")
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
      let values = session.get_all_var_values("demo")
      assert_eq(values.length(), 4)
      assert_eq(values["ups.status"], ["OL CHRG", "", "OL", "OL"])
      assert_eq(values["UPS.STATUS"], ["separate"])
      assert_eq(values["ups.none"], [])
      assert_eq(values["battery.charge"], ["001.50"])
      assert_true(session.get_all_var_values("demo").is_empty())
      assert_eq(session.get_var("demo", "ups.status"), "OL")
      session.disconnect()
    })
  })
}

///|
async test "fresh all values encodes the UPS and rejects controls before connecting" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST VAR \"lab UPS\""))
        tcp.write(
          "BEGIN LIST VAR \"lab UPS\"\nVAR \"lab UPS\" ups.custom \"\" \"A B\"\nEND LIST VAR \"lab UPS\"\n",
        )
        assert_eq(tcp.read_some(), None)
      })
      let values = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).get_all_var_values("lab UPS")
      assert_eq(values["ups.custom"], ["", "A B"])
    })
  })
  let client = @moonnut.Client::new("unused.example.invalid")
  let invalid = try {
    ignore(client.get_all_var_values("demo\n"))
    false
  } catch {
    @moonnut.NutError::InvalidArgument(_) => true
    error => raise error
  }
  assert_true(invalid)
}

///|
async test "all values recover before BEGIN and discard incomplete maps" {
  for tail in ["ERR DATA-STALE", "VAR demo"] {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    @async.with_timeout(3000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("LIST VAR demo"))
          tcp.write("ERR UNKNOWN-UPS\n")
          assert_eq(tcp.read_until("\n"), Some("LIST VAR demo"))
          tcp.write(
            "BEGIN LIST VAR demo\nVAR demo ups.status OL\n" + tail + "\n",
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
        let unknown = try {
          ignore(session.get_all_var_values("demo"))
          false
        } catch {
          @moonnut.NutError::Server("UNKNOWN-UPS") => true
          error => raise error
        }
        assert_true(unknown)
        assert_false(session.is_closed())
        let incomplete = try {
          ignore(session.get_all_var_values("demo"))
          false
        } catch {
          @moonnut.NutError::Server("DATA-STALE")
          | @moonnut.NutError::Protocol("missing variable name") => true
          error => raise error
        }
        assert_true(incomplete)
        assert_true(session.is_closed())
      })
    })
  }
}
