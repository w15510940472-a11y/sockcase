///|
fn show_usage(write : (String) -> Unit) -> Unit {
  write("Usage: sockcase check <suite.json>")
}

///|
fn input_error(message : String) -> Unit {
  stderr_line(message)
  exit_code(2)
}

///|
fn load_suite(path : String, run : (@spec.Suite) -> Unit) -> Unit {
  read_manifest(
    path,
    source => {
      try @spec.parse_suite(source) catch {
        @spec.Invalid(..) as err => input_error(err.message())
      } noraise {
        suite => run(suite)
      }
    },
    err => input_error("cannot read manifest: \{err}"),
  )
}

///|
fn main {
  match cli_args() {
    ["--help"] | ["-h"] => show_usage(stdout_line)
    ["check", path] =>
      load_suite(path, suite => {
        stdout_line("Valid suite: \{suite.cases.length()} case(s)")
      })
    _ => {
      show_usage(stderr_line)
      exit_code(2)
    }
  }
}
