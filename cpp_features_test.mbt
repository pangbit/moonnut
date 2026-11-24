///|
async fn cpp_feature_fixture(
  exchanges : Array[(String, String)],
  run : async (@moonnut.Session) -> Unit,
) -> Unit {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        for (request, reply) in exchanges {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(reply + "\n")
        }
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      run(session)
    })
  })
}

///|
async test "feature support is independent of the enabled state and version" {
  cpp_feature_fixture(
    [
      ("GET TRACKING", "OFF"),
      ("GET TRACKING", "ON"),
      ("GET TRACKING", "ON"),
      ("GET TRACKING", "OFF"),
      ("GET future feature", "ON"),
      ("GET UNKNOWN", "ERR UNKNOWN-COMMAND"),
    ],
    session => {
      assert_true(session.has_feature_cpp("TRACKING"))
      assert_true(session.has_feature_cpp("TRACKING"))
      assert_true(session.is_feature_enabled_cpp("TRACKING"))
      assert_false(session.is_feature_enabled_cpp("TRACKING"))
      assert_true(session.has_feature_cpp("future feature"))
      assert_false(session.has_feature_cpp("UNKNOWN"))
      assert_false(session.is_closed())
    },
  )
}

///|
async test "feature errors and complete nonstate lines preserve the connection" {
  cpp_feature_fixture(
    [
      ("GET TRACKING", "ERR FEATURE-NOT-CONFIGURED"),
      ("GET TRACKING", "Unsupported 电源"),
      ("GET TRACKING", "ON\r"),
      ("GET TRACKING", ""),
      ("GET VAR demo x", "VAR demo x AFTER"),
    ],
    session => {
      try session.is_feature_enabled_cpp("TRACKING") catch {
        @moonnut.NutError::Server("FEATURE-NOT-CONFIGURED") => ()
        error => raise error
      } noraise {
        _ => fail("expected canonical feature error")
      }
      for reply in ["Unsupported 电源", "ON\r", ""] {
        try session.is_feature_enabled_cpp("TRACKING") catch {
          @moonnut.NutError::Protocol(message) =>
            assert_eq(message, "Unknown feature result " + reply)
          error => raise error
        } noraise {
          _ => fail("expected unknown feature result")
        }
        assert_false(session.is_closed())
      }
      assert_eq(session.get_var_values_cpp("demo", "x"), ["AFTER"])
    },
  )
}

///|
async test "C++ tracking preserves all outcomes and uses no IO for an empty ID" {
  let results = [
    ("PENDING", @moonnut.TrackingStatus::Pending),
    ("SUCCESS", @moonnut.TrackingStatus::Success),
    ("ERR UNKNOWN", @moonnut.TrackingStatus::Unknown),
    ("ERR INVALID-ARGUMENT", @moonnut.TrackingStatus::InvalidArgument),
    ("ERR FAILED", @moonnut.TrackingStatus::Failed),
    ("ERR FEATURE-NOT-CONFIGURED", @moonnut.TrackingStatus::Failed),
    ("", @moonnut.TrackingStatus::Failed),
    ("SUCCESS\r", @moonnut.TrackingStatus::Failed),
    ("done", @moonnut.TrackingStatus::Failed),
  ]
  cpp_feature_fixture(results.map(r => ("GET TRACKING fixture-id", r.0)), session => {
    assert_eq(
      session.get_tracking_status_cpp(""),
      @moonnut.TrackingStatus::Success,
    )
    for (_, result) in results {
      assert_eq(session.get_tracking_status_cpp("fixture-id"), result)
    }
    assert_eq(
      session.get_tracking_status_cpp(""),
      @moonnut.TrackingStatus::Success,
    )
    assert_false(session.is_closed())
  })
}

///|
async test "raw query keys, local control guards and closed-session results" {
  cpp_feature_fixture(
    [
      ("GET TRACKING fixture A\"#=电源", "SUCCESS"),
      ("GET future feature \"A\"", "ON"),
      ("GET TRACKING", "OFF"),
    ],
    session => {
      assert_eq(
        session.get_tracking_status_cpp("fixture A\"#=电源"),
        @moonnut.TrackingStatus::Success,
      )
      assert_true(session.is_feature_enabled_cpp("future feature \"A\""))
      assert_false(session.has_feature_cpp("TRACKING\nSET TRACKING ON"))
      try session.get_tracking_status_cpp("id\nSET TRACKING ON") catch {
        @moonnut.NutError::InvalidArgument(_) => ()
        error => raise error
      } noraise {
        _ => fail("control characters must stay offline")
      }
      // The original C-style state read remains independently usable.
      assert_false(session.get_tracking())
      session.close()
      assert_false(session.has_feature_cpp("TRACKING"))
      assert_eq(
        session.get_tracking_status_cpp(""),
        @moonnut.TrackingStatus::Success,
      )
      try session.is_feature_enabled_cpp("TRACKING") catch {
        @moonnut.NutError::ConnectionClosed => ()
        error => raise error
      } noraise {
        _ => fail("closed state query must raise")
      }
      try session.get_tracking_status_cpp("fixture-id") catch {
        @moonnut.NutError::ConnectionClosed => ()
        error => raise error
      } noraise {
        _ => fail("nonempty ID must use the closed connection")
      }
    },
  )
}

///|
async test "feature false includes IO failure and preserves existing cleanup" {
  for timeout in [false, true] {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    defer server.close()
    @async.with_timeout(3000, () => {
      @async.with_task_group(group => {
        group.spawn_bg(() => {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("GET TRACKING"))
          if timeout {
            assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
            assert_eq(tcp.read_some(), None)
          }
        })
        let session = @moonnut.Client::new(
          "127.0.0.1",
          port=server.addr.port(),
          security=@moonnut.Plaintext,
          read_timeout_ms=80,
        ).connect()
        defer session.close()
        assert_false(session.has_feature_cpp("TRACKING"))
        assert_true(session.is_closed())
      })
    })
  }
}

///|
async test "feature probe does not turn async cancellation into unsupported" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  let received = @async.Semaphore(1, initial_value=0)
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("GET TRACKING"))
        received.release()
        assert_eq(tcp.read_until("\n"), Some("LOGOUT"))
        assert_eq(tcp.read_some(), None)
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=@moonnut.Plaintext,
      ).connect()
      defer session.close()
      let mut result : Bool? = None
      let pending = group.spawn(() => {
        ignore(
          @async.handle_cancellation(() => {
            result = Some(session.has_feature_cpp("TRACKING"))
          }),
        )
      })
      received.acquire()
      pending.cancel()
      pending.wait()
      assert_true(result is None)
      assert_true(session.is_closed())
    })
  })
}
