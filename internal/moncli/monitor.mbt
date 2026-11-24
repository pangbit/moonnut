///|
#derive(Eq, @debug.Debug)
priv struct NotifyEvent {
  kind : String
  message : String
}

///|
priv struct Monitor {
  config : MonitorConfig
  events : Array[NotifyEvent]
  now : async () -> Int64
  mut last_alarm_value : String
}

///|
fn Monitor::new(config : MonitorConfig, now : async () -> Int64) -> Monitor {
  { config, events: [], now, last_alarm_value: "", }
}

///|
async fn Monitor::authenticate(_ : Monitor, target : MonitorTarget) -> Unit {
  guard target.session is Some(session) else {
    raise CliFailure("Error: no monitoring session")
  }
  if session.request_line("USERNAME " + target.username) != "OK" {
    raise CliFailure("Error: monitoring username was rejected")
  }
  if session.request_line("PASSWORD " + target.password) != "OK" {
    raise CliFailure("Error: monitoring password was rejected")
  }
  if session.request_line("LOGIN " + target.ups) != "OK" {
    raise CliFailure("Error: monitoring LOGIN was rejected")
  }
}

///|
async fn Monitor::ensure_connected(
  self : Monitor,
  target : MonitorTarget,
) -> Bool {
  if target.session is Some(session) {
    if !session.is_closed() {
      return true
    }
    try {
      session.reconnect()
      self.authenticate(target)
      return true
    } catch {
      _ => {
        session.close()
        return false
      }
    }
  }
  try {
    let session = target.client.connect()
    target.session = Some(session)
    self.authenticate(target)
    true
  } catch {
    _ => {
      if target.session is Some(session) {
        session.close()
      }
      false
    }
  }
}

///|
fn format_notification(
  config : MonitorConfig,
  kind : String,
  ups : String,
  extra : String,
) -> String {
  let template = match config.rules.get(kind) {
    Some(rule) => rule.message.unwrap_or(stock_messages[kind])
    None => stock_messages[kind]
  }
  match template.find("%s") {
    None => template
    Some(index) => {
      let first = template[:index].to_owned() +
        ups +
        template[index + 2:].to_owned()
      match first.find("%s") {
        Some(second) =>
          first[:second].to_owned() + extra + first[second + 2:].to_owned()
        None => first
      }
    }
  }
}

///|
async fn Monitor::notify(
  self : Monitor,
  target : MonitorTarget,
  kind : String,
  extra : String,
) -> Unit {
  let rule = self.config.rules.get(kind)
  if rule is Some(rule) && rule.ignore {
    return
  }
  let message = format_notification(self.config, kind, target.sys, extra)
  self.events.push({ kind, message, })
  if rule is Some(rule) && rule.exec {
    guard self.config.notify_cmd is Some(command) else {
      raise CliFailure("Error: EXEC notification requires NOTIFYCMD")
    }
    ignore(
      @process.collect_output(command, [message], inherit_env=true, extra_env={
        "LC_ALL": "C",
        "UPSNAME": target.sys,
        "NOTIFYTYPE": kind,
      }),
    )
  }
}

///|
async fn Monitor::comm_failed(self : Monitor, target : MonitorTarget) -> Unit {
  if target.commstate != 0 {
    target.commstate = 0
    self.notify(target, "COMMBAD", "")
    return
  }
  let now = (self.now)()
  if now - target.last_success >= self.config.nocomm_warning &&
    now - target.last_nocomm_warning > self.config.nocomm_warning {
    self.notify(target, "NOCOMM", "")
    target.last_nocomm_warning = now
  }
}

///|
let known_status_tokens : ReadOnlyArray[String] = [
  "OL", "OB", "LB", "RB", "CAL", "OFF", "BYPASS", "ECO", "ALARM", "OVER", "TRIM",
  "BOOST", "FSD", "HB", "CHRG", "DISCHRG",
]

///|
fn canonical_status(token : String) -> String {
  for known in known_status_tokens {
    if token.equal_ignore_ascii_case(known) {
      return known
    }
  }
  token
}

