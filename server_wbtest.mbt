///|
async test "server information preserves raw text and protocol errors" {
  fixture("Network UPS Tools  upsd 2.8.4 # \"build\"\r\n", expected="VER\n", client => {
    assert_eq(
      client.get_server_version(),
      "Network UPS Tools  upsd 2.8.4 # \"build\"",
    )
  })
  fixture("1.3\n", expected="NETVER\n", client => {
    assert_eq(client.get_net_version(), "1.3")
  })
  fixture("1.3\n", expected="PROTVER\n", client => {
    assert_eq(client.get_protocol_version(), "1.3")
  })
  fixture("Commands: HELP VER\n", expected="HELP\n", client => {
    assert_eq(client.get_help(), "Commands: HELP VER")
  })
  fixture("ERR FEATURE-NOT-SUPPORTED\n", expected="NETVER\n", client => {
    let rejected = try {
      ignore(client.get_net_version())
      false
    } catch {
      Server("FEATURE-NOT-SUPPORTED") => true
      err => raise err
    }
    assert_true(rejected)
  })
}

///|
async test "login counts and client addresses are read without LOGIN" {
  fixture("NUMLOGINS lab 2\n", expected="GET NUMLOGINS lab\n", client => {
    assert_eq(client.get_num_logins("lab"), 2)
  })
  fixture(
    "BEGIN LIST CLIENT lab\nCLIENT lab 127.0.0.1\nCLIENT lab ::1\nCLIENT lab 127.0.0.1\nEND LIST CLIENT lab\n",
    expected="LIST CLIENT \"lab\"\n",
    client => {
      assert_eq(client.list_clients("lab"), ["127.0.0.1", "::1", "127.0.0.1"])
    },
  )
  for value in ["-1", "2147483648", "2x", "\"\""] {
    fixture("NUMLOGINS lab " + value + "\n", expected="GET NUMLOGINS lab\n", client => {
      let rejected = try {
        ignore(client.get_num_logins("lab"))
        false
      } catch {
        Protocol(_) => true
        err => raise err
      }
      assert_true(rejected)
    })
  }
}

///|
async test "echoed query tokens follow libupsclient ASCII case matching" {
  fixture(
    "VAR unused server.version \"2.8.4\"\n",
    expected="GET VAR unused SERVER.VERSION\n",
    client => assert_eq(client.get_var("unused", "SERVER.VERSION"), "2.8.4"),
  )
  fixture(
    "begin list client LAB\nclient lab 127.0.0.1\nEND LIST CLIENT Lab\n",
    expected="LIST CLIENT \"lab\"\n",
    client => assert_eq(client.list_clients("lab"), ["127.0.0.1"]),
  )
}

///|
async test "read timeout restarts for each transport read without an overall deadline" {
  let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer server.close()
  @async.with_timeout(2000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        let (tcp, _) = server.accept()
        defer tcp.close()
        ignore(tcp.read_until("\n"))
        for part in ["BEGIN ", "LIST ", "UPS\n", "END ", "LIST ", "UPS\n"] {
          @async.sleep(40)
          tcp.write(part)
        }
      })
      let client = Client::new(
        "127.0.0.1",
        port=server.addr.port(),
        security=Plaintext,
        read_timeout_ms=150,
      )
      assert_eq(client.list_ups(), [])
    })
  })
  @async.with_task_group(group => {
    group.spawn_bg(() => {
      let (tcp, _) = server.accept()
      defer tcp.close()
      ignore(tcp.read_until("\n"))
      @async.sleep(100)
    })
    let client = Client::new(
      "127.0.0.1",
      port=server.addr.port(),
      security=Plaintext,
      read_timeout_ms=20,
    )
    let expired = try {
      ignore(client.list_ups())
      false
    } catch {
      @async.TimeoutError => true
      err => raise err
    }
    assert_true(expired)
  })
}

///|
async test "C++ client addresses group by UPS and omit empty groups" {
  session_fixture(
    [
      (
        "LIST UPS", "BEGIN LIST UPS\nUPS spare\nUPS rack\nUPS desk\nUPS rack\nEND LIST UPS",
      ),
      ("LIST CLIENT desk", "BEGIN LIST CLIENT desk\nEND LIST CLIENT desk"),
      (
        "LIST CLIENT rack", "BEGIN LIST CLIENT rack\nCLIENT rack 2001:db8::1\nCLIENT rack 192.0.2.1\nCLIENT rack 2001:db8::1\nEND LIST CLIENT rack",
      ),
      (
        "LIST CLIENT spare", "BEGIN LIST CLIENT spare\nCLIENT spare 192.0.2.7\nEND LIST CLIENT spare",
      ),
      ("VER", "fixture-version"),
    ],
    session => {
      let clients = session.list_device_clients_cpp()
      assert_eq(clients.length(), 2)
      assert_eq(clients["rack"], ["192.0.2.1", "2001:db8::1"])
      assert_eq(clients["spare"], ["192.0.2.7"])
      assert_eq(session.get_server_version(), "fixture-version")
    },
  )
}

