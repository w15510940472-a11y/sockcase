///|
fn show_usage(write : (String) -> Unit) -> Unit {
  write("Usage: sockcase check <suite.json>")
  write(
    "       sockcase run <suite.json> <local-endpoint> [--json | --junit] [--filter <case-name>]",
  )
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
fn run_from_file(
  path : String,
  endpoint : String,
  format : String,
  filter : String?,
) -> Unit {
  if local_endpoint(endpoint) {
    load_suite(path, suite => run_suite(suite, endpoint, format, filter))
  } else {
    input_error("expected a Unix socket path or a local Windows named pipe")
  }
}

///|
fn main {
  let args = cli_args()
  match args {
    ["--help"] | ["-h"] => show_usage(stdout_line)
    ["check", path] =>
      load_suite(path, suite => {
        stdout_line("Valid suite: \{suite.cases.length()} case(s)")
      })
    _ =>
      if args.length() >= 3 && args[0] == "run" {
        let path = args[1]
        let endpoint = args[2]
        let mut format = "text"
        let mut filter : String? = None
        let mut i = 3
        while i < args.length() {
          match args[i] {
            "--json" => {
              format = "json"
              i += 1
            }
            "--junit" => {
              format = "junit"
              i += 1
            }
            "--filter" =>
              if i + 1 < args.length() {
                filter = Some(args[i + 1])
                i += 2
              } else {
                input_error("--filter requires a case name")
                return
              }
            other => {
              input_error("unknown option: \{other}")
              return
            }
          }
        }
        run_from_file(path, endpoint, format, filter)
      } else {
        show_usage(stderr_line)
        exit_code(2)
      }
  }
}
