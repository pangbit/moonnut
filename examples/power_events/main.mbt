///|
priv struct Watch {
  mut on_battery : Bool?
  mut previous_flags : Array[String]
  mut alarm_text : String
}

///|
fn Watch::new() -> Watch {
  { on_battery: None, previous_flags: [], alarm_text: "", }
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
  let flags : Array[String] = []
  for token in raw.split(" ") {
    if token
      is ("OL" | "OB" | "LB" | "ALARM" | "OVER" | "BYPASS" | "TRIM" | "BOOST") {
      let flag = token.to_owned()
      if !flags.contains(flag) {
        flags.push(flag)
      }
    }
  }
  let events = []
  // NUT clears missing states before processing the newly reported words.
  for flag in ["BYPASS", "ALARM", "OVER", "TRIM", "BOOST"] {
    if self.previous_flags.contains(flag) && !flags.contains(flag) {
      events.push("NOT" + flag)
    }
  }
  if !flags.contains("ALARM") {
    self.alarm_text = ""
  }
  let unambiguous_power = flags.contains("OL") != flags.contains("OB")
  for flag in flags {
    let entered = !self.previous_flags.contains(flag)
    match flag {
      "OL" | "OB" if unambiguous_power => {
        let battery = flag == "OB"
        if battery && self.on_battery != Some(true) {
          events.push("ONBATT")
        } else if !battery && self.on_battery == Some(true) {
          events.push("ONLINE")
        }
        self.on_battery = Some(battery)
      }
      "ALARM" => {
        if entered || (alarm_text is Some(text) && self.alarm_text != text) {
          events.push("ALARM " + alarm_text.unwrap_or("n/a"))
        }
        if alarm_text is Some(text) {
          self.alarm_text = text
        }
      }
      "LB" if entered => events.push("LOWBATT")
      "BYPASS" | "OVER" | "TRIM" | "BOOST" if entered => events.push(flag)
      _ => ()
    }
  }
  self.previous_flags = flags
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
