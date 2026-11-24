///|
async test "C buffer reads leave exact byte boundaries on the shared cursor" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("VER"))
        tcp.write(b"\xe7\x94\xb5\x00\r\nWXYZ\n\nEND\n")
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      // The fixture will not send any bytes before VER.
      assert_eq(session.readline_c(1), b"")
      try session.readline_c(0) catch {
        @moonnut.NutError::InvalidArgument(_) => ()
        error => raise error
      } noraise {
        _ => fail("expected an invalid buffer size")
      }
      session.sendline(b"VER\n")
      assert_eq(session.readline_c(2), b"\xe7")
      assert_eq(session.readline_c(12), b"\x94\xb5\x00\r")
      assert_eq(session.readline_c(5), b"WXYZ")
      assert_eq(session.readline(), b"") // LF still pending after the full fragment.
      assert_eq(session.readline_c(3), b"") // Next, an actual blank line.
      assert_eq(session.readline(), b"END")
      session.close()
      for size in [0, 1] {
        try session.readline_c(size) catch {
          @moonnut.NutError::ConnectionClosed => ()
          error => raise error
        } noraise {
          _ =>
            fail(
              "a closed Session must fail before reading or checking capacity",
            )
        }
      }
    })
  })
}

///|
async test "C buffer reads reset the response budget and respect the configured line limit" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("VER"))
        tcp.write(b"abcdefghijklmnopqrstuvwxyz\n0123456789abcdefgh\n")
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
        max_line_bytes=16,
        max_response_bytes=24,
      ).connect()
      defer session.close()
      session.sendline(b"VER\n")
      assert_eq(session.readline_c(13), b"abcdefghijkl")
      assert_eq(session.readline_c(13), b"mnopqrstuvwx")
      assert_eq(session.readline_c(13), b"yz")
      try session.readline_c(32) catch {
        @moonnut.NutError::LimitExceeded("line") => ()
        error => raise error
      } noraise {
        _ => fail("the C buffer size must not bypass the configured line limit")
      }
      assert_true(session.is_closed())
    })
  })
}
