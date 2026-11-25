///|
/// Status is a space-separated set of exact, case-sensitive flags, not one enum.
/// Keep unknown flags and the original value; do not infer a safe shutdown policy.
fn status_flags(value : String) -> Array[String] {
  value
  .split(" ")
  .filter(part => !part.is_empty())
  .map(part => part.to_owned())
  .to_array()
}

///|
fn print_snapshot_readings(
  rows : Array[@moonnut.Variable],
  charging_flag : Bool,
) -> Unit {
  // None marks a repeated variable name.
  let readings : Map[String, String?] = {}
  for row in rows {
    readings[row.name] = if readings.contains(row.name) {
      None
    } else {
      Some(row.value)
    }
  }
  let charging = match readings.get("battery.charger.status") {
    None => charging_flag.to_string()
    Some(Some("charging")) => "true"
    Some(Some("discharging" | "floating" | "resting")) => "false"
    _ => "unknown"
  }
  println("charging=" + charging)
  for row in rows {
    if readings[row.name] is None {
      continue
    }
    if row.name == "ups.alarm" {
      println(row.name + "=" + row.value)
    } else if row.name == "battery.runtime" {
      if @moonnut.format_battery_runtime(row.value) is Some(duration) {
        println("battery_runtime=" + duration)
      }
    } else if (
        row.name
        is ("battery.charger.status"
        | "battery.status"
        | "battery.date"
        | "battery.date.maintenance"
        | "battery.mfr.date"
        | "battery.packs"
        | "battery.packs.external"
        | "battery.packs.bad"
        | "input.source"
        | "input.transfer.reason"
        | "ups.beeper.status"
        | "ups.test.result"
        | "ups.test.date") ||
        row.is_ambient_field("name") ||
        row.is_ambient_field("present")
      ) &&
      !row.value.is_empty() {
      println(row.name + "=" + row.value)
    } else if row.battery_charge_reading() is Some(charge) {
      let value = match charge {
        Approximation(text) => text
        _ => row.value + " %"
      }
      println(row.name + "=" + value)
    } else if row.battery_voltage_reading() is Some(_) {
      println(row.name + "=" + row.value + " V")
    } else if row.load_percent() is Some(_) {
      println(row.name + "=" + row.value + " %")
    } else if row.input_line_reading() is Some(reading) {
      let unit = match reading {
        Volts(_) => "V"
        Hertz(_) => "Hz"
      }
      println(row.name + "=" + row.value + " " + unit)
    } else if row.output_voltage_volts() is Some(_) {
      println(row.name + "=" + row.value + " V")
    } else if row.output_frequency_hz() is Some(_) {
      println(row.name + "=" + row.value + " Hz")
    } else if row.temperature_celsius() is Some(_) {
      println(row.name + "=" + row.value + " °C")
    } else if row.relative_humidity_percent() is Some(_) {
      println(row.name + "=" + row.value + " %RH")
    } else if row.outlet_current_amperes() is Some(_) {
      println(row.name + "=" + row.value + " A")
    } else if row.power_reading() is Some(reading) {
      let unit = match reading {
        Watts(_) => "W"
        VoltAmperes(_) => "VA"
      }
      println(row.name + "=" + row.value + " " + unit)
    }
  }
  for outlet in @moonnut.outlet_snapshots(rows) {
    let prefix = "outlet." + outlet.index + "."
    for
      (field, value) in [
        ("id", outlet.id),
        ("name", outlet.name),
        ("desc", outlet.description),
        ("status", outlet.status),
      ] {
      if value is Some(text) {
        println(prefix + field + "=" + text)
      }
    }
  }
}

///|
async fn main {
  let args = @env.args()
  let (raw, rows) = if args.length() > 1 && args[1] == "--snapshot" {
    guard args.length() == 3 else {
      @stdio.stderr.write("Usage: status --snapshot FILE|-\n")
      @env.exit(1)
    }
    let text = try {
      let data = if args[2] == "-" {
        @stdio.stdin.read_all()
      } else {
        @fs.read_file(args[2])
      }
      @moonnut.decode_upsc_snapshot(data.binary())
    } catch {
      _ => {
        @stdio.stderr.write("Could not read the upsc snapshot.\n")
        @env.exit(1)
      }
    }
    guard @moonnut.status_from_upsc_snapshot(text) is Some(value) else {
      @stdio.stderr.write(
        "Expected exactly one ups.status row in the upsc snapshot.\n",
      )
      @env.exit(1)
    }
    let rows = @moonnut.parse_upsc_snapshot(text) catch { _ => [] }
    (value, rows)
  } else if args.length() > 1 {
    (args[1], [])
  } else {
    ("OL CHRG", [])
  }
  let flags = status_flags(raw)
  println("raw=" + raw)
  println("flags=" + flags.join(","))
  println("online=" + flags.contains("OL").to_string())
  println("on_battery=" + flags.contains("OB").to_string())
  println("low_battery=" + flags.contains("LB").to_string())
  println("alarm=" + flags.contains("ALARM").to_string())
  print_snapshot_readings(rows, flags.contains("CHRG"))
  println(
    "Illustration only: empty, unknown or stale status is not proof of healthy power.",
  )
}
