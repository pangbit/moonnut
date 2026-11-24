///|
#cfg(not(platform="windows"))
fn init {
  // The foreground poller handles Ctrl-C and SIGHUP through its wake pipe.
  @signal.set_global_cancellation_signals([SIGTERM])
}

///|
async fn main {
  @logcli.run()
}
