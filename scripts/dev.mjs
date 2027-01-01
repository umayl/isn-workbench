import { createServer } from "node:http";
import { readFile } from "node:fs/promises";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../", import.meta.url));
const runtimeRoot = fileURLToPath(new URL("../../visn-ui/", import.meta.url));
const runtimeFiles = new Map([
  ["/runtime/core.js", path.join(runtimeRoot, "host", "core.js")],
  ["/runtime/adapter.js", path.join(runtimeRoot, "host", "adapter.js")],
  ["/runtime/lib/theme.isn", path.join(runtimeRoot, "lib", "theme.isn")],
  ["/runtime/lib/layout.isn", path.join(runtimeRoot, "lib", "layout.isn")],
  ["/runtime/lib/components.isn", path.join(runtimeRoot, "lib", "components.isn")],
  ["/runtime/lib/camera.isn", path.join(runtimeRoot, "lib", "camera.isn")],
  ["/runtime/lib/primitives.visn", path.join(runtimeRoot, "lib", "primitives.visn")],
  ["/runtime/reader.wasm", path.join(runtimeRoot, "bridge", "target", "wasm32-unknown-unknown",
    "release", "visn_ui_bridge.wasm")],
]);
const types = new Map([
  [".html", "text/html; charset=utf-8"],
  [".js", "text/javascript; charset=utf-8"],
  [".css", "text/css; charset=utf-8"],
  [".isn", "text/plain; charset=utf-8"],
  [".visn", "text/plain; charset=utf-8"],
  [".json", "application/json"],
  [".wasm", "application/wasm"],
]);

export function createDevServer() {
  return createServer(async (request, response) => {
    if (request.method !== "GET" && request.method !== "HEAD") {
      response.writeHead(405, { Allow: "GET, HEAD" }).end("Method not allowed");
      return;
    }
    let pathname;
    try {
      pathname = decodeURIComponent(new URL(request.url, "http://localhost").pathname);
    } catch {
      response.writeHead(400).end("Malformed URL");
      return;
    }
    if (pathname === "/") pathname = "/web/index.html";
    const runtimeFile = runtimeFiles.get(pathname);
    const filename = runtimeFile ?? path.resolve(root, `.${pathname}`);
    const allowed = /^\/(?:web|workbench)\//.test(pathname) || runtimeFile !== undefined;
    if (!allowed || pathname.includes("\\") || pathname.includes("\0") ||
        (!runtimeFile && !filename.startsWith(root))) {
      response.writeHead(404).end("Not found");
      return;
    }
    try {
      const contents = await readFile(filename);
      response.writeHead(200, {
        "Content-Type": types.get(path.extname(filename)) ?? "application/octet-stream",
        "Cache-Control": "no-store",
        "X-Content-Type-Options": "nosniff",
      });
      response.end(request.method === "HEAD" ? undefined : contents);
    } catch (error) {
      if (error.code === "ENOENT" || error.code === "EISDIR" || error.code === "ENOTDIR") {
        response.writeHead(404).end("Not found");
      } else {
        console.error(`Cannot serve ${pathname}:`, error);
        response.writeHead(500).end("Cannot read requested file");
      }
    }
  });
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.PORT ?? 8501);
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error("PORT must be an integer between 1 and 65535");
  }
  const server = createDevServer();
  server.on("error", (error) => {
    console.error("Cannot start ISN workbench:", error);
    process.exitCode = 1;
  });
  server.listen(port, "127.0.0.1", () => {
    console.log(`ISN workbench: http://127.0.0.1:${port}`);
  });
}
