# Sockcase

Sockcase is an independent MoonBit project for repeatable black-box protocol contract tests against local daemon byte streams over Unix domain sockets or Windows named pipes. Every test case opens a fresh connection so you can verify fragmented writes and replies, binary NUL bytes, length-prefixed frames, `Content-Length` JSON-RPC handshakes, variable capture (`{{var}}`), silence windows, wire traces, HTML reports, and offline replay from recorded captures.

## Installation

Add the library to an existing MoonBit module:

```bash
moon add w15510940472-a11y/sockcase
```

Or install a current MoonBit toolchain (`moonc >= 1.0.0-rc3`) and Node.js 22+ to build and run the CLI directly from source:

```sh
git clone https://github.com/w15510940472-a11y/sockcase.git
cd sockcase
moon build --target js
node examples/run-demo.mjs
node examples/run-rpc-demo.mjs
```

- `examples/run-demo.mjs` starts a temporary local daemon, checks a fragmented text health reply, round-trips binary data containing a zero byte, and checks silence before status output.
- `examples/run-rpc-demo.mjs` drives a `Content-Length` JSON-RPC handshake with dynamic token capture, template interpolation (`{{token}}`), glob matching, 2-byte fragmented `send_chunked` writes into a `u32be` binary frame, and `quiet_ms` + line assertions while printing a full hex-ASCII wire trace.

## Library Usage (MoonBit)

Use `CaseBuilder`, `run_memory`, `run_memory_detailed`, `encode_frame`, and `format_hex_ascii` directly in pure MoonBit (`wasm-gc`, `js`, or `native`) without opening OS sockets:

```mbt check
///|
test "build and simulate a fragmented local daemon reply in memory" {
  let spec = @sockcase.CaseBuilder::new("health-check")
    .timeout_ms(500)
    .send_text("HEALTH\n")
    .expect_text("ready\n")
    .expect_eof()
    .build()

  let outcome = @sockcase.run_memory(spec, [b"re", b"ady\n"])
  assert_eq(outcome.passed, true)
  assert_eq(outcome.step, 3)

  let hex_dump = @sockcase.format_hex_ascii(b"ready\n")
  assert_true(hex_dump.contains("|ready.|"))
}

///|
test "simulate Content-Length JSON capture, template auth, and u32be frame" {
  let spec = @sockcase.CaseBuilder::new("rpc-session")
    .send_json(
      { "method": Json::string("open"), "id": Json::number(1.0) },
      framing=ContentLength,
    )
    .expect_json(
      [{ path: "$.ok", op: Eq(Json::boolean(true)), }],
      captures=[{ path: "$.token", var_name: "tok", }],
      codec=ContentLength,
    )
    .send_template("AUTH {{tok}}\n")
    .expect_frame(U32BE, matcher=Some(Glob("READY {{tok}}")))
    .expect_eof()
    .build()

  let handshake = @sockcase.encode_frame(
    @utf8.encode("{\"ok\":true,\"token\":\"s-9\"}"[:]),
    ContentLength,
  )
  let frame = @sockcase.encode_frame(b"READY s-9", U32BE)
  let outcome = @sockcase.run_memory_detailed(spec, [handshake, frame])
  assert_eq(outcome.passed, true)
  assert_eq(outcome.vars.get("tok"), Some("s-9"))
}
```

## CLI Usage

Validate manifests, run live local socket/pipe suites, inspect hex-ASCII wire traces, export HTML/capture artifacts, or replay recorded sessions offline:

```sh
moon run cmd/sockcase --target js -- check examples/framed-rpc.suite.json --verbose
moon run cmd/sockcase --target js -- run examples/daemon.suite.json /tmp/my-daemon.sock --trace
moon run cmd/sockcase --target js -- run examples/framed-rpc.suite.json /tmp/my-daemon.sock --html report.html --save-capture cap.json
moon run cmd/sockcase --target js -- replay examples/framed-rpc.suite.json cap.json --trace
```

On Windows, supply a local named pipe such as `\\.\pipe\my-daemon` instead of the Unix socket path.

