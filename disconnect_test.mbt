///|
async test "disconnect sends LOGOUT once without waiting for a reply" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        // No Goodbye: the public method must close without reading a reply.
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      session.disconnect()
      assert_true(session.is_closed())
      session.disconnect()
    })
  })
}

///|
async test "failed scalar replies disconnect without replaying an explicit LOGOUT" {
  for logout in [false, true] {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    @async.with_timeout(3000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(
            tcp.read_until("\n"),
            Some(if logout { "LOGOUT" } else { "GET VAR demo ups.status" }),
          )
          tcp.write("\n")
          if !logout {
            assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
          }
          // Do not answer cleanup LOGOUT. There must be no second request.
          assert_eq(tcp.read_some(), None)
        })
        let session = @moonnut.Client::new(
          "127.0.0.1",
          port=server.addr.port(),
          security=@moonnut.Plaintext,
        ).connect()
        defer session.close()
        let failed = try {
          if logout {
            session.logout()
          } else {
            ignore(session.get_var("demo", "ups.status"))
          }
          false
        } catch {
          @moonnut.NutError::Protocol("empty response") => true
          error => raise error
        }
        assert_true(failed)
        assert_true(session.is_closed())
        session.disconnect()
      })
    })
  }
}
