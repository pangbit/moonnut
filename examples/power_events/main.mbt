///|
priv struct Watch {
  mut on_battery : Bool?
  mut low : Bool
  mut on_bypass : Bool
  mut regulation : Array[String]
  mut overloaded : Bool
  mut alarm : Bool
  mut alarm_text : String
}

///|
fn Watch::new() -> Watch {
  {
    on_battery: None,
    low: false,
    on_bypass: false,
    regulation: [],
    overloaded: false,
    alarm: false,
    alarm_text: "",
  }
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
  let bypass = @moonnut.str_contains_token(raw, "BYPASS")
  if self.on_bypass && !bypass {
    events.push("NOTBYPASS")
  }
  let alarm = @moonnut.str_contains_token(raw, "ALARM")
  if self.alarm && !alarm {
    events.push("NOTALARM")
    self.alarm_text = ""
  }
  let regulation : Array[String] = []
  for word in raw.split(" ") {
    if word is ("TRIM" | "BOOST") {
      let flag = word.to_owned()
      if !regulation.contains(flag) {
        regulation.push(flag)
      }
    }
  }
  for flag in ["TRIM", "BOOST"] {
    if self.regulation.contains(flag) && !regulation.contains(flag) {
      events.push("NOT" + flag)
    }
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
  if bypass && !self.on_bypass {
    events.push("BYPASS")
  }
  self.on_bypass = bypass
  if alarm {
    if !self.alarm || (alarm_text is Some(text) && self.alarm_text != text) {
      events.push("ALARM " + alarm_text.unwrap_or("n/a"))
    }
    if alarm_text is Some(text) {
      self.alarm_text = text
    }
  }
  self.alarm = alarm
  let overloaded = @moonnut.str_contains_token(raw, "OVER")
  if self.overloaded != overloaded {
    events.push(if overloaded { "OVER" } else { "NOTOVER" })
    self.overloaded = overloaded
  }
  for flag in regulation {
    if !self.regulation.contains(flag) {
      events.push(flag)
    }
  }
  self.regulation = regulation
  events
}

///|
async fn read_snapshot(file : String) -> Array[@moonnut.Variable] {
  let text = @moonnut.decode_upsc_snapshot(@fs.read_file(file).binary())
  @moonnut.parse_upsc_snapshot(text)
}

///|
fn observe_named(
  watches : Map[String, Watch],
  ups : String,
  rows : Array[@moonnut.Variable],
) -> Array[Json] raise {
  guard !ups.is_empty() else { fail("expected a UPS name") }
  let watch = watches.get_or_init(ups, Watch::new)
  watch
  .observe(rows)
  .map(event => {
    let fields : Map[String, Json] = {
      "ups": @json.to_json(ups),
      "event": @json.to_json(event),
    }
    if event == "ONBATT" {
      match rows.filter(row => row.name == "input.transfer.reason") {
        [reason] if !reason.value.is_empty() =>
          fields["input.transfer.reason"] = @json.to_json(reason.value)
        _ => ()
      }
    } else if event is ("TRIM" | "NOTTRIM" | "BOOST" | "NOTBOOST") {
      match rows.filter(row => row.name == "input.voltage") {
        [row] if row.input_line_reading() is Some(Volts(_)) =>
          fields["input.voltage"] = @json.to_json(row.value)
        _ => ()
      }
    } else if event.has_prefix("ALARM ") &&
      rows.search_by(row => row.name == "ups.alarm") is Some(index) {
      fields["ups.alarm"] = @json.to_json(rows[index].value)
    }
    @json.Json::object(fields)
  })
}

///|
async fn main {
  let args = @env.args()
  try {
    match args[1:] {
      ["--snapshots", .. files] if !files.is_empty() => {
        let watch = Watch::new()
        for file in files {
          watch.observe(read_snapshot(file)).each(println)
        }
      }
      ["--named-snapshots", .. pairs] if !pairs.is_empty() &&
        pairs.length() % 2 == 0 => {
        let watches : Map[String, Watch] = Map([])
        for i = 0; i < pairs.length(); i = i + 2 {
          let events = observe_named(
            watches,
            pairs[i],
            read_snapshot(pairs[i + 1]),
          )
          for event in events {
            println(event.stringify())
          }
        }
      }
      ["--live", address, ups, count] => {
        guard !address.is_empty() && !ups.is_empty() else {
          fail("missing target")
        }
        let polls = @string.parse_int(count)
        guard polls > 0 else { fail("expected a positive sample count") }
        let endpoint = @moonnut.split_addr(address)
        let client = @moonnut.Client::new(endpoint.host, port=endpoint.port)
        let watch = Watch::new()
        let complete = client.with_session(session => {
          let mut complete = true
          for index in 0..<polls {
            let rows = session.list_vars_utf8(ups) catch {
              @moonnut.NutError::Server(code) if code == "DATA-STALE" ||
                code == "DRIVER-NOT-CONNECTED" => {
                @stdio.stderr.write(
                  "Sample \{index + 1} of \{polls}: \{code}\n",
                )
                complete = false
                continue
              }
              error => raise error
            }
            watch.observe(rows).each(println)
          }
          complete
        })
        if !complete {
          @env.exit(1)
        }
      }
      _ => {
        @stdio.stderr.write(
          "Usage: power_events --snapshots FILE... | --named-snapshots UPS FILE [UPS FILE ...] | --live HOST[:PORT] UPS COUNT\n",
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
