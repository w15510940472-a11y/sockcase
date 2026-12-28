///|
/// Serializable case execution result used across text, JSON, JUnit, trace, and HTML reporters.
pub(all) struct CaseReport {
  name : String
  step : Int32
  failure : String?
  detail : String?
  transcript : Transcript?
}

///|
/// Format one case status line (`PASS` or `FAIL`) for human console output.
pub fn CaseReport::format_line(self : CaseReport) -> String {
  match self.failure {
    None => "PASS \{self.name} (\{self.step} steps)"
    Some(message) => {
      let location = if self.step == 0 {
        "connect"
      } else {
        "step \{self.step}"
      }
      "FAIL \{self.name} [\{location}]: \{message}"
    }
  }
}

///|
/// Format the complete text summary report across all executed cases.
pub fn format_text_report(results : Array[CaseReport]) -> String {
  let mut failed = 0
  let lines : Array[String] = []
  for r in results {
    lines.push(r.format_line())
    if r.failure is Some(_) {
      failed += 1
      if r.detail is Some(d) {
        lines.push(d)
      }
    }
  }
  let passed = results.length() - failed
  lines.push("\{passed} passed, \{failed} failed")
  lines.join("\n")
}

///|
fn escape_xml(text : String) -> String {
  text
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
  .replace_all(old="\"", new="&quot;")
  .replace_all(old="'", new="&apos;")
}

///|
fn case_report_as_json(self : CaseReport, include_transcript : Bool) -> Json {
  let map : Map[String, Json] = Map([])
  map["name"] = Json::string(self.name)
  map["passed"] = Json::boolean(self.failure is None)
  map["step"] = Json::number(self.step.to_double())
  map["message"] = match self.failure {
    Some(message) => Json::string(message)
    None => Json::null()
  }
  if include_transcript {
    if self.detail is Some(d) {
      map["detail"] = Json::string(d)
    }
    if self.transcript is Some(tr) {
      map["capture"] = tr.to_capture_json()
    }
  }
  Json::object(map)
}

///|
/// Emit the versioned JSON summary report (`version: 1`, `passed`, `failed`, `cases`).
pub fn format_json_report(
  results : Array[CaseReport],
  include_transcript~ : Bool = false,
) -> String {
  let mut failed = 0
  for result in results {
    if result.failure is Some(_) {
      failed += 1
    }
  }
  let passed = results.length() - failed
  let report : Json = {
    "version": Json::number(1.0),
    "passed": Json::number(passed.to_double()),
    "failed": Json::number(failed.to_double()),
    "cases": Json::array(
      results.map(r => case_report_as_json(r, include_transcript)),
    ),
  }
  report.stringify()
}

///|
/// Emit standard JUnit XML for CI test-result ingestion.
pub fn format_junit_report(results : Array[CaseReport]) -> String {
  let mut failed = 0
  let entries : Array[String] = []
  for result in results {
    let ename = escape_xml(result.name)
    match result.failure {
      None =>
        entries.push("  <testcase classname=\"sockcase\" name=\"\{ename}\"/>")
      Some(message) => {
        failed += 1
        let location = if result.step == 0 {
          "connect"
        } else {
          "step \{result.step}"
        }
        let full = match result.detail {
          Some(d) => "[\{location}] \{message}\n\{d}"
          None => "[\{location}] \{message}"
        }
        let body = escape_xml(full)
        entries.push(
          "  <testcase classname=\"sockcase\" name=\"\{ename}\">\n    <failure message=\"protocol mismatch\">\{body}</failure>\n  </testcase>",
        )
      }
    }
  }
  let header = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<testsuite name=\"sockcase\" tests=\"\{results.length()}\" failures=\"\{failed}\">"
  let inner = entries.join("\n")
  if inner.is_empty() {
    "\{header}\n</testsuite>"
  } else {
    "\{header}\n\{inner}\n</testsuite>"
  }
}

