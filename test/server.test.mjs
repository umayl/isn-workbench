import assert from "node:assert/strict";
import { once } from "node:events";
import { test } from "node:test";
import { createDevServer } from "../scripts/dev.mjs";

test("development server serves host modules and confines file access", async () => {
  const server = createDevServer();
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    const module = await fetch(`${base}/runtime/core.js`);
    assert.equal(module.status, 200);
    assert.match(module.headers.get("content-type"), /javascript/);
    assert.equal(module.headers.get("cache-control"), "no-store");
    assert.match(await module.text(), /export.*Workspace/);
    for (const url of ["/runtime/adapter.js", "/runtime/lib/theme.isn", "/runtime/lib/layout.isn",
      "/runtime/lib/components.isn", "/runtime/lib/camera.isn", "/runtime/lib/primitives.visn"]) {
      const response = await fetch(base + url);
      assert.equal(response.status, 200, url);
      assert.match(response.headers.get("content-type"), url.endsWith(".js") ? /javascript/ : /text\/plain/);
      assert.ok((await response.text()).length > 0);
    }
    for (const url of ["/package.json", "/bridge/Cargo.toml", "/web/%2e%2e%5cpackage.json",
      "/web/%00", "/web/missing.js", "/runtime/missing.js", "/runtime/lib/missing.isn",
      "/runtime/lib/%2e%2e%5chost%5ccore.js"]) {
      assert.equal((await fetch(base + url)).status, 404, url);
    }
    assert.equal((await fetch(`${base}/web/%GG`)).status, 400);
    assert.equal((await fetch(`${base}/runtime/core.js`, { method: "POST" })).status, 405);
    const head = await fetch(`${base}/runtime/core.js`, { method: "HEAD" });
    assert.equal(head.status, 200);
    assert.equal(await head.text(), "");
  } finally {
    await new Promise((resolve, reject) => server.close((error) => error ? reject(error) : resolve()));
  }
});
