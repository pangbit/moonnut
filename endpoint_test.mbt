///|
test "public endpoint parsers preserve defaults and selected C prefixes" {
  assert_eq(@moonnut.split_ups_name("demo"), {
    name: "demo",
    host: "localhost",
    port: 3493,
  })
  assert_eq(@moonnut.split_ups_name("demo@example.org:3494"), {
    name: "demo",
    host: "example.org",
    port: 3494,
  })
  assert_eq(@moonnut.split_ups_name("demo@[::1]"), {
    name: "demo",
    host: "::1",
    port: 3493,
  })
  assert_eq(@moonnut.split_ups_name("demo@[::1]suffix"), {
    name: "demo",
    host: "::1",
    port: 3493,
  })
  assert_eq(@moonnut.split_ups_name("demo@example.org: +03494tail"), {
    name: "demo",
    host: "example.org",
    port: 3494,
  })
  assert_eq(@moonnut.split_addr(":3493"), { host: "3493", port: 3493, })
}

///|
test "public endpoint parsers reject invalid definitions" {
  for
    value in [
      "", "@host", "demo:3493", "demo@", "demo@host:", "demo@[::1", "demo@host:0",
      "demo@host:65536", "demo@host:abc",
    ] {
    let rejected = try {
      ignore(@moonnut.split_ups_name(value))
      false
    } catch {
      @moonnut.InvalidArgument(_) => true
      _ => false
    }
    assert_true(rejected)
  }
  for
    value in [
      "", "host:", "[::1", "host:0", "host:65536", "host:abc", "host::3493",
    ] {
    let rejected = try {
      ignore(@moonnut.split_addr(value))
      false
    } catch {
      @moonnut.InvalidArgument(_) => true
      _ => false
    }
    assert_true(rejected)
  }
}
