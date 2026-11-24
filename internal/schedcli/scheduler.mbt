///|
priv struct Timer {
  name : String
  deadline : Int64
}

///|
priv struct Scheduler {
  timers : Array[Timer]
  execute : async (String) -> Unit
}

///|
fn Scheduler::new(execute : async (String) -> Unit) -> Scheduler {
  { timers: [], execute, }
}

///|
fn parse_offset(text : String) -> Int64 {
  let chars = text.to_array()
  let mut index = 0
  while index < chars.length() &&
        [' ', '\t', '\n', '\r', '\u000b', '\u000c'].contains(chars[index]) {
    index += 1
  }
  let mut negative = false
  if index < chars.length() && (chars[index] == '+' || chars[index] == '-') {
    negative = chars[index] == '-'
    index += 1
  }
  let mut value = 0L
  while index < chars.length() && chars[index] >= '0' && chars[index] <= '9' {
    let digit = (chars[index].to_int() - '0'.to_int()).to_int64()
    if value > (9223372036854775807L - digit) / 10L {
      value = 9223372036854775807L
    } else {
      value = value * 10L + digit
    }
    index += 1
  }
  if negative {
    -value
  } else {
    value
  }
}

///|
fn Scheduler::start(
  self : Scheduler,
  name : String,
  offset : String,
  now : Int64,
) -> Unit {
  let seconds = parse_offset(offset)
  if seconds >= 0L {
    self.timers.push({ name, deadline: now + seconds, })
  }
}

///|
fn Scheduler::cancel(self : Scheduler, name : String) -> Bool {
  let mut index = 0
  while index < self.timers.length() {
    if self.timers[index].name == name {
      ignore(self.timers.remove(index))
      return true
    }
    index += 1
  }
  false
}

///|
async fn Scheduler::fire_due(self : Scheduler, now : Int64) -> Unit {
  let mut index = 0
  while index < self.timers.length() {
    if now >= self.timers[index].deadline {
      let timer = self.timers[index]
      (self.execute)(timer.name)
      ignore(self.timers.remove(index))
    } else {
      index += 1
    }
  }
}

///|
async fn Scheduler::handle(
  self : Scheduler,
  line : String,
  now : Int64,
) -> String {
  let tokens = @moonnut.parse_line(line.trim_end().to_owned())
  if tokens.length() >= 2 && tokens[0] == "CANCEL" {
    if !self.cancel(tokens[1]) && tokens.length() >= 3 && !tokens[2].is_empty() {
      (self.execute)(tokens[2])
    }
    return "OK\n"
  }
  if tokens.length() >= 3 && tokens[0] == "START" {
    self.start(tokens[1], tokens[2], now)
    return "OK\n"
  }
  "ERR UNKNOWN\n"
}
