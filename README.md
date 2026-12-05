# Sockcase

Sockcase is an independent MoonBit project for repeatable tests against local
daemon byte streams. A suite describes conversations over Unix sockets or
Windows named pipes. Different cases use separate connections so they can
verify first request behavior as well as multi-step handshakes.

## Quick start

Install a current stable [MoonBit toolchain](https://www.moonbitlang.com/download/)
and [Node.js](https://nodejs.org/) 22 or later. From the repository root:

```sh
moon build --target js
node examples/run-demo.mjs
```

The demo starts a temporary local daemon, checks a text health reply,
round-trips binary data containing a zero byte, and checks that a supervisor
stays quiet until asked for its status. It removes its endpoint on exit.

To run your own suite:

```sh
moon run cmd/sockcase --target js -- check examples/daemon.suite.json
moon run cmd/sockcase --target js -- run my-suite.json /tmp/my-daemon.sock
```

On Windows, supply a local pipe name such as `\\.\pipe\my-daemon` instead
of the Unix path. Append `--json` for a versioned result object on standard
output. The exit code is 0 when every case passes, 1 for failed cases, and
2 for invalid arguments or an unreadable or invalid manifest.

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

Each case has its own connection. `timeout_ms` defaults to 1000 ms and
applies separately to connect, writes, and each expectation. Partial
progress does not restart its deadline. A final byte expectation passes
when its bytes match and no extra bytes are already buffered. Add an EOF
or silence assertion when later traffic must also be checked.

Suites accept up to 64 cases and 64 steps per case, with a 1 MiB input size
and 64 KiB per payload. Case names are unique. Time limits are in
milliseconds, from 1 to 60000. The client uses Unix pathname sockets and
local Windows named pipes through Node.js.

## Development

```sh
moon check --target all --deny-warn
moon test --target js --deny-warn
moon build --target js
node --test tests/cli.test.mjs
```

The MoonBit engine validates manifests, tracks byte offsets, and applies
expectations. A small JavaScript FFI adapter connects pipes, forwards bytes,
and schedules timers. [Hurl](https://hurl.dev/docs/request.html) covers
HTTP scenarios on Unix sockets. Sockcase targets non-HTTP byte streams.
It tests an existing service and does not implement its daemon protocol.
