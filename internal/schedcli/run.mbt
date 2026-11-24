///|
fn now_seconds() -> Int64 {
  (@env.now() / 1000UL).reinterpret_as_int64()
}

///|
async fn execute_command(config : SchedConfig, command : String) -> Unit {
  ignore(
    @process.collect_output(config.cmdscript, [command], inherit_env=true, extra_env={
      "LC_ALL": "C",
    }),
  ) catch {
    _ => ()
  }
}

///|
async fn process_event(
  config : SchedConfig,
  upsname : String,
  notify_type : String,
) -> Unit {
  for rule in matching_actions(config, upsname, notify_type) {
    match rule.command {
      Execute => if !rule.arg1.is_empty() { execute_command(config, rule.arg1) }
      Start => {
        guard rule.arg2 is Some(offset) else {
          raise SchedFailure("Error: START-TIMER requires an offset")
        }
        let request = "START " +
          @moonnut.quote_argument(rule.arg1) +
          " " +
          @moonnut.quote_argument(offset) +
          "\n"
        send_request(config.pipefn, request)
      }
      Cancel => {
        let request = "CANCEL " +
          @moonnut.quote_argument(rule.arg1) +
          (if rule.arg2 is Some(fallback) {
            " " + @moonnut.quote_argument(fallback)
          } else {
            ""
          }) +
          "\n"
        send_request(config.pipefn, request, missing_ok=rule.arg2 is None)
      }
    }
  }
}

///|
async fn serve_client(client : Int32, scheduler : Scheduler) -> Unit {
  defer unix_close(client)
  guard read_socket(client) is Some(data) else { return }
  let response = scheduler.handle(@utf8.decode(data), now_seconds())
  write_socket(client, @utf8.encode(response))
}

///|
async fn run_server(config : SchedConfig) -> Unit {
  if config.cmdscript.is_empty() ||
    config.pipefn.is_empty() ||
    config.lockfn.is_empty() {
    raise SchedFailure("Error: --serve requires CMDSCRIPT, PIPEFN and LOCKFN")
  }
  let listener = open_server(config.pipefn)
  defer unix_close_server(listener)
  let scheduler = Scheduler::new(command => execute_command(config, command))
  while true {
    scheduler.fire_due(now_seconds())
    @async.sleep(1)
    let client = accept_client(listener)
    if client > 0 {
      serve_client(client, scheduler) catch {
        _ => ()
      }
    }
  }
}

///|
async fn execute(opt : CliOptions) -> Unit {
  guard opt.config_path is Some(path) else {
    raise SchedFailure("Error: use -f to specify an explicit configuration")
  }
  let config = load_config(path)
  if opt.serve {
    run_server(config)
    return
  }
  guard @env.get_env_var("UPSNAME") is Some(upsname) &&
    @env.get_env_var("NOTIFYTYPE") is Some(notify_type) else {
    raise SchedFailure(
      "Error: environment variables UPSNAME and NOTIFYTYPE must be set",
    )
  }
  process_event(config, upsname, notify_type)
}

///|
pub async fn run() -> Unit {
  let mut exit_code = 0
  try {
    if parse_cli(@env.args()) is Some(opt) {
      execute(opt)
    }
  } catch {
    SchedFailure(message) => {
      @stdio.stderr.write(message + "\n")
      exit_code = 1
    }
    _ => {
      @stdio.stderr.write(
        "Error: scheduling configuration or execution failure\n",
      )
      exit_code = 1
    }
  }
  if exit_code != 0 {
    @env.exit(exit_code)
  }
}