///|
/// Emit chronological hex-ASCII wire traces across all executed cases.
pub fn format_trace_report(results : Array[CaseReport]) -> String {
  let mut failed = 0
  let blocks : Array[String] = []
  for result in results {
    blocks.push(result.format_line())
    if result.transcript is Some(tr) {
      blocks.push(tr.format_trace())
    } else if result.detail is Some(d) {
      blocks.push(d)
    }
    if result.failure is Some(_) {
      failed += 1
    }
  }
  let passed = results.length() - failed
  blocks.push("\nSummary: \{passed} passed, \{failed} failed")
  blocks.join("\n")
}

///|
/// Serialize captured inbound chunks across all cases into a JSON file for `sockcase replay`.
pub fn format_capture_bundle(results : Array[CaseReport]) -> String {
  let items : Array[Json] = []
  for r in results {
    if r.transcript is Some(tr) {
      items.push(tr.to_capture_json())
    }
  }
  let doc : Json = {
    "version": Json::number(1.0),
    "captures": Json::array(items),
  }
  doc.stringify()
}

///|
/// Generate a self-contained HTML wire-trace & diagnostics report.
pub fn format_html_report(
  results : Array[CaseReport],
  title~ : String = "Sockcase Protocol Report",
) -> String {
  let mut failed = 0
  for r in results {
    if r.failure is Some(_) {
      failed += 1
    }
  }
  let passed = results.length() - failed
  let cards : Array[String] = []
  for r in results {
    let status_cls = if r.failure is None { "pass" } else { "fail" }
    let badge = if r.failure is None { "PASS" } else { "FAIL" }
    let cname = escape_xml(r.name)
    let trace_text = match r.transcript {
      Some(tr) => escape_xml(tr.format_trace())
      None =>
        match r.failure {
          Some(msg) => escape_xml(msg)
          None => "Completed in \{r.step} step(s)."
        }
    }
    let summary_msg = match r.failure {
      None => "\{r.step} steps completed"
      Some(msg) => escape_xml(msg)
    }
    cards.push(
      "<section class=\"case \{status_cls}\"><header><span class=\"badge\">\{badge}</span><h2>\{cname}</h2><span class=\"meta\">\{summary_msg}</span></header><pre>\{trace_text}</pre></section>",
    )
  }
  let etitle = escape_xml(title)
  let body = cards.join("\n")
  "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<title>\{etitle}</title>\n<style>\nbody{font-family:ui-sans-serif,system-ui,sans-serif;background:#0f172a;color:#e2e8f0;margin:0;padding:24px}\nheader.top{display:flex;justify-content:space-between;align-items:baseline;border-bottom:1px solid #334155;padding-bottom:16px;margin-bottom:24px}\nh1{margin:0;font-size:1.5rem}\n.stats{font-size:.95rem;color:#94a3b8}\n.case{background:#1e293b;border:1px solid #334155;border-radius:10px;margin-bottom:16px;overflow:hidden}\n.case.fail{border-color:#ef4444}\n.case.pass{border-color:#22c55e}\n.case header{display:flex;gap:12px;align-items:center;padding:12px 16px;background:#0b1220}\n.badge{font-size:.75rem;font-weight:700;padding:3px 8px;border-radius:999px}\n.pass .badge{background:#14532d;color:#86efac}\n.fail .badge{background:#7f1d1d;color:#fca5a5}\n.case h2{margin:0;font-size:1rem;flex:1}\n.meta{font-size:.85rem;color:#94a3b8}\npre{margin:0;padding:14px 16px;font-family:ui-monospace,monospace;font-size:.82rem;overflow-x:auto;line-height:1.45;color:#cbd5e1}\n</style>\n</head>\n<body>\n<header class=\"top\"><h1>\{etitle}</h1><div class=\"stats\">\{passed} passed / \{failed} failed (\{results.length()} total)</div></header>\n\{body}\n</body>\n</html>"
}
