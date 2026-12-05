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
fn finish_report(results : Array[CaseResult], json~ : Bool) -> Unit {
  let mut failed = 0
  for result in results {
    if result.failure is Some(_) {
      failed += 1
    }
  }
  let passed = results.length() - failed
  if json {
    let report : Json = {
      "version": Json::number(1.0),
      "passed": Json::number(passed.to_double()),
      "failed": Json::number(failed.to_double()),
      "cases": Json::array(results.map(result => result.as_json())),
    }
    stdout_line(report.stringify())
  } else {
    stdout_line("\{passed} passed, \{failed} failed")
  }
  if failed > 0 {
    exit_code(1)
  }
}
