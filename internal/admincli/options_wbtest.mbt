///|
test "endpoint parses bracketed IPv6 and reference numeric prefixes" {
  assert_eq(endpoint("demo@[::1]:3494"), ("demo", "::1", 3494))
  assert_eq(endpoint("demo@[::1]"), ("demo", "::1", 3493))
  assert_eq(endpoint("demo@127.0.0.1:3493tail"), ("demo", "127.0.0.1", 3493))
}

///|
test "endpoint rejects incomplete addresses" {
  for value in ["demo@[]:3493", "demo@[::1", "demo@localhost:"] {
    let rejected = try {
      ignore(endpoint(value))
      false
    } catch {
      CliFailure(_) => true
      error => raise error
    }
    assert_true(rejected)
  }
}
