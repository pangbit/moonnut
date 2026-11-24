///|
priv suberror CliFailure {
  CliFailure(String)
}

///|
priv struct Options {
  targets : Array[TargetSpec]
  mut legacy_ups : String?
  mut legacy_logfile : String?
  mut interval : Int64
  mut loops : Int64
  mut format : String
  mut prefix_upshost : Bool
  mut connect_timeout : String?
}

///|
priv struct Target {
  ups : String
  host : String
  port : Int32
  monhost : String
}

///|
priv struct TargetSpec {
  target : Target
  logfile : String
}

///|
let default_log_format = "%TIME @Y@m@d @H@M@S% %VAR battery.charge% %VAR input.voltage% %VAR ups.load% [%VAR ups.status%] %VAR ups.temperature% %VAR input.frequency%"

///|
let max_interval_seconds = 2147483L

///|
fn usage() -> Unit {
  println("moonnut upslog (NUT 2.8.4 read-only logger profile, unreleased)")
  println("usage: upslog -s ups[@host[:port]] -l FILE|- [options]")
  println("       upslog -m ups[@host[:port]],FILE [-m ...] [-N] [options]")
  println("       upslog UPS LOGFILE INTERVAL [FORMAT ...]")
  println("Options: -F -i SECONDS -d COUNT -f FORMAT -N -W SECONDS -h -V")
  println(
    "Default interval: 30 seconds; -d 0 keeps polling; -l - writes log records to stdout.",
  )
  println(
    "Supported format escapes: %%, %t, %TIME format%, %ETIME%, %HOST%, %UPSHOST%, %PID%, %VAR name%.",
  )
  println(
    "Foreground mode only. On Unix, SIGUSR1 samples now and SIGHUP reopens log files for append.",
  )
  println(
    "Default: unverified TLS; STARTTLS refusal permits plaintext. No credentials or control requests are used.",
  )
}

///|
fn option_value(
  args : Array[String],
  index : Int32,
  offset : Int32,
) -> (String, Int32) raise CliFailure {
  let arg = args[index]
  if offset + 1 < arg.length() {
    (arg[offset + 1:].to_owned(), index)
  } else if index + 1 < args.length() {
    (args[index + 1], index + 1)
  } else {
    raise CliFailure("Error: missing option value")
  }
}

///|
fn checked_interval(value : String) -> Int64 raise CliFailure {
  let interval = integer_prefix(value)
  if interval < 0L || interval > max_interval_seconds {
    raise CliFailure("Error: invalid polling interval")
  }
  interval
}

///|
fn parse_options(args : Array[String]) -> Options? raise CliFailure {
  let opt : Options = {
    targets: [],
    legacy_ups: None,
    legacy_logfile: None,
    interval: 30L,
    loops: 0L,
    format: default_log_format,
    prefix_upshost: false,
    connect_timeout: None,
  }
  let mut index = 1
  while index < args.length() {
    let arg = args[index]
    if arg == "--" {
      index += 1
      break
    }
    if !arg.has_prefix("-") || arg == "-" {
      break
    }
    let chars = arg.to_array()
    let mut offset = 1
    while offset < chars.length() {
      let ch = chars[offset]
      match ch {
        'h' => {
          usage()
          return None
        }
        'V' => {
          println(
            "moonnut upslog (NUT 2.8.4 read-only logger profile, unreleased)",
          )
          return None
        }
        'F' => () // The logger already runs in the foreground.
        'N' => opt.prefix_upshost = true
        's' | 'l' | 'm' | 'i' | 'd' | 'f' | 'W' => {
          let (value, next) = option_value(args, index, offset)
          index = next
          match ch {
            's' => opt.legacy_ups = Some(value)
            'l' => opt.legacy_logfile = Some(value)
            'f' => opt.format = value
            'W' => opt.connect_timeout = Some(value)
            'i' => opt.interval = checked_interval(value)
            'd' => {
              let loops = @string.parse_int(value.trim()) catch {
                _ => raise CliFailure("Error: invalid max loops")
              }
              if loops < 0 {
                raise CliFailure("Error: invalid max loops")
              }
              opt.loops = loops.to_int64()
            }
            _ => {
              guard value.split_once(",") is Some((monhost, logfile)) else {
                raise CliFailure(
                  "Error: Argument '-m upsspec,logfile' requires exactly 2 components in the tuple",
                )
              }
              if monhost.is_empty() ||
                logfile.is_empty() ||
                logfile.contains(",") {
                raise CliFailure(
                  "Error: Argument '-m upsspec,logfile' requires exactly 2 components in the tuple",
                )
              }
              opt.targets.push({
                target: endpoint(monhost.to_owned()),
                logfile: logfile.to_owned(),
              })
            }
          }
          break
        }
        _ =>
          raise CliFailure(
            "Error: unknown option -" + ch.to_string() + ". Try -h for help.",
          )
      }
      offset += 1
    }
    index += 1
  }
  if index < args.length() {
    let count = args.length() - index
    if count <= 2 {
      usage()
      return None
    }
    opt.legacy_ups = Some(args[index])
    opt.legacy_logfile = Some(args[index + 1])
    opt.interval = checked_interval(args[index + 2])
    if count >= 4 {
      opt.format = args[index + 3:].map(part => part + " ").join("")
    }
  }
  if opt.legacy_ups is Some(_) || opt.legacy_logfile is Some(_) {
    guard opt.legacy_ups is Some(monhost) && opt.legacy_logfile is Some(logfile) else {
      raise CliFailure("Error: both UPS and log filename are required")
    }
    opt.targets.push({ target: endpoint(monhost), logfile, })
  }
  Some(opt)
}

///|
fn integer_prefix(value : String) -> Int64 {
  let chars = value.trim().to_array()
  let mut index = 0
  let mut sign = 1L
  if chars.length() > 0 && (chars[0] == '-' || chars[0] == '+') {
    if chars[0] == '-' {
      sign = -1L
    }
    index = 1
  }
  let mut result = 0L
  while index < chars.length() && chars[index] >= '0' && chars[index] <= '9' {
    if result > 922337203685477580L {
      return if sign < 0 { -9223372036854775807L } else { 9223372036854775807L }
    }
    result = result * 10L + (chars[index].to_int() - 48).to_int64()
    index += 1
  }
  result * sign
}

///|
fn endpoint(value : String) -> Target raise CliFailure {
  let invalid = "Error: invalid UPS definition.  Required format: upsname[@hostname[:port]]"
  let parsed = @moonnut.split_ups_name(value) catch {
    _ => raise CliFailure(invalid)
  }
  { ups: parsed.name, host: parsed.host, port: parsed.port, monhost: value, }
}

///|
async fn connect_timeout(cli_value : String?) -> Int32 {
  let mut timeout = 10000
  for
    (source, value) in [
      (
        "NUT_DEFAULT_CONNECT_TIMEOUT",
        @env.get_env_var("NUT_DEFAULT_CONNECT_TIMEOUT"),
      ),
      ("cli_secs", cli_value),
    ] {
    if value is Some(text) {
      let parsed = Some(@string.parse_double(text.trim())) catch { _ => None }
      match parsed {
        Some(seconds) if seconds >= 0 && seconds <= 2147483.647 =>
          timeout = if seconds == 0 {
            0
          } else {
            (seconds * 1000).to_int().max(1)
          }
        _ =>
          @stdio.stderr.write(
            "upscli_init_default_connect_timeout: " +
            source +
            "='" +
            text +
            "' value was not recognized, ignored\n",
          )
      }
    }
  }
  timeout
}
