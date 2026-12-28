///|
priv struct Runner {
  session : @spec.Session
  timeout_ms : Int32
  done : (Int32, String?) -> Unit
  mut socket : Socket?
  mut timer : Timer?
  mut timer_step : Int32
  mut connected : Bool
  mut writing : Bool
  mut finished : Bool
}

///|
fn Runner::clear_timer(self : Runner) -> Unit {
  if self.timer is Some(timer) {
    stop_timer(timer)
    self.timer = None
  }
}

///|
fn Runner::finish(self : Runner, step : Int32, failure : String?) -> Unit {
  if self.finished {
    return
  }
  self.finished = true
  self.clear_timer()
  if self.socket is Some(socket) {
    destroy_socket(socket)
  }
  (self.done)(step, failure)
}

///|
fn Runner::arm(self : Runner, step : Int32, ms : Int32) -> Unit {
  if self.timer is Some(_) && self.timer_step == step {
    return
  }
  self.clear_timer()
  self.timer_step = step
  self.timer = Some(
    start_timer(ms, () => {
      self.timer = None
      if step == 0 {
        self.finish(0, Some("connection timed out"))
      } else {
        self.writing = false
        self.session.timed_out(step)
        self.drive()
      }
    }),
  )
}

///|
fn Runner::transport_error(self : Runner, message : String) -> Unit {
  let step = if self.connected { self.session.step() } else { 0 }
  self.finish(step, Some("socket error: \{message}"))
}

///|
fn Runner::drive(self : Runner) -> Unit {
  guard self.connected && !self.finished && !self.writing else { return }
  let action = self.session.next()
  let step = self.session.step()
  match action {
    Pass => self.finish(step - 1, None)
    Fail(message) => self.finish(step, Some(message))
    Await(ms) | QuietFor(ms) => self.arm(step, ms)
    Write(payload) => {
      guard self.socket is Some(socket) else {
        self.transport_error("socket unavailable")
        return
      }
      self.writing = true
      self.arm(step, self.timeout_ms)
      write_socket(
        socket,
        payload,
        () => {
          if !self.finished {
            self.writing = false
            self.session.written()
            self.drive()
          }
        },
        message => self.transport_error(message),
      )
    }
  }
}

///|
fn run_case(
  spec : @spec.Case,
  endpoint : String,
  done : (Int32, String?) -> Unit,
) -> Unit {
  let run : Runner = {
    session: @spec.Session::new(spec),
    timeout_ms: spec.timeout_ms,
    done,
    socket: None,
    timer: None,
    timer_step: 0,
    connected: false,
    writing: false,
    finished: false,
  }
  run.arm(0, spec.timeout_ms)
  run.socket = Some(
    connect_local(
      endpoint,
      () => {
        run.connected = true
        run.clear_timer()
        run.drive()
      },
      bytes => {
        if !run.finished {
          run.session.receive(bytes)
          run.drive()
        }
      },
      () => {
        run.session.end()
        run.drive()
      },
      message => run.transport_error(message),
    ),
  )
}

///|
fn run_suite(
  suite : @spec.Suite,
  endpoint : String,
  format : String,
  filter : String?,
) -> Unit {
  let selected : Array[@spec.Case] = []
  for c in suite.cases {
    match filter {
      Some(name) if c.name != name => continue
      _ => selected.push(c)
    }
  }
  if selected.is_empty() {
    stderr_line("no matching case found")
    exit_code(2)
    return
  }
  let results : Array[CaseResult] = []
  fn next_case(index : Int32) {
    if index == selected.length() {
      finish_report(results, format)
      return
    }
    let spec = selected[index]
    run_case(spec, endpoint, (step, failure) => {
      let result : CaseResult = { name: spec.name, step, failure, }
      results.push(result)
      if format == "text" {
        result.print()
      }
      next_case(index + 1)
    })
  }
  next_case(0)
}
