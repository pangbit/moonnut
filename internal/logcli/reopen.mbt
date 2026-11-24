///|
priv enum PollWake {
  Elapsed
  Sample
  Reopen
}

///|
#cfg(not(platform="windows"))
extern "C" fn set_waiting(value : Int32) -> Unit = "moonnut_upslog_set_waiting"

///|
#cfg(not(platform="windows"))
extern "C" fn consume_reopen() -> Int32 = "moonnut_upslog_consume_reopen"

///|
#cfg(not(platform="windows"))
extern "C" fn stop_requested() -> Bool = "moonnut_upslog_stopping"

///|
#cfg(platform="windows")
fn stop_requested() -> Bool {
  false
}

///|
#cfg(not(platform="windows"))
priv struct PollSignals {
  reader : @pipe.PipeRead
  writer : @pipe.PipeWrite
  buffer : FixedArray[Byte]
}

///|
#cfg(not(platform="windows"))
extern "C" fn install_signals(fd : Int32) -> Int32 = "moonnut_upslog_install_signals"

///|
#cfg(not(platform="windows"))
extern "C" fn remove_signals() -> Unit = "moonnut_upslog_remove_signals"

///|
#cfg(not(platform="windows"))
extern "C" fn try_read_wake(fd : Int32) -> Int32 = "moonnut_upslog_try_read_wake"

///|
#cfg(not(platform="windows"))
fn PollSignals::new() -> PollSignals raise {
  let (reader, writer) = @pipe.pipe()
  errdefer reader.close()
  errdefer writer.close()
  if install_signals(writer.fd()) < 0 {
    raise CliFailure("could not install foreground signal handlers")
  }
  { reader, writer, buffer: FixedArray::make(1, b'\x00'), }
}

///|
#cfg(not(platform="windows"))
fn PollSignals::close(self : PollSignals) -> Unit {
  remove_signals()
  self.writer.close()
  self.reader.close()
}

///|
#cfg(not(platform="windows"))
async fn PollSignals::wait_ms(self : PollSignals, delay_ms : Int32) -> PollWake {
  let count = if delay_ms == 0 {
    try_read_wake(self.reader.fd())
  } else {
    set_waiting(1)
    defer set_waiting(0)
    @async.with_timeout_opt(delay_ms, () => self.reader.read(self.buffer)).unwrap_or(
      0,
    )
  }
  if count < 0 {
    raise CliFailure("could not read foreground signal notification")
  }
  if count == 0 {
    Elapsed
  } else if consume_reopen() != 0 {
    Reopen
  } else {
    Sample
  }
}

///|
#cfg(platform="windows")
priv struct PollSignals {}

///|
#cfg(platform="windows")
fn PollSignals::new() -> PollSignals {
  PollSignals::{ }
}

///|
#cfg(platform="windows")
fn PollSignals::close(_self : PollSignals) -> Unit {

}

///|
#cfg(platform="windows")
async fn PollSignals::wait_ms(
  _self : PollSignals,
  delay_ms : Int32,
) -> PollWake {
  if delay_ms > 0 {
    @async.sleep(delay_ms)
  }
  Elapsed
}

///|
/// An early wake advances the reference's scheduled poll time. The next wait
/// can span multiple configured intervals, even though each timer takes Int32 ms.
async fn PollSignals::wait(self : PollSignals, seconds : Int64) -> PollWake {
  let mut remaining = seconds
  while remaining > max_interval_seconds {
    match self.wait_ms((max_interval_seconds * 1000L).to_int()) {
      Elapsed => ()
      event => return event
    }
    remaining -= max_interval_seconds
  }
  self.wait_ms((remaining * 1000L).to_int())
}
