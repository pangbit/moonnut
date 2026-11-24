///|
async test "generic and multi-value GET retain tokens and share the session" {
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
              "GET VAR demo ups.status", "var DEMO UPS.STATUS \"OL CHRG\" \"\" OL \"001.50\"",
            ),
            ("GET VAR demo ups.status", "VAR demo ups.status"),
            ("GET VAR demo ups.status", "VAR demo ups.status OL CHRG"),
            ("GET VAR demo missing", "ERR VAR-NOT-SUPPORTED"),
            ("GET TYPE demo ups.status", "TYPE demo ups.status RW ENUM FUTURE"),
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
      let empty_rejected = try {
        ignore(session.get([]))
        false
      } catch {
        @moonnut.NutError::InvalidArgument(_) => true
        error => raise error
      }
      assert_true(empty_rejected)
      assert_eq(session.get(["VAR", "demo", "ups.status"]), [
        "var", "DEMO", "UPS.STATUS", "OL CHRG", "", "OL", "001.50",
      ])
      assert_eq(session.get_var_values("demo", "ups.status"), [])
      assert_eq(session.get_var("demo", "ups.status"), "OL")
      let denied = try {
        ignore(session.get(["VAR", "demo", "missing"]))
        false
      } catch {
        @moonnut.NutError::Server("VAR-NOT-SUPPORTED") => true
        error => raise error
      }
      assert_true(denied)
      assert_false(session.is_closed())
      assert_eq(session.get_var_type("demo", "ups.status"), [
        "RW", "ENUM", "FUTURE",
      ])
      session.disconnect()
    })
  })
}

///|
async test "fresh GET APIs preserve quoted arguments and empty duplicate values" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let client = @moonnut.Client::new(
    "127.0.0.1",
    port=server.addr.port(),
    security=@moonnut.Plaintext,
  )
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        for _ in 0..<2 {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(
            tcp.read_until("\n"),
            Some("GET VAR \"lab UPS\" ups.custom\\#1"),
          )
          tcp.write("VAR \"lab UPS\" ups.custom\\#1 \"\" \"A B\" \"A B\"\n")
          // Client reads keep their existing immediate-close contract.
          assert_eq(tcp.read_some(), None)
        }
      })
      assert_eq(client.get(["VAR", "lab UPS", "ups.custom#1"]), [
        "VAR", "lab UPS", "ups.custom#1", "", "A B", "A B",
      ])
      assert_eq(client.get_var_values("lab UPS", "ups.custom#1"), [
        "", "A B", "A B",
      ])
    })
  })
}

///|
async test "fresh GET rejects empty queries and controls before connecting" {
  let client = @moonnut.Client::new(
    "unused.example.invalid",
    security=@moonnut.Plaintext,
  )
  for query in [[], ["VAR", "demo\n", "ups.status"]] {
    let rejected = try {
      ignore(client.get(query))
      false
    } catch {
      @moonnut.NutError::InvalidArgument(_) => true
      error => raise error
    }
    assert_true(rejected)
  }
  let rejected = try {
    ignore(client.get_var_values("demo", "ups.status\n"))
    false
  } catch {
    @moonnut.NutError::InvalidArgument(_) => true
    error => raise error
  }
  assert_true(rejected)
}
