# Sockcase

Sockcase is an independent MoonBit project for repeatable black-box protocol tests against local daemon byte streams over Unix sockets or Windows named pipes. Different cases use separate connections so they can verify first-request behavior, fragmented writes, binary frames, silence windows, and orderly EOF handshakes.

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
```

The demo starts a temporary local daemon, checks a fragmented text health reply, round-trips binary data containing a zero byte, and checks that a supervisor stays quiet until asked for its status. It removes its endpoint on exit.

## Library Usage (MoonBit)

Use `CaseBuilder`, `run_memory`, and `format_hex_ascii` directly in MoonBit unit tests without opening OS sockets:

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
```

## CLI Usage

To validate and run your own suite:

```sh
moon run cmd/sockcase --target js -- check examples/daemon.suite.json
moon run cmd/sockcase --target js -- run my-suite.json /tmp/my-daemon.sock
```

On Windows, supply a local pipe name such as `\\.\pipe\my-daemon` instead of the Unix path. Supported report and selection flags:
- `--json`: emit a versioned JSON summary report
- `--junit`: emit JUnit XML for CI test-result integration
- `--filter <case-name>`: execute only a single named case

Exit code is `0` when every case passes, `1` for failed protocol assertions or socket failures, and `2` for invalid CLI arguments or malformed manifests.

## Suite format

```json
{
  "version": 1,
  "cases": [{
    "name": "health request closes the reply",
    "timeout_ms": 1000,
    "steps": [
      { "send_text": "HEALTH\n" },
      { "expect_text": "ready\n" },
      { "expect_eof": true }
    ]
  }]
}
```

| Operation | Behavior |
| --- | --- |
| `send_text`, `send_hex` | Write UTF-8 text or bytes in hexadecimal. |
| `expect_text`, `expect_hex` | Consume exactly the given bytes, regardless of how the peer chunks its writes. |
| `quiet_ms` | Require the connection to stay open and receive no bytes for the given interval. |
| `expect_eof` | Require an orderly end of stream with no extra bytes. This must be the last operation. |

Suites accept up to 64 cases and 64 steps per case, with a 1 MiB input size and 64 KiB per payload. Case names are unique, and timeouts run from 1 to 60000 ms.

## Development

```sh
moon fmt --check
moon check --target all --deny-warn
moon test --target wasm-gc --deny-warn
moon test --target js --deny-warn
moon build --target js
node --test tests/cli.test.mjs
```

[Hurl](https://hurl.dev/docs/request.html) covers HTTP scenarios on Unix sockets; **Sockcase** targets non-HTTP local byte streams without implementing the daemon protocol itself.

## License

MIT — see [LICENSE](./LICENSE).
