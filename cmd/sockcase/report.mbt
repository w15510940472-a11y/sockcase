///|
priv struct RunOptions {
  format : String
  filter : String?
  tag : String?
  html_out : String?
  capture_out : String?
}

///|
fn finish_report(results : Array[@spec.CaseReport], opts : RunOptions) -> Unit {
  let mut failed = 0
  for r in results {
    if r.failure is Some(_) {
      failed += 1
    }
  }
  let passed = results.length() - failed
  if opts.format == "json" {
    stdout_line(@spec.format_json_report(results, include_transcript=false))
  } else if opts.format == "junit" {
    stdout_line(@spec.format_junit_report(results))
  } else if opts.format == "trace" {
    stdout_line(@spec.format_trace_report(results))
  } else {
    stdout_line("\{passed} passed, \{failed} failed")
  }
  if opts.html_out is Some(path) {
    let html = @spec.format_html_report(results)
    write_output_file(path, html, () => (), msg => {
      stderr_line("warning: failed to write HTML report: \{msg}")
    })
  }
  if opts.capture_out is Some(path) {
    let capture_json = @spec.format_capture_bundle(results)
    write_output_file(path, capture_json, () => (), msg => {
      stderr_line("warning: failed to write capture file: \{msg}")
    })
  }
  if failed > 0 {
    exit_code(1)
  }
}
