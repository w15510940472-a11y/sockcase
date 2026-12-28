import { spawn } from "node:child_process";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const directory = await mkdtemp(join(tmpdir(), "sockcase-rpc-"));
const endpoint = process.platform === "win32"
  ? "\\\\.\\pipe\\sockcase-rpc-" + randomUUID()
  : join(directory, "rpc.sock");

const connections = new Set();
const server = createServer({ allowHalfOpen: true }, socket => {
  connections.add(socket);
  socket.on("error", () => {});
  socket.once("close", () => connections.delete(socket));

  let buf = Buffer.alloc(0);
  let mode = null;
  let issuedToken = null;

  socket.on("data", chunk => {
    buf = Buffer.concat([buf, chunk]);
    if (mode === null && buf.length >= 1) {
      if (buf[0] === 0) mode = "u32be";
      else if (buf.toString("utf8", 0, Math.min(buf.length, 6)) === "BATCH:") mode = "batch";
      else mode = "rpc";
    }

    if (mode === "u32be") {
      while (buf.length >= 4) {
        const len = buf.readUInt32BE(0);
        if (buf.length < 4 + len) break;
        const body = buf.subarray(4, 4 + len);
        buf = buf.subarray(4 + len);
        const reply = body.toString("utf8") === "PING"
          ? Buffer.from("PONG", "utf8")
          : Buffer.from("ERR", "utf8");
        const hdr = Buffer.allocUnsafe(4);
        hdr.writeUInt32BE(reply.length, 0);
        socket.end(Buffer.concat([hdr, reply]));
      }
    } else if (mode === "rpc") {
      while (buf.length > 0) {
        const hdrEnd = buf.indexOf("\r\n\r\n");
        if (hdrEnd !== -1 && buf.subarray(0, hdrEnd).toString("utf8").includes("Content-Length:")) {
          const headers = buf.subarray(0, hdrEnd).toString("utf8");
          const m = /Content-Length:\s*(\d+)/i.exec(headers);
          if (!m) break;
          const bodyLen = Number(m[1]);
          const total = hdrEnd + 4 + bodyLen;
          if (buf.length < total) break;
          const req = JSON.parse(buf.subarray(hdrEnd + 4, total).toString("utf8"));
          buf = buf.subarray(total);
          if (req.method === "session/open") {
            issuedToken = "tok-84a1";
            const resp = JSON.stringify({
              jsonrpc: "2.0",
              id: req.id,
              result: { ok: true, token: issuedToken, client: req.params?.client },
            });
            const frame = `Content-Length: ${Buffer.byteLength(resp, "utf8")}\r\n\r\n${resp}`;
            socket.write(frame);
          }
          continue;
        }
        const nl = buf.indexOf(10);
        if (nl === -1) break;
        const line = buf.subarray(0, nl).toString("utf8").trim();
        buf = buf.subarray(nl + 1);
        if (line === `AUTH ${issuedToken}`) {
          socket.end(`READY session=${issuedToken} role=admin\n`);
        } else {
          socket.end("UNAUTHORIZED\n");
        }
      }
    } else if (mode === "batch") {
      const nl = buf.indexOf(10);
      if (nl !== -1) {
        const text = buf.subarray(0, nl).toString("utf8").trim();
        buf = buf.subarray(nl + 1);
        const items = text.startsWith("BATCH:") ? text.slice(6).split(",").filter(Boolean) : [];
        socket.end(`COUNT=${items.length}\n`);
      }
    }
  });

  socket.once("end", () => {
    if (!socket.writableEnded) {
      socket.end();
    }
  });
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
  const suite = fileURLToPath(new URL("./framed-rpc.suite.json", import.meta.url));
  const extra = process.argv.slice(2);
  const args = [cli, "run", suite, endpoint, ...(extra.length ? extra : ["--trace"])];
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
