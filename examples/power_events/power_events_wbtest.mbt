///|
test "power and alarm events use changes in the selected variables" {
  let watch = Watch::new()
  let sample = (text : String) => {
    watch.observe(@moonnut.parse_upsc_snapshot(text))
  }
  assert_eq(sample("ups.status: OL CHRG"), [])
  let battery = "ups.status: OB LB ALARM"
  assert_eq(sample(battery + "\nups.alarm: Input: low"), [
    "ONBATT", "LOWBATT", "ALARM Input: low",
  ])
  assert_eq(sample(battery), [])
  assert_eq(sample(battery + "\nups.alarm: Input: low"), [])
  assert_eq(sample(battery + "\nups.alarm: Replace battery"), [
    "ALARM Replace battery",
  ])
  assert_eq(sample("ups.status: OL CHRG"), ["NOTALARM", "ONLINE"])
  assert_eq(sample("ups.status: OL"), [])
}

///|
test "interleaved snapshots distinguish the same UPS name on two services" {
  let watches : Map[String, Watch] = Map([])
  let rack_a = "ups@rack-a:3493"
  let rack_b = "ups@rack-b:3493"
  let frames : Array[(String, String, Array[String])] = [
    (rack_a, "OL", []),
    (rack_b, "OL", []),
    (rack_a, "OB", ["ONBATT"]),
    (rack_b, "OB", ["ONBATT"]),
    (rack_a, "OB", []),
    (rack_b, "OB", []),
    (rack_a, "OB LB", ["LOWBATT"]),
    (rack_b, "OB LB", ["LOWBATT"]),
    (rack_a, "OL", ["ONLINE"]),
    (rack_b, "OB LB", []),
    (rack_b, "OL", ["ONLINE"]),
  ]
  for frame in frames {
    let (ups, status, expected) = frame
    let rows = @moonnut.parse_upsc_snapshot("ups.status: " + status)
    let events = observe_named(watches, ups, rows)
    let want : Array[Json] = expected.map(event => {
      "ups": @json.to_json(ups),
      "event": @json.to_json(event),
    })
    assert_eq(events, want)
  }
}
