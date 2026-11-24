///|
async fn availability_session_fixture(
  response : String,
  available : Bool,
) -> Unit {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST CMD \"lab\""))
        tcp.write(response)
        assert_eq(tcp.read_until("\n"), Some("VER"))
        tcp.write("VER fixture-version\n")
      })
      let client = Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=Plaintext,
      )
      let session = client.connect()
      defer session.close()
      assert_eq(session.check_ups_available("lab"), available)
      assert_eq(session.get_server_version(), "VER fixture-version")
      assert_false(session.is_closed())
    })
  })
}

///|
async test "availability accepts empty lists and rejects the first non-BEGIN line" {
  fixture(
    "BEGIN LIST CMD lab\nEND LIST CMD lab\n",
    expected="LIST CMD \"lab\"\n",
    client => assert_true(client.check_ups_available("lab")),
  )
  fixture("ERR UNKNOWN-UPS\n", expected="LIST CMD \"lab\"\n", client => {
    assert_false(client.check_ups_available("lab"))
  })
  fixture("begin list cmd lab\n", expected="LIST CMD \"lab\"\n", client => {
    assert_false(client.check_ups_available("lab"))
  })
}

///|
async test "availability preserves reusable sessions after true and false" {
  availability_session_fixture("BEGIN LIST CMD lab\nEND LIST CMD lab\n", true)
  availability_session_fixture("ERR UNKNOWN-UPS\n", false)
}

///|
async test "availability propagates post-BEGIN transport failures" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST CMD \"lab\""))
        tcp.write("BEGIN LIST CMD lab\n")
      })
      let client = Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=Plaintext,
      )
      let session = client.connect()
      defer session.close()
      let failed = try {
        ignore(session.check_ups_available("lab"))
        false
      } catch {
        UnexpectedEof => true
        _ => false
      }
      assert_true(failed)
      assert_true(session.is_closed())
    })
  })
}
