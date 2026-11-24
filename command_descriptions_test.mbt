///|
async test "command catalog reads descriptions in list order and keeps missing names" {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let peer = group.spawn(() => {
        let (tcp, _) = listener.accept()
        defer tcp.close()
        for
          (request, response) in [
            (
              "LIST CMD demo", "BEGIN LIST CMD demo\nCMD demo sample.z\nCMD demo sample.missing\nCMD demo sample.a\nEND LIST CMD demo\n",
            ),
            (
              "GET CMDDESC demo sample.z", "CMDDESC demo sample.z \"Data label\"\n",
            ),
            ("GET CMDDESC demo sample.missing", "ERR UNKNOWN-COMMAND\n"),
            ("GET CMDDESC demo sample.a", "CMDDESC demo sample.a \"\"\n"),
            ("VER", "fixture-version\n"),
          ] {
          assert_eq(tcp.read_until("\n"), Some(request))
          tcp.write(response)
        }
        assert_eq(tcp.read_some(), None)
      })
      let client = @moonnut.Client::new(
        "127.0.0.1",
        port=listener.addr.port(),
        security=Plaintext,
      )
      let session = client.connect()
      defer session.close()
      let values = session.list_command_descriptions("demo")
      assert_eq(values.length(), 3)
      assert_eq(values["sample.z"], "Data label")
      assert_eq(values["sample.missing"], "sample.missing")
      assert_eq(values["sample.a"], "")
      assert_eq(session.get_server_version(), "fixture-version")
      session.close()
      peer.wait()
    })
  })
}

///|
async test "empty command catalog finishes after LIST through the Client API" {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let peer = group.spawn(() => {
        let (tcp, _) = listener.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST CMD demo"))
        tcp.write("BEGIN LIST CMD demo\nEND LIST CMD demo\n")
        assert_eq(tcp.read_some(), None)
      })
      let client = @moonnut.Client::new(
        "127.0.0.1",
        port=listener.addr.port(),
        security=Plaintext,
      )
      assert_true(client.list_command_descriptions("demo").is_empty())
      peer.wait()
    })
  })
}

///|
async test "a concurrent version query waits for the command description lookup" {
  let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
  defer listener.close()
  let received = @async.Semaphore(1, initial_value=0)
  let finish_list = @async.Semaphore(1, initial_value=0)
  @async.with_timeout(3000, () => {
    @async.with_task_group(group => {
      let peer = group.spawn(() => {
        let (tcp, _) = listener.accept()
        defer tcp.close()
        assert_eq(tcp.read_until("\n"), Some("LIST CMD demo"))
        received.release()
        finish_list.acquire()
        tcp.write("BEGIN LIST CMD demo\nCMD demo label\nEND LIST CMD demo\n")
        assert_eq(tcp.read_until("\n"), Some("GET CMDDESC demo label"))
        tcp.write("CMDDESC demo label\n")
        assert_eq(tcp.read_until("\n"), Some("VER"))
        tcp.write("fixture-version\n")
      })
      let session = @moonnut.Client::new(
        "127.0.0.1",
        port=listener.addr.port(),
        security=Plaintext,
      ).connect()
      defer session.close()
      let catalog = group.spawn(() => session.list_command_descriptions("demo"))
      received.acquire()
      let version = group.spawn(() => {
        finish_list.release()
        session.get_server_version()
      })
      assert_eq(catalog.wait()["label"], "label")
      assert_eq(version.wait(), "fixture-version")
      peer.wait()
    })
  })
}