///|
fn canonical_other(token : String) -> String {
  let out = StringBuilder()
  for ch in token {
    if ch >= 'A' && ch <= 'Z' {
      out.write_char((ch.to_int() + 32).unsafe_to_char())
    } else {
      out.write_char(ch)
    }
  }
  out.to_string()
}

///|
fn other_tokens(tokens : Array[String]) -> (Array[String], Array[String]) {
  let values : Array[String] = []
  let state : Array[String] = []
  for token in tokens {
    if !known_status_tokens.contains(canonical_status(token)) {
      values.push(token)
      let state_token = canonical_other(token)
      if !state.contains(state_token) {
        state.push(state_token)
      }
    }
  }
  state.sort_by((a, b) => @utf8.encode(a).lexical_compare(@utf8.encode(b)))
  (values, state)
}

///|
async fn read_alarm(target : MonitorTarget) -> String? {
  guard target.session is Some(session) else { return None }
  Some(session.get_var_values(target.ups, "ups.alarm").join(" ")) catch {
    _ => None
  }
}

///|
async fn read_buzzwords(
  session : @moonnut.Session,
  ups : String,
  name : String,
) -> String {
  session.get_var_values(ups, name).join(" ") catch {
    @moonnut.NutError::Server("VAR-NOT-SUPPORTED") => ""
    error => raise error
  }
}

///|
async fn Monitor::parse_status(
  self : Monitor,
  target : MonitorTarget,
  value : String,
  alarm_reader : async () -> String?,
  buzzword : String,
  buzzword_x : String,
  now : Int64,
) -> Unit {
  if value.is_empty() {
    self.comm_failed(target)
    return
  }
  // A slow poll must not age a status before it is observed.
  target.last_success = (self.now)()
  if target.commstate == 0 {
    self.notify(target, "COMMOK", "")
  }
  target.commstate = 1
  let tokens : Array[String] = value
    .split(" ")
    .filter(token => !token.is_empty())
    .map(token => token.to_owned())
    .to_array()
  let statuses = tokens.map(canonical_status)
  if !value.contains("LB") {
    target.low_batt = false
  }
  if !value.contains("FSD") {
    target.fsd = false
  }
  if !value.contains("CAL") && target.cal {
    self.notify(target, "NOTCAL", "")
    target.cal = false
  }
  if !value.contains("OFF") && target.off {
    self.notify(target, "NOTOFF", "")
    target.off = false
  }
  if !value.contains("BYPASS") && target.bypass {
    self.notify(target, "NOTBYPASS", "")
    target.bypass = false
  }
  if !value.contains("ALARM") && target.alarm {
    self.notify(target, "NOTALARM", "")
    target.alarm = false
  }
  if !value.contains("OVER") && target.over {
    self.notify(target, "NOTOVER", "")
    target.over = false
  }
  if !value.contains("TRIM") && target.trim {
    self.notify(target, "NOTTRIM", "")
    target.trim = false
  }
  if !value.contains("BOOST") && target.boost {
    self.notify(target, "NOTBOOST", "")
    target.boost = false
  }
  let eco_buzzword = (
      !buzzword.is_empty() &&
      (
        !buzzword.contains(":ECO") ||
        !buzzword.contains(":ESS") ||
        !buzzword.contains(":HE") ||
        !buzzword.contains(":SMART")
      )
    ) ||
    (
      !buzzword_x.is_empty() &&
      (
        !buzzword_x.contains(":ECO") ||
        !buzzword_x.contains(":ESS") ||
        !buzzword_x.contains(":HE") ||
        !buzzword_x.contains(":SMART")
      )
    )
  if !value.contains("ECO") && !eco_buzzword && target.eco {
    self.notify(target, "NOTECO", "")
    target.eco = false
  } else if eco_buzzword && !target.eco {
    self.notify(target, "ECO", "")
    target.eco = true
  }
  for token in statuses {
    match token {
      "OB" => {
        if target.linestate != 0 {
          self.notify(target, "ONBATT", "")
        }
        target.linestate = 0
      }
      "OL" =>
        if target.linestate != 1 {
          if target.linestate != -1 {
            self.notify(target, "ONLINE", "")
          }
          target.linestate = 1
        }
      "LB" =>
        if !target.low_batt {
          self.notify(target, "LOWBATT", "")
          target.low_batt = true
        }
      "RB" =>
        if now - target.last_rb_warning > self.config.rb_warning {
          self.notify(target, "REPLBATT", "")
          target.last_rb_warning = now
        }
      "CAL" =>
        if !target.cal {
          self.notify(target, "CAL", "")
          target.cal = true
        }
      "OFF" =>
        if !target.off {
          self.notify(target, "OFF", "")
          target.off = true
        }
      "BYPASS" =>
        if !target.bypass {
          self.notify(target, "BYPASS", "")
          target.bypass = true
        }
      "ECO" =>
        if !target.eco {
          self.notify(target, "ECO", "")
          target.eco = true
        }
      "ALARM" => {
        let alarm_value = alarm_reader()
        if !target.alarm {
          self.notify(target, "ALARM", alarm_value.unwrap_or("n/a"))
          self.last_alarm_value = alarm_value.unwrap_or("")
        } else if alarm_value is Some(value) && self.last_alarm_value != value {
          self.notify(target, "ALARM", value)
          self.last_alarm_value = value
        }
        target.alarm = true
      }
      "OVER" =>
        if !target.over {
          self.notify(target, "OVER", "")
          target.over = true
        }
      "TRIM" =>
        if !target.trim {
          self.notify(target, "TRIM", "")
          target.trim = true
        }
      "BOOST" =>
        if !target.boost {
          self.notify(target, "BOOST", "")
          target.boost = true
        }
      "FSD" =>
        if !target.fsd {
          self.notify(target, "FSD", "")
          target.fsd = true
        }
      _ => ()
    }
  }
  let (other, state) = other_tokens(tokens)
  if state != target.other_tokens {
    if state.is_empty() {
      self.notify(target, "NOTOTHER", "")
    } else {
      self.notify(target, "OTHER", other.join(" "))
    }
    target.other_tokens = state
  }
}

