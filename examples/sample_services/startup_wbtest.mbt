///|
async test "a ready service delivers its first sample before the other service dials" {
  let a = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer a.close()
  let b = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer b.close()
  let clients = [a, b].map(server => {
    @moonnut.Client::new(
      "127.0.0.1",
      port=server.addr.port(),
      security=Plaintext,
    )
  })
  let allow_dial = @async.Semaphore(1, initial_value=0)
  let entered_start = @async.Semaphore(1, initial_value=0)
  let mut a_dial_started = false
  let records : Array[Json] = []
  @async.with_timeout(4000, () => {
    @async.with_task_group(group => {
      for entry in [(a, "OL"), (b, "OB")] {
        let (server, status) = entry
        group.spawn_bg(() => {
          let (tcp, _) = server.accept()
          defer tcp.close()
          assert_eq(tcp.read_until("\n"), Some("LIST VAR rack"))
          tcp.write(
            "BEGIN LIST VAR rack\nVAR rack ups.status " +
            status +
            "\nEND LIST VAR rack\n",
          )
          assert_eq(tcp.read_some(), None)
        })
      }
      let mut first = true
      monitor(
        clients,
        "rack",
        stream=true,
        start=service => {
          if service.client.get_endpoint().port == a.addr.port() {
            entered_start.release()
            allow_dial.acquire()
            a_dial_started = true
          }
          service.connect()
        },
        next_action=() => {
          guard first else { return None }
          first = false
          entered_start.acquire()
          Some("poll")
        },
        emit=row => {
          records.push(row)
          if records.length() == 1 {
            assert_false(a_dial_started)
            allow_dial.release()
          }
        },
      )
    })
  })
  let expected : Array[Json] = [(b, "OB"), (a, "OL")].map(entry => {
    let (server, status) = entry
    {
      "round": 1,
      "sample": {
        "host": "127.0.0.1",
        "port": @json.to_json(server.addr.port()),
        "ups": "rack",
        "values": { "ups.status": [@json.to_json(status)] },
      },
    }
  })
  assert_eq(records, expected)
}

///|
async test "UTF-8 command files can start with a signature or contain only the signature" {
  let client = @moonnut.Client::new("127.0.0.1", security=Plaintext)
  for (lines, expected) in [(["\u{FEFF}poll\r", "poll"], 2), (["\u{FEFF}"], 0)] {
    let input = lines.iter()
    let mut rounds = 0
    monitor(
      [client],
      "rack",
      stream=false,
      start=_ => (),
      next_action=() => input.next(),
      emit=_ => rounds += 1,
    )
    assert_eq(rounds, expected)
  }
}
