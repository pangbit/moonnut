///|
priv suberror SchedFailure {
  SchedFailure(String)
}

///|
priv enum AtCommand {
  Start
  Cancel
  Execute
}

///|
priv struct AtRule {
  notify_type : String
  upsname : String
  command : AtCommand
  arg1 : String
  arg2 : String?
}

///|
priv struct SchedConfig {
  mut cmdscript : String
  mut pipefn : String
  mut lockfn : String
  rules : Array[AtRule]
}

///|
priv struct CliOptions {
  mut config_path : String?
  mut serve : Bool
}

///|
fn usage() -> Unit {
  println(
    "moonnut upssched (NUT 2.8.4 foreground scheduling profile, unreleased)",
  )
  println("usage: upssched -f CONFIG [--serve]")
  println("Event mode requires UPSNAME and NOTIFYTYPE.")
  println(
    "--serve runs the explicit foreground timer socket; no daemon is created.",
  )
  println(
    "CMDSCRIPT is executed directly with one opaque argument, not through a shell.",
  )
}

///|
fn parse_cli(args : Array[String]) -> CliOptions? raise SchedFailure {
  let opt : CliOptions = { config_path: None, serve: false, }
  let mut index = 1
  while index < args.length() {
    match args[index] {
      "-h" => {
        usage()
        return None
      }
      "-V" => {
        println(
          "moonnut upssched (NUT 2.8.4 foreground scheduling profile, unreleased)",
        )
        return None
      }
      "--serve" => {
        opt.serve = true
        index += 1
      }
      "-f" => {
        if index + 1 >= args.length() {
          raise SchedFailure("Error: missing option value")
        }
        opt.config_path = Some(args[index + 1])
        index += 2
      }
      _ => raise SchedFailure("Error: unsupported option " + args[index])
    }
  }
  Some(opt)
}

///|
fn AtRule::matches(
  self : AtRule,
  upsname : String,
  notify_type : String,
) -> Bool {
  (self.upsname == upsname || self.upsname == "*") &&
  self.notify_type.equal_ignore_ascii_case(notify_type)
}

///|
fn matching_actions(
  config : SchedConfig,
  upsname : String,
  notify_type : String,
) -> Array[AtRule] {
  config.rules.filter(rule => rule.matches(upsname, notify_type))
}

///|
fn parse_rule(
  config : SchedConfig,
  tokens : Array[String],
) -> Unit raise SchedFailure {
  if config.cmdscript.is_empty() ||
    config.pipefn.is_empty() ||
    config.lockfn.is_empty() {
    raise SchedFailure(
      "Error: CMDSCRIPT, PIPEFN and LOCKFN must precede AT rules",
    )
  }
  if tokens.length() < 5 || tokens.length() > 6 {
    raise SchedFailure("Error: AT requires four or five arguments")
  }
  let command = match tokens[3] {
    "START-TIMER" => Start
    "CANCEL-TIMER" => Cancel
    "EXECUTE" => Execute
    _ => raise SchedFailure("Error: unsupported AT command " + tokens[3])
  }
  if command is Start && tokens.length() != 6 {
    raise SchedFailure("Error: START-TIMER requires a timer name and offset")
  }
  config.rules.push({
    notify_type: tokens[1],
    upsname: tokens[2],
    command,
    arg1: tokens[4],
    arg2: if tokens.length() == 6 {
      Some(tokens[5])
    } else {
      None
    },
  })
}

///|
async fn load_config(path : String) -> SchedConfig {
  let config : SchedConfig = {
    cmdscript: "",
    pipefn: "",
    lockfn: "",
    rules: [],
  }
  let text = @fs.read_file(path).text()
  for line in text.split("\n") {
    let tokens = @moonnut.parse_line(line.to_owned())
    if tokens.is_empty() {
      continue
    }
    match tokens[0] {
      "CMDSCRIPT" | "PIPEFN" | "LOCKFN" => {
        if tokens.length() != 2 || tokens[1].is_empty() {
          raise SchedFailure("Error: invalid " + tokens[0])
        }
        let current = if tokens[0] == "CMDSCRIPT" {
          config.cmdscript
        } else if tokens[0] == "PIPEFN" {
          config.pipefn
        } else {
          config.lockfn
        }
        if !current.is_empty() {
          raise SchedFailure("Error: duplicate " + tokens[0])
        }
        if tokens[0] == "CMDSCRIPT" {
          config.cmdscript = tokens[1]
        } else if tokens[0] == "PIPEFN" {
          config.pipefn = tokens[1]
        } else {
          config.lockfn = tokens[1]
        }
      }
      "AT" => parse_rule(config, tokens)
      _ => raise SchedFailure("Error: unsupported directive " + tokens[0])
    }
  }
  config
}
