///|
fn assert_listener_refused(path : String) -> Unit raise {
  try open_server(path) catch {
    SchedFailure(_) => ()
  } noraise {
    listener => {
      unix_close_server(listener)
      fail("expected scheduler listener to refuse the path")
    }
  }
}

///|
async test "scheduler leaves existing files and symlinks alone" {
  let dir = @fs.tmpdir(prefix="mn-s")
  defer @fs.rmdir(dir, recursive=true)
  let path = dir + "/pipe"
  let link = dir + "/link"
  @fs.write_file(path, "keep")
  @fs.symlink(link, target=path)
  assert_listener_refused(path)
  assert_listener_refused(link)
  assert_eq(@fs.read_file(path).text(), "keep")
  assert_eq(@fs.read_file(link).text(), "keep")
}

///|
async test "scheduler refuses a writable non-sticky socket directory" {
  let dir = @fs.tmpdir(prefix="mn-s")
  defer @fs.rmdir(dir, recursive=true)
  let shared = dir + "/shared"
  @fs.mkdir(shared)
  @fs.chmod(shared, 0o777)
  let path = shared + "/pipe"
  assert_listener_refused(path)
  assert_false(@fs.exists(path))
}

///|
async test "unix socket exchanges commands, refuses a second listener and cleans up" {
  let dir = @fs.tmpdir(prefix="mn-s")
  defer @fs.rmdir(dir, recursive=true)
  let path = dir + "/pipe"
  {
    let listener = open_server(path)
    defer unix_close_server(listener)
    assert_listener_refused(path)
    let client = unix_connect(@utf8.encode(path))
    assert_true(client >= 0)
    defer unix_close(client)
    let peer = accept_client(listener)
    assert_true(peer > 0)
    defer unix_close(peer)
    write_socket(client, @utf8.encode("START na"))
    write_socket(client, @utf8.encode("me 0\n"))
    let request = read_socket(peer).unwrap()
    assert_eq(@utf8.decode(request), "START name 0\n")
    write_socket(peer, @utf8.encode("OK\n"))
    let response = read_socket(client).unwrap()
    assert_eq(@utf8.decode(response), "OK\n")
  }
  assert_false(@fs.exists(path))
}

///|
async test "scheduler preserves replacement and stale sockets" {
  let dir = @fs.tmpdir(prefix="mn-s")
  defer @fs.rmdir(dir, recursive=true)
  let path = dir + "/pipe"
  let stale = dir + "/previous"
  let replacement = {
    let listener = open_server(path)
    defer unix_close_server(listener)
    @fs.rename(path, stale)
    open_server(path)
  }
  defer unix_close_server(replacement)
  let client = unix_connect(@utf8.encode(path))
  assert_true(client >= 0)
  defer unix_close(client)
  assert_listener_refused(stale)
  assert_true(@fs.exists(stale))
}
