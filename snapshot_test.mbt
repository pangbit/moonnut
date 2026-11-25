///|
test "saved upsc rows have the same shape as a live variable listing" {
  let rows = @moonnut.parse_upsc_snapshot(
    "ups.status: OB LB ALARM\r\nups.alarm: Rack: input low  \r\nups.id: \nups.id:  second\n",
  )
  assert_eq(rows.map(row => row.name), [
    "ups.status", "ups.alarm", "ups.id", "ups.id",
  ])
  assert_eq(rows.map(row => row.value), [
    "OB LB ALARM", "Rack: input low  ", "", " second",
  ])
  assert_true(@moonnut.parse_upsc_snapshot("\r\n").is_empty())
}

///|
test "a saved variable listing must be complete enough to parse every row" {
  for bad in ["ups.status: OL\nincomplete row", ": missing name"] {
    let rejected = try {
      ignore(@moonnut.parse_upsc_snapshot(bad))
      false
    } catch {
      @moonnut.NutError::InvalidArgument(_) => true
      error => raise error
    }
    assert_true(rejected)
  }
  assert_eq(
    @moonnut.status_from_upsc_snapshot("ups.status: OL\nunrelated"),
    Some("OL"),
  )
}

///|
test "saved snapshots recognize a UTF-8 BOM only at the start of the file" {
  let mark = "\u{FEFF}"
  let data = mark + "ups.status: OB\r\nups.id: Rack" + mark + " B\r\n"
  let rows = @moonnut.parse_upsc_snapshot(data)
  assert_eq(rows[0].name, "ups.status")
  assert_eq(rows[1].value, "Rack" + mark + " B")
  assert_eq(@moonnut.status_from_upsc_snapshot(data), Some("OB"))
  assert_eq(
    @moonnut.status_from_upsc_snapshot(
      "ups.id: Rack\n" + mark + "ups.status: OB",
    ),
    None,
  )
  assert_true(@moonnut.parse_upsc_snapshot(mark).is_empty())
}
