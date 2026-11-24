///|
/// Check whether LIST CMD starts successfully, then consume its complete reply.
/// An empty command list is available. A non-BEGIN first line is unavailable and
/// leaves the session usable. Transport and post-BEGIN errors still propagate.
///
/// ```mbt nocheck
/// async test "check UPS availability" {
///   let available = session.check_ups_available("demo")
/// }
/// ```
pub async fn Session::check_ups_available(self : Session, ups : String) -> Bool {
  ignore(quote_argument(ups))
  with_optional_timeout(self.timeout_ms, () => {
    self.mutex.acquire()
    defer self.mutex.release()
    if self.closed {
      raise ConnectionClosed
    }
    let mut complete = false
    defer @async.protect_from_cancel(() => {
      if !complete {
        self.disconnect_unlocked()
      }
    })
    self.received = 0
    self.write("LIST CMD " + quote_argument(ups))
    let first = self.raw_line()
    if first != "BEGIN LIST CMD " + ups {
      complete = true
      return false
    }
    while true {
      let row = self.line()
      if row.length() == 4 &&
        row[0] == "END" &&
        row[1] == "LIST" &&
        row[2] == "CMD" &&
        row[3] == ups {
        break
      }
    }
    complete = true
    true
  })
}

///|
/// Open a short-lived session and check LIST CMD without executing a UPS command.
pub async fn Client::check_ups_available(self : Client, ups : String) -> Bool {
  ignore(quote_argument(ups))
  self.with_session(session => session.check_ups_available(ups))
}
