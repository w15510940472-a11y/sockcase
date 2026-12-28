///|
priv struct CaseResult {
  name : String
  step : Int32
  failure : String?
}

///|
fn CaseResult::print(self : CaseResult) -> Unit {
  let { name, step, failure, } = self
  match failure {
    None => stdout_line("PASS \{name} (\{step} steps)")
    Some(message) => {
      let location = if step == 0 { "connect" } else { "step \{step}" }
      stdout_line("FAIL \{name} [\{location}]: \{message}")
    }
  }
}

///|
fn CaseResult::as_json(self : CaseResult) -> Json {
  {
    "name": Json::string(self.name),
    "passed": Json::boolean(self.failure is None),
    "step": Json::number(self.step.to_double()),
    "message": match self.failure {
      Some(message) => Json::string(message)
      None => Json(self.failure)
    },
  }
}

///|
fn xml_escape(text : String) -> String {
  text
  .replace_all(old="&", new="&amp;")
  .replace_all(old="<", new="&lt;")
  .replace_all(old=">", new="&gt;")
  .replace_all(old="\"", new="&quot;")
  .replace_all(old="'", new="&apos;")
}

///|
fn finish_report(results : Array[CaseResult], format : String) -> Unit {
  let mut failed = 0
  for result in results {
    if result.failure is Some(_) {
      failed += 1
    }
  }
  let passed = results.length() - failed
  if format == "json" {
    let report : Json = {
      "version": Json::number(1.0),
      "passed": Json::number(passed.to_double()),
      "failed": Json::number(failed.to_double()),
      "cases": Json::array(results.map(result => result.as_json())),
    }
    stdout_line(report.stringify())
  } else if format == "junit" {
    let entries : Array[String] = []
    for result in results {
      let ename = xml_escape(result.name)
      match result.failure {
        None =>
          entries.push("  <testcase classname=\"sockcase\" name=\"\{ename}\"/>")
        Some(message) => {
          let location = if result.step == 0 {
            "connect"
          } else {
            "step \{result.step}"
          }
          let body = xml_escape("[\{location}] \{message}")
          entries.push(
            "  <testcase classname=\"sockcase\" name=\"\{ename}\">\n    <failure message=\"protocol mismatch\">\{body}</failure>\n  </testcase>",
          )
        }
      }
    }
    let header = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<testsuite name=\"sockcase\" tests=\"\{results.length()}\" failures=\"\{failed}\">"
    let inner = entries.join("\n")
    if inner.is_empty() {
      stdout_line("\{header}\n</testsuite>")
    } else {
      stdout_line("\{header}\n\{inner}\n</testsuite>")
    }
  } else {
    stdout_line("\{passed} passed, \{failed} failed")
  }
  if failed > 0 {
    exit_code(1)
  }
}
