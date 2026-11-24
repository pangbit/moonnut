///|
test "status uses exact flags and preserves unknown values" {
  assert_eq(status_flags("OL CHRG"), ["OL", "CHRG"])
  assert_eq(status_flags("OB LB"), ["OB", "LB"])
  assert_eq(status_flags("  OL   FUTURE  "), ["OL", "FUTURE"])
  assert_eq(status_flags(""), [])
  assert_false(status_flags("NOL OLB").contains("OL"))
  assert_false(status_flags("ol").contains("OL"))
}

///|
test "upsc snapshot preserves its single exact status row" {
  assert_eq(
    @moonnut.status_from_upsc_snapshot(
      "ups.status.extra: ignored\r\nups.status:  OL   FUTURE \r\n",
    ),
    Some(" OL   FUTURE "),
  )
  assert_eq(@moonnut.status_from_upsc_snapshot("ups.status: "), Some(""))
  assert_eq(
    @moonnut.status_from_upsc_snapshot("device.model: ups.status: OL\n"),
    None,
  )
  assert_eq(
    @moonnut.status_from_upsc_snapshot("ups.status: OL\nups.status: OB\n"),
    None,
  )
}