///|
async fn Monitor::poll_target(
  self : Monitor,
  target : MonitorTarget,
  now : Int64,
) -> Unit {
  if !self.ensure_connected(target) {
    self.comm_failed(target)
    return
  }
  guard target.session is Some(session) else {
    self.comm_failed(target)
    return
  }
  self.poll_connected(target, session, now)
}

///|
async fn Monitor::poll_connected(
  self : Monitor,
  target : MonitorTarget,
  session : @moonnut.Session,
  now : Int64,
) -> Unit {
  try {
    let status = session.get_var_values(target.ups, "ups.status").join(" ")
    let buzzword = read_buzzwords(session, target.ups, "ups.mode.buzzwords")
    let buzzword_x = read_buzzwords(
      session,
      target.ups,
      "experimental.ups.mode.buzzwords",
    )
    self.parse_status(
      target,
      status,
      () => read_alarm(target),
      buzzword,
      buzzword_x,
      now,
    )
  } catch {
    _ => self.comm_failed(target)
  }
}

///|
async fn Monitor::poll_once(self : Monitor) -> Unit {
  let now = (self.now)()
  for target in self.config.targets {
    self.poll_target(target, now)
  }
}

///|
fn Monitor::interval(self : Monitor) -> Int64 {
  if self.config.targets.any(target => {
      target.linestate == 0 ||
      target.low_batt ||
      target.off ||
      target.bypass ||
      target.alarm ||
      target.over ||
      target.fsd
    }) {
    self.config.alert_interval
  } else {
    self.config.poll_interval
  }
}

///|
async fn Monitor::run(self : Monitor) -> Unit {
  while true {
    self.poll_once()
    @async.sleep((self.interval() * 1000L).to_int())
  }
}

///|
async fn Monitor::close(self : Monitor) -> Unit {
  for target in self.config.targets {
    if target.session is Some(session) {
      ignore(session.disconnect() catch { _ => () })
    }
  }
}
