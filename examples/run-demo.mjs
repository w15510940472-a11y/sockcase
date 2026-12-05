import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const directory = await mkdtemp(join(tmpdir(), "sockcase-demo-"));
const endpoint = process.platform === "win32"
  ? "\\\\.\\pipe\\sockcase-demo-" + randomUUID()
  : join(directory, "d");
const connections = new Set();
const server = createServer(socket => {
  connections.add(socket);
  socket.on("error", () => {});
  socket.once("close", () => connections.delete(socket));
  let pending = Buffer.alloc(0);
  function read(chunk) {
    pending = Buffer.concat([pending, chunk]);
    if (pending.length > 32) {
      socket.destroy();
      return;
    }
    if (pending[0] === 1 && pending.length >= 4) {
      socket.off("data", read);
      socket.end(pending.subarray(1, 4));
    } else if (pending.includes(10)) {
      socket.off("data", read);
      if (pending.toString("utf8") === "HEALTH\n") {
        socket.write("rea");
        setTimeout(() => socket.end("dy\n"), 20);
      } else if (pending.toString("utf8") === "STATUS\n") {
        socket.end("running\n");
      } else {
        socket.end("unknown\n");
      }
    }
  }
  socket.on("data", read);
});

try {
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(endpoint, resolve);
  });
  const cli = fileURLToPath(new URL(
    "../_build/js/debug/build/cmd/sockcase/sockcase.js",
    import.meta.url,
  ));
  const suite = fileURLToPath(new URL("./daemon.suite.json", import.meta.url));
  const args = [cli, "run", suite, endpoint, ...process.argv.slice(2)];
  process.exitCode = await new Promise((resolve, reject) => {
    const child = spawn(process.execPath, args, { stdio: "inherit" });
    child.once("error", reject);
    child.once("exit", code => resolve(code ?? 1));
  });
} finally {
  for (const socket of connections) socket.destroy();
  await new Promise(resolve => server.close(resolve));
  await rm(directory, { recursive: true, force: true });
}
