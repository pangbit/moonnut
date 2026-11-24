///|
test "NUT response parser filters bytes in words and preserves diagnostics" {
  let (tokens, diagnostics) = parse_response(
    @utf8.encode("UPS a \"测试 UPS\" # ignored 设备"),
  )
  assert_eq(tokens, ["UPS", "a", " UPS"])
  let (_, expected) = parse_response(b"\xe6\xb5\x8b\xe8\xaf\x95")
  assert_eq(diagnostics, expected)
  assert_eq(
    parse_response(b"UPS a \"a\xffb\""),
    (
      ["UPS", "a", "ab"],
      "addchar: discarding invalid character (0xffffffff)!\n",
    ),
  )
  assert_eq(
    parse_response(b"UPS a \"a\tb\""),
    (["UPS", "a", "ab"], "addchar: discarding invalid character (0x09)!\n"),
  )
}

///|
test "NUT response parser keeps parseconf partial tokens and default bounds" {
  assert_eq(
    parse_response(b"UPS a \"text#ignored\""),
    (["UPS", "a", "text"], ""),
  )
  assert_eq(
    parse_response(b"UPS a \"unfinished"),
    (["UPS", "a", "unfinished"], ""),
  )
  assert_eq(
    parse_response(b"UPS a value\x00 ignored"),
    (["UPS", "a", "value"], ""),
  )
  let word = "x".repeat(513)
  assert_eq(parse_response(@utf8.encode(word)).0, ["x".repeat(512)])
  assert_eq(parse_response(@utf8.encode("x ".repeat(33))).0.length(), 32)
}

///|
test "GET commands use libupsclient space-only quoting and parseconf escapes" {
  assert_eq(get_command(["VAR", "lab", "ups.status"]), "GET VAR lab ups.status")
  assert_eq(
    get_command(["VAR", "lab #\"\\1", "ups.custom#\"\\1"]),
    "GET VAR \"lab \\#\\\"\\\\1\" ups.custom\\#\\\"\\\\1",
  )
  assert_eq(get_command(["TRACKING", "fixture-id"]), "GET TRACKING fixture-id")
  // Existing command-injection rejection remains part of the typed API.
  let rejected = try {
    ignore(get_command(["VAR", "lab\n", "ups.status"]))
    false
  } catch {
    InvalidArgument(_) => true
    error => raise error
  }
  assert_true(rejected)
}
