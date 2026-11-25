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
fn snapshot_runtime(text : String) -> String? {
  let rows = @moonnut.parse_upsc_snapshot(text) catch { _ => return None }
  match rows.filter(row => row.name == "battery.runtime") {
    [row] => @moonnut.format_battery_runtime(row.value)
    _ => None
  }
}

///|
async fn main {
  let args = @env.args()
  let (raw, runtime) = if args.length() > 1 && args[1] == "--snapshot" {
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
    (value, snapshot_runtime(text))
  } else if args.length() > 1 {
    (args[1], None)
  } else {
    ("OL CHRG", None)
  }
  let flags = status_flags(raw)
  println("raw=" + raw)
  println("flags=" + flags.join(","))
  println("online=" + flags.contains("OL").to_string())
  println("on_battery=" + flags.contains("OB").to_string())
  println("low_battery=" + flags.contains("LB").to_string())
  println("charging=" + flags.contains("CHRG").to_string())
  if runtime is Some(duration) {
    println("battery_runtime=" + duration)
  }
  println(
    "Illustration only: empty, unknown or stale status is not proof of healthy power.",
  )
}
