///|
fn show_usage(write : (String) -> Unit) -> Unit {
  write("Usage: sockcase check <suite.json> [--verbose]")
  write(
    "       sockcase run <suite.json> <local-endpoint> [--json | --junit | --trace] [--html <out.html>] [--save-capture <out.json>] [--filter <pattern>] [--tag <tag>]",
  )
  write(
    "       sockcase replay <suite.json> <capture.json> [--json | --junit | --trace] [--html <out.html>] [--filter <pattern>] [--tag <tag>]",
  )
}

///|
fn input_error(message : String) -> Unit {
  stderr_line(message)
  exit_code(2)
}

///|
fn load_bundle(path : String, run : (@spec.SuiteBundle) -> Unit) -> Unit {
  read_manifest(
    path,
    source => {
      try @spec.parse_suite_bundle(source) catch {
        @spec.Invalid(..) as err => input_error(err.message())
      } noraise {
        bundle => run(bundle)
      }
    },
    err => input_error("cannot read manifest: \{err}"),
  )
}

///|
fn parse_run_options(args : FixedArray[String], start : Int32) -> RunOptions? {
  let mut format = "text"
  let mut filter : String? = None
  let mut tag : String? = None
  let mut html_out : String? = None
  let mut capture_out : String? = None
  let mut i = start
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
      "--trace" => {
        format = "trace"
        i += 1
      }
      "--filter" =>
        if i + 1 < args.length() {
          filter = Some(args[i + 1])
          i += 2
        } else {
          input_error("--filter requires a case name or glob pattern")
          return None
        }
      "--tag" =>
        if i + 1 < args.length() {
          tag = Some(args[i + 1])
          i += 2
        } else {
          input_error("--tag requires a tag name")
          return None
        }
      "--html" =>
        if i + 1 < args.length() {
          html_out = Some(args[i + 1])
          i += 2
        } else {
          input_error("--html requires an output path")
          return None
        }
      "--save-capture" =>
        if i + 1 < args.length() {
          capture_out = Some(args[i + 1])
          i += 2
        } else {
          input_error("--save-capture requires an output path")
          return None
        }
      other => {
        input_error("unknown option: \{other}")
        return None
      }
    }
  }
  Some({ format, filter, tag, html_out, capture_out, })
}

///|
fn run_from_file(path : String, endpoint : String, opts : RunOptions) -> Unit {
  if local_endpoint(endpoint) {
    load_bundle(path, bundle => run_suite(bundle, endpoint, opts))
  } else {
    input_error("expected a Unix socket path or a local Windows named pipe")
  }
}

///|
fn replay_from_files(
  suite_path : String,
  capture_path : String,
  opts : RunOptions,
) -> Unit {
  load_bundle(suite_path, bundle => {
    read_manifest(
      capture_path,
      raw_cap => {
        try @spec.parse_capture_bundle(raw_cap) catch {
          @spec.Invalid(..) as err => input_error(err.message())
        } noraise {
          captures =>
            match
              @spec.replay_suite(
                bundle,
                captures,
                filter=opts.filter,
                tag=opts.tag,
              ) {
              Err(msg) => input_error(msg)
              Ok(reports) => {
                if opts.format == "text" {
                  for r in reports {
                    stdout_line(r.format_line())
                    if r.detail is Some(d) {
                      stdout_line(d)
                    }
                  }
                }
                finish_report(reports, opts)
              }
            }
        }
      },
      err => input_error("cannot read capture: \{err}"),
    )
  })
}

///|
fn main {
  let args = cli_args()
  match args {
    ["--help"] | ["-h"] => show_usage(stdout_line)
    ["check", path] =>
      load_bundle(path, bundle => {
        stdout_line("Valid suite: \{bundle.suite.cases.length()} case(s)")
      })
    ["check", path, "--verbose"] =>
      load_bundle(path, bundle => {
        stdout_line(
          "Valid suite: \{bundle.suite.cases.length()} case(s), \{bundle.vars.length()} default var(s)",
        )
        for c in bundle.suite.cases {
          let tags = bundle.tags.get(c.name).unwrap_or([])
          let tag_str = if tags.is_empty() {
            ""
          } else {
            " [" + tags.join(",") + "]"
          }
          stdout_line(
            "  - \{c.name} (\{c.steps.length()} steps, \{c.timeout_ms} ms)\{tag_str}",
          )
        }
      })
    _ =>
      if args.length() >= 3 && args[0] == "run" {
        if parse_run_options(args, 3) is Some(opts) {
          run_from_file(args[1], args[2], opts)
        }
      } else if args.length() >= 3 && args[0] == "replay" {
        if parse_run_options(args, 3) is Some(opts) {
          replay_from_files(args[1], args[2], opts)
        }
      } else {
        show_usage(stderr_line)
        exit_code(2)
      }
  }
}
