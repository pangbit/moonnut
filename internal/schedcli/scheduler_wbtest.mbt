///|
test "timer offsets follow the selected strtol prefix behavior" {
  assert_eq(parse_offset("  +12seconds"), 12L)
  assert_eq(parse_offset("-1"), -1L)
  assert_eq(parse_offset("not-a-number"), 0L)
  assert_eq(parse_offset(""), 0L)
  assert_eq(parse_offset("92233720368547758070"), 9223372036854775807L)
}

///|
async test "timer queue preserves duplicate cancellation and insertion order" {
  let commands : Array[String] = []
  let scheduler = Scheduler::new(command => commands.push(command))
  assert_eq(scheduler.handle("START \"same name\" 2seconds\n", 100L), "OK\n")
  assert_eq(scheduler.handle("START \"same name\" 0\n", 100L), "OK\n")
  assert_eq(scheduler.handle("START ignored -1\n", 100L), "OK\n")
  assert_eq(scheduler.timers.length(), 2)
  assert_eq(scheduler.timers[0].deadline, 102L)
  assert_eq(
    scheduler.handle("CANCEL \"same name\" \"unused fallback\"\n", 101L),
    "OK\n",
  )
  assert_eq(commands, [])
  assert_eq(scheduler.handle("CANCEL \"same name\"\n", 101L), "OK\n")
  assert_eq(scheduler.handle("CANCEL missing fallback\n", 101L), "OK\n")
  assert_eq(commands, ["fallback"])
  assert_eq(scheduler.timers.length(), 0)
  assert_eq(scheduler.handle("START second 2\n", 200L), "OK\n")
  assert_eq(scheduler.handle("START third 1\n", 200L), "OK\n")
  scheduler.fire_due(200L)
  assert_eq(commands, ["fallback"])
  scheduler.fire_due(201L)
  assert_eq(commands, ["fallback", "third"])
  assert_eq(scheduler.timers.map(timer => timer.name), ["second"])
  scheduler.fire_due(202L)
  assert_eq(commands, ["fallback", "third", "second"])
  assert_eq(scheduler.timers.length(), 0)
  assert_eq(scheduler.handle("START incomplete\n", 300L), "ERR UNKNOWN\n")
  assert_eq(scheduler.handle("BOGUS value\n", 300L), "ERR UNKNOWN\n")
}