///|
async test "C++ bound device lists its registered client addresses" {
  session_fixture(
    [
      ("GET UPSDESC rack", "UPSDESC rack Rack"),
      (
        "LIST CLIENT rack", "BEGIN LIST CLIENT rack\nCLIENT rack 2001:db8::1\nCLIENT rack 192.0.2.2\nCLIENT rack 2001:db8::1\nEND LIST CLIENT rack",
      ),
      ("LIST CLIENT rack", "BEGIN LIST CLIENT rack\nEND LIST CLIENT rack"),
      ("GET UPSDESC missing", "ERR UNKNOWN-UPS"),
    ],
    session => {
      let device = session.get_device_cpp("rack")
      assert_eq(device.get_clients(), ["192.0.2.2", "2001:db8::1"])
      assert_true(device.get_clients().is_empty())
      let missing = session.get_device_cpp("missing")
      try missing.get_clients() catch {
        InvalidDevice => ()
        error => raise error
      } noraise {
        _ => fail("expected InvalidDevice")
      }
    },
  )
}

///|
async test "bound device reads login counts alongside registered client addresses" {
  session_fixture(
    [
      ("GET UPSDESC rack", "UPSDESC rack initial"),
      ("GET NUMLOGINS rack", "NUMLOGINS rack 0"),
      ("LIST CLIENT rack", "BEGIN LIST CLIENT rack\nEND LIST CLIENT rack"),
      ("GET NUMLOGINS rack", "NUMLOGINS rack 2"),
      (
        "LIST CLIENT rack", "BEGIN LIST CLIENT rack\nCLIENT rack 192.0.2.2\nCLIENT rack 192.0.2.2\nEND LIST CLIENT rack",
      ),
      ("GET UPSDESC rack", "UPSDESC rack complete"),
    ],
    session => {
      let rack = session.get_device_cpp("rack")
      assert_eq(rack.get_num_logins(), 0)
      assert_true(rack.get_clients().is_empty())
      assert_eq(rack.get_num_logins(), 2)
      assert_eq(rack.get_clients(), ["192.0.2.2"])
      assert_eq(rack.get_description(), "complete")
    },
  )
}

///|
async test "C++ client addresses handle empty discovery and single-UPS lookup" {
  fixture("BEGIN LIST UPS\nEND LIST UPS\n", client => {
    assert_true(client.list_device_clients_cpp().is_empty())
  })
  fixture(
    "BEGIN LIST CLIENT rack\nCLIENT rack 192.0.2.8\nCLIENT rack 192.0.2.8\nEND LIST CLIENT rack\n",
    expected="LIST CLIENT rack\n",
    client => assert_eq(client.get_device_clients_cpp("rack"), ["192.0.2.8"]),
  )
}

///|
async test "C++ client addresses propagate a per-UPS error and allow another query" {
  session_fixture(
    [
      ("LIST UPS", "BEGIN LIST UPS\nUPS a\nUPS b\nUPS c\nEND LIST UPS"),
      (
        "LIST CLIENT a", "BEGIN LIST CLIENT a\nCLIENT a 192.0.2.1\nEND LIST CLIENT a",
      ),
      ("LIST CLIENT b", "ERR UNKNOWN-UPS"),
      ("VER", "fixture-version"),
    ],
    session => {
      expect_session_error(
        () => ignore(session.list_device_clients_cpp()),
        "UNKNOWN-UPS",
      )
      assert_eq(session.get_server_version(), "fixture-version")
    },
  )
}

///|
async test "all registered clients retain repeated addresses in discovery order" {
  session_fixture(
    [
      (
        "LIST UPS", "BEGIN LIST UPS\nUPS spare Spare\nUPS rack Rack\nUPS desk Desk\nUPS desk Desk\nEND LIST UPS",
      ),
      (
        "LIST CLIENT spare", "BEGIN LIST CLIENT spare\nCLIENT spare 192.0.2.7\nEND LIST CLIENT spare",
      ),
      (
        "LIST CLIENT rack", "BEGIN LIST CLIENT rack\nCLIENT rack 2001:db8::1\nCLIENT rack 192.0.2.1\nCLIENT rack 2001:db8::1\nEND LIST CLIENT rack",
      ),
      ("LIST CLIENT desk", "BEGIN LIST CLIENT desk\nEND LIST CLIENT desk"),
      ("VER", "fixture-version"),
    ],
    session => {
      let clients = session.list_all_clients()
      assert_eq(clients.length(), 2)
      assert_eq(clients["spare"], ["192.0.2.7"])
      assert_eq(clients["rack"], ["2001:db8::1", "192.0.2.1", "2001:db8::1"])
      assert_eq(session.get_server_version(), "fixture-version")
    },
  )
}

///|
async test "all registered clients handle empty discovery and a removed device" {
  fixture("BEGIN LIST UPS\nEND LIST UPS\n", client => {
    assert_true(client.list_all_clients().is_empty())
  })
  session_fixture(
    [
      ("LIST UPS", "BEGIN LIST UPS\nUPS a First\nUPS b Second\nEND LIST UPS"),
      (
        "LIST CLIENT a", "BEGIN LIST CLIENT a\nCLIENT a 192.0.2.1\nEND LIST CLIENT a",
      ),
      ("LIST CLIENT b", "ERR UNKNOWN-UPS"),
      (
        "LIST VAR \"a\"", "BEGIN LIST VAR a\nVAR a ups.status \"OL\"\nEND LIST VAR a",
      ),
      ("VER", "fixture-version"),
    ],
    session => {
      expect_session_error(
        () => ignore(session.list_all_clients()),
        "UNKNOWN-UPS",
      )
      assert_eq(session.list_vars("a"), [{ name: "ups.status", value: "OL", }])
      assert_eq(session.get_server_version(), "fixture-version")
    },
  )
}
