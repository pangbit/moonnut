///|
priv suberror CliFailure {
  CliFailure(String)
}

///|
priv struct MonitorTarget {
  sys : String
  ups : String
  host : String
  port : Int32
  power_value : Int32
  username : String
  password : String
  client : @moonnut.Client
  mut session : @moonnut.Session?
  mut commstate : Int32
  mut linestate : Int32
  mut low_batt : Bool
  mut cal : Bool
  mut off : Bool
  mut bypass : Bool
  mut eco : Bool
  mut alarm : Bool
  mut over : Bool
  mut trim : Bool
  mut boost : Bool
  mut fsd : Bool
  mut other_tokens : Array[String]
  mut last_success : Int64
  mut last_nocomm_warning : Int64
  mut last_rb_warning : Int64
}

///|
priv struct NotifyRule {
  message : String?
  exec : Bool
  ignore : Bool
}

///|
priv struct MonitorConfig {
  targets : Array[MonitorTarget]
  mut min_supplies : Int32
  mut poll_interval : Int64
  mut alert_interval : Int64
  mut deadtime : Int64
  mut nocomm_warning : Int64
  mut rb_warning : Int64
  mut notify_cmd : String?
  rules : Map[String, NotifyRule]
}

///|
priv struct CliOptions {
  mut config_path : String?
  mut connect_timeout : String?
}

///|
let stock_messages : Map[String, String] = {
  "ONLINE": "UPS %s on line power",
  "ONBATT": "UPS %s on battery",
  "LOWBATT": "UPS %s battery is low",
  "COMMOK": "Communications with UPS %s established",
  "COMMBAD": "Communications with UPS %s lost",
  "NOCOMM": "UPS %s is unavailable",
  "OTHER": "UPS %s: has at least one unclassified status token: [%s]",
  "NOTOTHER": "UPS %s has no unclassified status tokens anymore",
  "FSD": "UPS %s: forced shutdown in progress",
  "REPLBATT": "UPS %s battery needs to be replaced",
  "CAL": "UPS %s: calibration in progress",
  "NOTCAL": "UPS %s: calibration finished",
  "OFF": "UPS %s: administratively OFF or asleep",
  "NOTOFF": "UPS %s: no longer administratively OFF or asleep",
  "BYPASS": "UPS %s: on bypass (powered, not protecting)",
  "NOTBYPASS": "UPS %s: no longer on bypass",
  "ECO": "UPS %s: in ECO mode (as defined by vendor)",
  "NOTECO": "UPS %s: no longer in ECO mode",
  "ALARM": "UPS %s: one or more active alarms: [%s]",
  "NOTALARM": "UPS %s is no longer in an alarm state (no active alarms)",
  "OVER": "UPS %s: overloaded",
  "NOTOVER": "UPS %s: no longer overloaded",
  "TRIM": "UPS %s: trimming incoming voltage",
  "NOTTRIM": "UPS %s: no longer trimming incoming voltage",
  "BOOST": "UPS %s: boosting incoming voltage",
  "NOTBOOST": "UPS %s: no longer boosting incoming voltage",
}

///|
fn usage() -> Unit {
  println("moonnut upsmon (NUT 2.8.4 monitoring-core profile, unreleased)")
  println("usage: upsmon -f CONFIG [-F] [-W SECONDS]")
  println(
    "Only secondary MONITOR targets and EXEC/IGNORE notifications are supported.",
  )
  println(
    "Primary, shutdown actions, WALL/syslog, daemon mode and unknown directives are rejected.",
  )
}

///|
fn parse_cli(args : Array[String]) -> CliOptions? raise CliFailure {
  let opt : CliOptions = { config_path: None, connect_timeout: None, }
  let mut index = 1
  while index < args.length() {
    match args[index] {
      "-h" => {
        usage()
        return None
      }
      "-V" => {
        println(
          "moonnut upsmon (NUT 2.8.4 monitoring-core profile, unreleased)",
        )
        return None
      }
      "-F" => index += 1
      "-f" | "-W" => {
        if index + 1 >= args.length() {
          raise CliFailure("Error: missing option value")
        }
        if args[index] == "-f" {
          opt.config_path = Some(args[index + 1])
        } else {
          opt.connect_timeout = Some(args[index + 1])
        }
        index += 2
      }
      _ => raise CliFailure("Error: unsupported option " + args[index])
    }
  }
  Some(opt)
}

///|
fn endpoint(value : String) -> (String, String, Int32) raise CliFailure {
  let invalid = "Error: invalid UPS definition. Required format: upsname[@hostname[:port]]"
  let parsed = @moonnut.split_ups_name(value) catch {
    _ => raise CliFailure(invalid)
  }
  (parsed.name, parsed.host, parsed.port)
}

///|
fn nonnegative_integer(value : String, name : String) -> Int64 raise CliFailure {
  let parsed = @string.parse_int(value.trim()) catch {
    _ => raise CliFailure("Error: invalid " + name)
  }
  if parsed < 0 {
    raise CliFailure("Error: invalid " + name)
  }
  parsed.to_int64()
}

