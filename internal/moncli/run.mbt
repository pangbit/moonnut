///|
fn now_seconds() -> Int64 {
  (@env.now() / 1000UL).reinterpret_as_int64()
}

///|
async fn execute(opt : CliOptions) -> Unit {
  guard opt.config_path is Some(path) else {
    raise CliFailure(
      "Error: use -f to specify an explicit monitoring configuration",
    )
  }
  let timeout = connect_timeout(opt.connect_timeout)
  let config = load_config(path, timeout)
  let monitor = Monitor::new(config, () => now_seconds())
  defer @async.protect_from_cancel(() => monitor.close())
  monitor.run()
}

///|
pub async fn run() -> Unit {
  let mut exit_code = 0
  try {
    if parse_cli(@env.args()) is Some(opt) {
      execute(opt)
    }
  } catch {
    CliFailure(message) => {
      @stdio.stderr.write(message + "\n")
      exit_code = 1
    }
    _ => {
      @stdio.stderr.write("Error: monitoring or connection failure\n")
      exit_code = 1
    }
  }
  if exit_code != 0 {
    @env.exit(exit_code)
  }
}
