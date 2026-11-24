///|
test "power and alarm events use changes in the selected variables" {
  let watch : Watch = {
    on_battery: None,
    low: false,
    alarm: false,
    alarm_text: None,
  }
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