///|
fn new_target(
  sys : String,
  power_text : String,
  username : String,
  password : String,
  kind : String,
  timeout : Int32,
) -> MonitorTarget raise CliFailure {
  if !kind.equal_ignore_ascii_case("secondary") &&
    !kind.equal_ignore_ascii_case("slave") {
    raise CliFailure("Error: primary/master monitoring is not implemented")
  }
  let power = nonnegative_integer(power_text, "power value")
  if power > 2147483647L {
    raise CliFailure("Error: invalid power value")
  }
  let (ups, host, port) = endpoint(sys)
  let client = @moonnut.Client::new(host, port~, connect_timeout_ms=timeout) catch {
    _ => raise CliFailure("Error: invalid monitoring target")
  }
  {
    sys,
    ups,
    host,
    port,
    power_value: power.to_int(),
    username,
    password,
    client,
    session: None,
    commstate: -1,
    linestate: -1,
    low_batt: false,
    cal: false,
    off: false,
    bypass: false,
    eco: false,
    alarm: false,
    over: false,
    trim: false,
    boost: false,
    fsd: false,
    other_tokens: [],
    last_success: 0L,
    last_nocomm_warning: 0L,
    last_rb_warning: 0L,
  }
}

///|
fn parse_rule_flags(
  kind : String,
  flags : String,
) -> (Bool, Bool) raise CliFailure {
  if flags.is_empty() {
    return (false, false)
  }
  let mut exec = false
  let mut ignore = false
  // NUT uses '+'. Older moonnut configurations used '|'.
  let separator = if flags.contains("+") { "+" } else { "|" }
  for flag in flags.split(separator) {
    match flag {
      "EXEC" => exec = true
      "IGNORE" => ignore = true
      "SYSLOG" | "WALL" =>
        raise CliFailure(
          "Error: WALL/syslog notifications are not implemented for " + kind,
        )
      _ => raise CliFailure("Error: unknown NOTIFYFLAG for " + kind)
    }
  }
  (exec, ignore)
}

///|
async fn load_config(path : String, timeout : Int32) -> MonitorConfig {
  let config : MonitorConfig = {
    targets: [],
    min_supplies: 1,
    poll_interval: 5L,
    alert_interval: 5L,
    deadtime: 15L,
    nocomm_warning: 300L,
    rb_warning: 43200L,
    notify_cmd: None,
    rules: Map([]),
  }
  let text = @fs.read_file(path).text()
  for line in text.split("\n") {
    let tokens = @moonnut.parse_line(line.to_owned())
    if tokens.is_empty() {
      continue
    }
    let directive = tokens[0]
    if directive == "MONITOR" {
      if tokens.length() != 6 {
        raise CliFailure("Error: MONITOR directives require five arguments")
      }
      config.targets.push(
        new_target(
          tokens[1],
          tokens[2],
          tokens[3],
          tokens[4],
          tokens[5],
          timeout,
        ),
      )
      continue
    }
    if directive == "NOTIFYCMD" {
      if tokens.length() != 2 {
        raise CliFailure("Error: NOTIFYCMD requires one executable path")
      }
      config.notify_cmd = Some(tokens[1])
      continue
    }
    if directive == "NOTIFYMSG" || directive == "NOTIFYFLAG" {
      if tokens.length() != 3 {
        raise CliFailure("Error: invalid " + directive)
      }
      let kind = tokens[1].to_upper()
      if !stock_messages.contains(kind) {
        raise CliFailure("Error: invalid " + directive)
      }
      let current = config.rules.get(kind)
      if directive == "NOTIFYMSG" {
        let (exec, ignore) = match current {
          Some(rule) => (rule.exec, rule.ignore)
          None => (false, false)
        }
        config.rules[kind] = { message: Some(tokens[2]), exec, ignore, }
      } else {
        let (exec, ignore) = parse_rule_flags(kind, tokens[2])
        config.rules[kind] = {
          message: current.map(rule => rule.message).unwrap_or(None),
          exec,
          ignore,
        }
      }
      continue
    }
    if directive == "MINSUPPLIES" {
      if tokens.length() != 2 {
        raise CliFailure("Error: invalid MINSUPPLIES")
      }
      config.min_supplies = nonnegative_integer(tokens[1], "MINSUPPLIES").to_int()
      continue
    }
    if directive == "POLLFREQ" || directive == "POLLFREQALERT" {
      if tokens.length() != 2 {
        raise CliFailure("Error: invalid " + directive)
      }
      let value = nonnegative_integer(tokens[1], directive)
      if directive == "POLLFREQ" {
        config.poll_interval = value
      } else {
        config.alert_interval = value
      }
      continue
    }
    if directive == "DEADTIME" ||
      directive == "NOCOMMWARNTIME" ||
      directive == "RBWARNTIME" {
      if tokens.length() != 2 {
        raise CliFailure("Error: invalid " + directive)
      }
      let value = nonnegative_integer(tokens[1], directive)
      if directive == "DEADTIME" {
        config.deadtime = value
      } else if directive == "NOCOMMWARNTIME" {
        config.nocomm_warning = value
      } else {
        config.rb_warning = value
      }
      continue
    }
    if [
        "SHUTDOWNCMD", "POWERDOWNFLAG", "FINALDELAY", "OFFDURATION", "OBLBDURATION",
      ].contains(directive) {
      raise CliFailure(
        "Error: shutdown-related directive is not implemented: " + directive,
      )
    }
    raise CliFailure("Error: unsupported directive " + directive)
  }
  if config.targets.is_empty() {
    raise CliFailure("Error: no secondary MONITOR targets configured")
  }
  for kind, rule in config.rules {
    if rule.exec && !rule.ignore && config.notify_cmd is None {
      raise CliFailure(
        "Error: EXEC notification for " + kind + " requires NOTIFYCMD",
      )
    }
  }
  config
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
