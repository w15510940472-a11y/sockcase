import { strict as assert } from "node:assert";
import { execFile } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { promisify } from "node:util";

const exec = promisify(execFile);
const cli = fileURLToPath(new URL(
  "../_build/js/debug/build/cmd/sockcase/sockcase.js",
  import.meta.url,
));

async function invoke(...args) {
  try {
    const result = await exec(process.execPath, [cli, ...args], { timeout: 5000 });
    return { ...result, code: 0 };
  } catch (error) {
    if (typeof error.code !== "number") throw error;
    return { stdout: error.stdout, stderr: error.stderr, code: error.code };
  }
}

async function context(t) {
  const dir = await mkdtemp(join(tmpdir(), "sockcase-"));
  t.after(() => rm(dir, { force: true, recursive: true }));
  const address = process.platform === "win32"
    ? "\\\\.\\pipe\\sockcase-" + randomUUID()
    : join(dir, "s");
  return {
    address,
    async manifest(cases) {
      const path = join(dir, "suite.json");
      await writeFile(path, JSON.stringify({ version: 1, cases }), "utf8");
      return path;
    },
  };
}

async function listen(t, address, handle) {
  const sockets = new Set();
  const server = createServer(socket => {
    sockets.add(socket);
    socket.on("error", () => {});
    socket.once("close", () => sockets.delete(socket));
    handle(socket);
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(address, resolve);
  });
  t.after(() => new Promise(resolve => {
    for (const socket of sockets) socket.destroy();
    server.close(resolve);
  }));
}

function onBytes(socket, length, callback) {
  let received = Buffer.alloc(0);
  function data(chunk) {
    received = Buffer.concat([received, chunk]);
    if (received.length >= length) {
      socket.off("data", data);
      callback(received);
    }
  }
  socket.on("data", data);
}

test("exchanges UTF-8 data, reassembles a split reply, and sees EOF", async t => {
  const ctx = await context(t);
  await listen(t, ctx.address, socket => {
    onBytes(socket, 5, bytes => {
      socket.write(bytes.toString("utf8") === "ping\n" ? "po" : "bad");
      setTimeout(() => socket.end("ng\n"), 20);
    });
  });
  const path = await ctx.manifest([{
    name: "health",
    steps: [{ send_text: "ping\n" }, { expect_text: "pong\n" }, { expect_eof: true }],
  }]);
  const result = await invoke("run", path, ctx.address);
  assert.equal(result.code, 0, result.stderr + result.stdout);
  assert.match(result.stdout, /PASS health \(3 steps\)/);
});

test("preserves binary bytes and handles multiple expectations in one reply", async t => {
  const ctx = await context(t);
  await listen(t, ctx.address, socket => onBytes(socket, 3, bytes => socket.end(bytes)));
  const path = await ctx.manifest([{
    name: "binary echo",
    steps: [{ send_hex: "0080ff" }, { expect_hex: "0080" }, { expect_hex: "ff" }, { expect_eof: true }],
  }]);
  const result = await invoke("run", path, ctx.address);
  assert.equal(result.code, 0, result.stderr + result.stdout);
});

test("uses a fresh connection per case and times out a partial response", async t => {
  const ctx = await context(t);
  let sequence = 0;
  await listen(t, ctx.address, socket => {
    if (++sequence === 1) {
      onBytes(socket, 4, () => socket.end("OK"));
    } else {
      socket.write("O");
    }
  });
  const path = await ctx.manifest([
    { name: "quiet first", steps: [{ quiet_ms: 30 }, { send_text: "INFO" }, { expect_text: "OK" }] },
    { name: "stalled", timeout_ms: 150, steps: [{ expect_text: "OK" }] },
  ]);
  const result = await invoke("run", path, ctx.address);
  assert.equal(result.code, 1, result.stderr + result.stdout);
  assert.match(result.stdout, /PASS quiet first/);
  assert.match(result.stdout, /FAIL stalled \[step 1\]: timed out after 1 of 2 expected bytes/);
  assert.equal(sequence, 2);
});

test("distinguishes malformed input from an unavailable socket", async t => {
  const ctx = await context(t);
  const invalid = await ctx.manifest([{ name: "invalid", steps: [{ send_hex: "1" }] }]);
  const check = await invoke("check", invalid);
  assert.equal(check.code, 2, check.stderr + check.stdout);
  assert.match(check.stderr, /\.steps\[0\]\.send_hex: /);
  const valid = await ctx.manifest([{ name: "unavailable", steps: [{ expect_text: "OK" }] }]);
  assert.equal((await invoke("check", valid)).code, 0);
  const run = await invoke("run", valid, ctx.address);
  assert.equal(run.code, 1, run.stderr + run.stdout);
  assert.match(run.stdout, /FAIL unavailable \[connect\]: socket error:/);
});

test("reports stable machine-readable failures without human output", async t => {
  const ctx = await context(t);
  const path = await ctx.manifest([{ name: "missing", steps: [{ expect_hex: "00" }] }]);
  const result = await invoke("run", path, ctx.address, "--json");
  const report = JSON.parse(result.stdout);
  assert.equal(result.code, 1);
  assert.equal(report.version, 1);
  assert.equal(report.failed, 1);
  assert.deepEqual(report.cases.map(({ name, passed, step }) => ({ name, passed, step })),
    [{ name: "missing", passed: false, step: 0 }]);
  assert.match(report.cases[0].message, /^socket error: /);
});

test("supports --filter case selection and --junit XML output", async t => {
  const ctx = await context(t);
  await listen(t, ctx.address, socket => {
    onBytes(socket, 4, () => socket.end("OK\n"));
  });
  const path = await ctx.manifest([
    { name: "alpha", steps: [{ send_text: "PING" }, { expect_text: "OK\n" }, { expect_eof: true }] },
    { name: "beta", steps: [{ send_text: "FAIL" }, { expect_text: "NOPE" }] },
  ]);
  const res = await invoke("run", path, ctx.address, "--junit", "--filter", "alpha");
  assert.equal(res.code, 0, res.stderr + res.stdout);
  assert.match(res.stdout, /<testsuite name="sockcase" tests="1" failures="0">/);
  assert.match(res.stdout, /name="alpha"/);

  const missing = await invoke("run", path, ctx.address, "--filter", "does-not-exist");
  assert.equal(missing.code, 2);
});