Supported flags for `run` and `replay`:
- `--json`: emit a versioned JSON summary report (`version: 1`, `passed`, `failed`, `cases`)
- `--junit`: emit JUnit XML for CI test-result integration (including hex-ASCII byte diff on mismatch)
- `--trace`: print chronological `>>> TX` / `<<< RX` hex-ASCII wire traces, captured variables, and diff diagnostics
- `--html <path>`: write a self-contained HTML wire-trace report
- `--save-capture <path>` (`run` only): record inbound wire chunks per case into a capture bundle for `replay`
- `--filter <pattern>`: select cases by exact name or glob pattern (`*`, `?`)
- `--tag <tag>`: run only cases carrying `<tag>` (inherited from suite `defaults.tags` or case `tags`)

Exit code is `0` when every selected case passes, `1` for protocol assertion or socket errors, and `2` for invalid CLI arguments, malformed manifests, or unmatched filters.

## Suite format (`version: 1`)

```json
{
  "version": 1,
  "vars": { "client": "demo" },
  "defaults": { "timeout_ms": 1500, "tags": ["smoke"] },
  "cases": [{
    "name": "rpc handshake",
    "tags": ["json"],
    "steps": [
      { "send_json": { "payload": { "client": "{{client}}" }, "framing": "content_length" } },
      {
        "expect_json": {
          "framing": "content_length",
          "rules": { "$.ok": true, "$.token": { "type": "string" } },
          "capture": { "token": "$.token" }
        }
      },
      { "send_template": "AUTH {{token}}\n" },
      { "expect_line": { "glob": "READY session={{token}} *" } },
      { "expect_eof": true }
    ]
  }]
}
```

### Supported Step Operations

| Operation | Behavior |
| --- | --- |
| `send_text`, `send_hex` | Write UTF-8 text or raw hexadecimal bytes. |
| `send_template`, `send_hex_template` | Substitute captured `{{var}}` placeholders before writing text or hex bytes. |
| `send_chunked` | Split a `text` or `hex` write into `{ chunk_size, delay_ms }` fragments to test server-side reassembly. |
| `send_json` | Render JSON `{ payload, framing }` (`line`, `crlf`, `content_length`, `u16be`, `u16le`, `u32be`, `u32le`) with `{{var}}` interpolation. |
| `send_eof` | Half-close the client write side while continuing to read replies (supported on Unix domain sockets and in-memory `replay`; Windows named pipes close both directions on `end()`). |
| `expect_text`, `expect_hex` | Consume exact expected bytes across arbitrary chunk boundaries, emitting a hex-ASCII diff on mismatch. |
| `expect_line` | Read until `\n` (stripping optional `\r`) and verify `exact` / `prefix` / `suffix` / `contains` / `glob`, with optional `save_as`. |
| `expect_until` | Read until an arbitrary `delimiter` / `delimiter_hex` up to `max_bytes`, with optional text matcher and `save_as`. |
| `expect_frame` | Incrementally decode `line`, `crlf`, `content_length`, `u16be`, `u16le`, `u32be`, or `u32le` frames and check text matcher or exact `hex`. |
| `expect_json` | Decode a framed JSON payload, check `$.path` rules (`eq`, `contains`, `exists`, `type`, `min_len`), and extract `capture` variables. |
| `quiet_ms` | Require the connection to stay open and receive zero bytes for the given duration. |
| `expect_eof` | Require orderly EOF with zero extra trailing bytes (must be the final step). |

Suites accept up to 64 cases and 64 steps per case, with a 1 MiB manifest limit and 64 KiB payload/receive buffer cap. Case names are unique, and timeouts run from 1 to 60000 ms.

## Development

```sh
moon fmt --check
moon check --target all --deny-warn
moon test --target wasm-gc --deny-warn
moon test --target js --deny-warn
moon build --target js
node --test tests/cli.test.mjs
node examples/run-demo.mjs --json
node examples/run-rpc-demo.mjs
```

[Hurl](https://hurl.dev/docs/request.html) covers HTTP scenarios on Unix sockets; **Sockcase** targets general non-HTTP and framed local byte-stream daemons without reimplementing the daemon protocol itself.

## License

MIT — see [LICENSE](./LICENSE).
