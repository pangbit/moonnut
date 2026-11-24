///|
priv struct Poller {
  client : @moonnut.Client
  mut session : @moonnut.Session?
}

///|
priv struct Monitored {
  target : Target
  logfile : String
  poller : Poller
}

///|
priv struct LogOutput {
  mut file : @fs.File?
}

///|
async fn Poller::start(self : Poller) -> Unit {
  try {
    self.session = Some(self.client.connect())
  } catch {
    @os_error.OSError(_) as error if error.is_ECONNREFUSED() =>
      @stdio.stderr.write(
        "Warning: initial connect failed: Connection failure: Connection refused\n",
      )
    _ => @stdio.stderr.write("Warning: initial connect failed\n")
  }
}

///|
async fn Poller::begin_poll(self : Poller) -> Unit {
  if self.session is Some(session) {
    if session.is_closed() {
      try session.reconnect() catch {
        _ => ()
      } noraise {
        _ => ()
      }
    }
  } else {
    try {
      self.session = Some(self.client.connect())
    } catch {
      _ => ()
    }
  }
}

///|
async fn Poller::get_var(self : Poller, ups : String, name : String) -> String {
  match self.session {
    Some(session) if !session.is_closed() =>
      session.get_var(ups, name) catch {
        _ => "NA"
      }
    _ => "NA"
  }
}

///|
async fn Poller::disconnect(self : Poller) -> Unit {
  if self.session is Some(session) {
    ignore(session.disconnect() catch { _ => () })
  }
}

///|
async fn LogOutput::write(self : LogOutput, text : String) -> Unit {
  match self.file {
    Some(file) => file.write(text)
    None => @stdio.stdout.write(text)
  }
}

///|
fn LogOutput::close(self : LogOutput) -> Unit {
  if self.file is Some(file) {
    file.close()
  }
}

///|
async fn open_logfile(path : String) -> @fs.File {
  @fs.open(
    path,
    mode=@fs.WriteOnly,
    append=true,
    create_mode=@fs.OpenOrCreate,
    permission=0o644,
  )
}

///|
async fn LogOutput::reopen(self : LogOutput, path : String) -> Unit {
  if self.file is Some(previous) {
    let file = open_logfile(path) catch {
      @os_error.OSError(_) =>
        raise CliFailure("could not reopen logfile " + path)
      error => raise error
    }
    self.file = Some(file)
    previous.close()
  }
}

///|
fn now_seconds() -> Int64 {
  (@env.now() / 1000UL).reinterpret_as_int64()
}

///|
async fn expand_targets(opt : Options, timeout : Int32) -> Array[TargetSpec] {
  let expanded : Array[TargetSpec] = []
  for spec in opt.targets {
    if spec.target.ups != "*" {
      expanded.push(spec)
      continue
    }
    let client = @moonnut.Client::new(
      spec.target.host,
      port=spec.target.port,
      connect_timeout_ms=timeout,
    )
    let session = client.connect()
    defer session.close()
    let devices = session.list_ups()
    session.disconnect()
    if devices.is_empty() {
      @stdio.stderr.write(
        "Data server at " +
        spec.target.host +
        ":" +
        spec.target.port.to_string() +
        " does not currently serve any devices\n",
      )
      continue
    }
    for index in 0..<devices.length() {
      let device = devices[devices.length() - 1 - index]
      let monhost = device.name +
        "@" +
        spec.target.host +
        ":" +
        spec.target.port.to_string()
      expanded.push({
        target: {
          ups: device.name,
          host: spec.target.host,
          port: spec.target.port,
          monhost,
        },
        logfile: spec.logfile,
      })
    }
  }
  if expanded.is_empty() {
    raise CliFailure("Error: Queries failed to find anything")
  }
  expanded
}

///|
async fn execute(opt : Options) -> Unit {
  if opt.targets.is_empty() {
    raise CliFailure(
      "Error: No UPS defined for monitoring - use -s <system> or -m <ups,logfile>",
    )
  }
  let timeout = connect_timeout(opt.connect_timeout)
  let targets = expand_targets(opt, timeout)
  let format = if opt.prefix_upshost {
    "%UPSHOST%%t" + opt.format
  } else {
    opt.format
  }
  let segments = compile_format(format)
  let signals = PollSignals::new()
  defer signals.close()
  let monitors : Array[Monitored] = []
  let outputs : Map[String, LogOutput] = Map([])
  defer @async.protect_from_cancel(() => {
    for monitor in monitors {
      monitor.poller.disconnect()
    }
    for _, output in outputs {
      output.close()
    }
  })
  for spec in targets {
    let poller : Poller = {
      client: @moonnut.Client::new(
        spec.target.host,
        port=spec.target.port,
        connect_timeout_ms=timeout,
      ),
      session: None,
    }
    @stdio.stdout.write(
      "logging status of " +
      spec.target.monhost +
      " to " +
      (if spec.logfile == "-" { "stdout" } else { spec.logfile }) +
      " (" +
      opt.interval.to_string() +
      "s intervals)\n",
    )
    poller.start()
    monitors.push({ target: spec.target, logfile: spec.logfile, poller, })
    if outputs.get(spec.logfile) is None {
      outputs[spec.logfile] = {
        file: if spec.logfile == "-" {
          None
        } else {
          let file = open_logfile(spec.logfile) catch {
            @os_error.OSError(code, ..) => {
              let detail = @os_error.OSError(code, context="open")
              raise CliFailure(
                "could not open logfile \{spec.logfile}: \{detail}",
              )
            }
            error => raise error
          }
          Some(file)
        },
      }
    } else if !format.contains("%UPSHOST%") {
      if spec.logfile != "-" {
        @stdio.stderr.write(
          "NOTE: File " + spec.logfile + " is already receiving other logs\n",
        )
      }
      @stdio.stderr.write(
        "NOTE: Consider adding %UPSHOST% to the log formatting string, e.g. pass -N on CLI\n",
      )
    }
  }
  let mut next_poll = 0L
  let mut completed = 0L
  while !stop_requested() {
    let now = now_seconds()
    let delay = if next_poll > now {
      let delay = next_poll - now
      next_poll += opt.interval
      delay
    } else {
      next_poll = now + opt.interval
      0L
    }
    if signals.wait(delay) is Reopen {
      for path, output in outputs {
        output.reopen(path)
      }
    }
    for monitor in monitors {
      monitor.poller.begin_poll()
      let line = render(segments, monitor.target.monhost, name => {
        monitor.poller.get_var(monitor.target.ups, name)
      })
      outputs[monitor.logfile].write(line + "\n")
      if opt.interval > 30L {
        monitor.poller.disconnect()
      }
    }
    completed += 1L
    if opt.loops > 0L && completed >= opt.loops {
      break
    }
  }
}

///|
pub async fn run() -> Unit {
  let mut exit_code = 0
  try {
    if parse_options(@env.args()) is Some(opt) {
      execute(opt)
    }
  } catch {
    CliFailure(message) => {
      @stdio.stderr.write(message + "\n")
      exit_code = 1
    }
    _ => {
      @stdio.stderr.write("Error: logging or connection failure\n")
      exit_code = 1
    }
  }
  if exit_code != 0 {
    @env.exit(exit_code)
  }
}
