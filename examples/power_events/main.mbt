///|
priv struct Watch {
  mut on_battery : Bool?
  mut low : Bool
  mut alarm : Bool
  mut alarm_text : String?
}

///|
/// Evaluate one complete listing for a single device.
fn Watch::observe(
  self : Watch,
  rows : Array[@moonnut.Variable],
) -> Array[String] raise {
  let mut status = None
  let mut alarm_text = None
  for row in rows {
    match row.name {
      "ups.status" => {
        guard status is None else { fail("duplicate ups.status") }
        status = Some(row.value)
      }
      "ups.alarm" => {
        guard alarm_text is None else { fail("duplicate ups.alarm") }
        alarm_text = Some(row.value)
      }
      _ => ()
    }
  }
  guard status is Some(raw) && !raw.trim().is_empty() else {
    fail("missing or empty ups.status")
  }
  let events = []
  let alarm = @moonnut.str_contains_token(raw, "ALARM")
  if self.alarm && !alarm {
    events.push("NOTALARM")
    self.alarm_text = None
  }
  let online = @moonnut.str_contains_token(raw, "OL")
  let battery = @moonnut.str_contains_token(raw, "OB")
  if online != battery {
    if battery && self.on_battery != Some(true) {
      events.push("ONBATT")
    } else if online && self.on_battery == Some(true) {
      events.push("ONLINE")
    }
    self.on_battery = Some(battery)
  }
  let low = @moonnut.str_contains_token(raw, "LB")
  if low && !self.low {
    events.push("LOWBATT")
  }
  self.low = low
  if alarm {
    if !self.alarm || (alarm_text is Some(_) && self.alarm_text != alarm_text) {
      events.push("ALARM " + alarm_text.unwrap_or("n/a"))
    }
    if alarm_text is Some(_) {
      self.alarm_text = alarm_text
    }
  }
  self.alarm = alarm
  events
}

///|
async fn main {
  let args = @env.args()
  let watch : Watch = {
    on_battery: None,
    low: false,
    alarm: false,
    alarm_text: None,
  }
  try {
    match args[1:] {
      ["--snapshots", .. files] if !files.is_empty() =>
        for file in files {
          let text = @fs.read_file(file).text()
          watch.observe(@moonnut.parse_upsc_snapshot(text)).each(println)
        }
      ["--live", address, ups, count] => {
        guard !address.is_empty() && !ups.is_empty() else {
          fail("missing target")
        }
        let polls = @string.parse_int(count)
        guard polls > 0 else { fail("expected a positive sample count") }
        let endpoint = @moonnut.split_addr(address)
        let client = @moonnut.Client::new(endpoint.host, port=endpoint.port)
        client.with_session(session => {
          for _ in 0..<polls {
            watch.observe(session.list_vars(ups)).each(println)
          }
        })
      }
      _ => {
        @stdio.stderr.write(
          "Usage: power_events --snapshots FILE... | --live HOST[:PORT] UPS COUNT\n",
        )
        @env.exit(1)
      }
    }
  } catch {
    _ => {
      @stdio.stderr.write(
        "Could not read a complete power sample. Check the source and its status row.\n",
      )
      @env.exit(1)
    }
  }
}
