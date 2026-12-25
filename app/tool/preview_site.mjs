// Serves a built site the way its Cloudflare static-assets Worker does, for a local preview:
// _redirects, _headers (including `! Header` detach), auto-trailing-slash, 404.html, and
// edge compression.
//
//     node tool/preview_site.mjs [dir] [--port 8790]
//
// dir defaults to build/site (from build_site_bundle.mjs --out build/site). load_report.mjs
// imports serve() with a `link` to emulate a network on the server side, so the core's worker,
// which page-level browser throttling does not reach, shares the same link.
import { createServer } from 'node:http';
import { existsSync, readFileSync, statSync } from 'node:fs';
import { extname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { brotliCompressSync, constants, gzipSync } from 'node:zlib';

// Brotli at the quality an edge compresses on the fly, not the slow maximum.
const brotli = (data) => brotliCompressSync(data, { params: { [constants.BROTLI_PARAM_QUALITY]: 5 } });

// Shared by every server in the process, so a warm-up visit takes compression off later timings.
const compressed = new Map();

const TYPES = {  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.wasm': 'application/wasm', '.svg': 'image/svg+xml',
  '.png': 'image/png', '.ico': 'image/x-icon', '.woff2': 'font/woff2', '.ttf': 'font/ttf', '.otf': 'font/otf',
  '.xml': 'application/xml', '.txt': 'text/plain; charset=utf-8', '.isn': 'text/plain; charset=utf-8',
  '.webmanifest': 'application/manifest+json', '.bin': 'application/octet-stream', '.frag': 'application/octet-stream',
};

/// Serves [root]. [link], if given, is { rtt (ms), bytesPerSecond }: every response waits one
/// round trip, then all bodies share one link of that throughput, in arrival order.
export function serve(root, { port = 8790, link = null, quiet = false } = {}) {
  root = resolve(root);
  const read = (name) => (existsSync(join(root, name)) ? readFileSync(join(root, name), 'utf8') : '');
  const pattern = (p) => new RegExp(`^${p.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*')}$`);
  
  const redirects = read('_redirects').split('\n').map((l) => l.trim()).filter((l) => l && !l.startsWith('#'))
    .map((l) => l.split(/\s+/)).map(([from, to, status = '302']) => ({ from: pattern(from), to, status: Number(status) }));
  
  const rules = [];
  for (const line of read('_headers').split('\n')) {
    if (!line.trim() || line.trim().startsWith('#')) continue;
    if (!/^\s/.test(line)) rules.push({ match: pattern(line.trim()), set: [], detach: [] });
    else if (line.trim().startsWith('!')) rules.at(-1).detach.push(line.trim().slice(1).trim().toLowerCase());
    else {
      const at = line.indexOf(':');
      rules.at(-1).set.push([line.slice(0, at).trim(), line.slice(at + 1).trim()]);
    }
  }
  function headersFor(path) {
    const out = new Map();
    for (const rule of rules.filter((r) => r.match.test(path))) {
      for (const name of rule.detach) out.delete(name);
      for (const [name, value] of rule.set) {
        const key = name.toLowerCase();
        out.set(key, out.has(key) ? [out.get(key)[0], `${out.get(key)[1]}, ${value}`] : [name, value]);
      }
    }
    return Object.fromEntries([...out.values()]);
  }
  
  const file = (p) => existsSync(p) && statSync(p).isFile();
  const compressed = new Map();
  
  let linkFreeAt = 0;
  const send = (res, body) => {
    if (!link) return res.end(body);
    const start = Date.now() + link.rtt;
    const chunk = 16384;
    let at = Math.max(start, linkFreeAt);
    const pieces = [];
    for (let o = 0; o < body.length; o += chunk) {
      at += (Math.min(chunk, body.length - o) / link.bytesPerSecond) * 1000;
      pieces.push([at, body.subarray(o, o + chunk)]);
    }
    linkFreeAt = at;
    for (const [when, piece] of pieces) setTimeout(() => res.write(piece), Math.max(0, when - Date.now()));
    setTimeout(() => res.end(), Math.max(0, at - Date.now()));
  };

  const server = createServer((req, res) => {
    const url = new URL(req.url, 'http://preview');
    const path = decodeURIComponent(url.pathname);
    const redirect = redirects.find((r) => r.from.test(path));
    if (redirect) {
      res.writeHead(redirect.status, { Location: redirect.to });
      return send(res, Buffer.alloc(0));
    }
    const disk = join(root, path);
    if (!disk.startsWith(root)) {
      res.writeHead(400);
      return send(res, Buffer.alloc(0));
    }
    let served = null;
    let status = 200;
    if (path.endsWith('/') && file(join(disk, 'index.html'))) served = join(disk, 'index.html');
    else if (!path.endsWith('/') && file(join(disk, 'index.html'))) {
      res.writeHead(307, { Location: `${path}/${url.search}` });
      return send(res, Buffer.alloc(0));
    } else if (path.endsWith('.html') && file(disk)) {
      res.writeHead(307, { Location: `${path.slice(0, -5).replace(/\/index$/, '/')}${url.search}` });
      return send(res, Buffer.alloc(0));
    } else if (file(disk)) served = disk;
    else if (file(`${disk}.html`)) served = `${disk}.html`;
    else {
      served = join(root, '404.html');
      status = 404;
    }
    const body = file(served) ? readFileSync(served) : Buffer.from('Not found');
    const etag = `"${body.length.toString(16)}-${statSync(file(served) ? served : root).mtimeMs.toString(16)}"`;
    const headers = { ...headersFor(path), 'Content-Type': TYPES[extname(served)] ?? 'application/octet-stream', ETag: etag };
    if (status === 200 && req.headers['if-none-match'] === etag) {
      res.writeHead(304, headers);
      return send(res, Buffer.alloc(0));
    }
    // Cloudflare compresses these types at the edge; so does the preview, for honest transfer sizes.
    const type = headers['Content-Type'];
    const accept = req.headers['accept-encoding'] ?? '';
    let sent = body;
    if (/text|javascript|json|wasm|svg|xml|font\/ttf|octet-stream/.test(type) && body.length > 1024) {
      const encoding = /\bbr\b/.test(accept) ? 'br' : /\bgzip\b/.test(accept) ? 'gzip' : null;
      if (encoding) {
        const key = `${served}:${etag}:${encoding}`;
        if (!compressed.has(key)) compressed.set(key, encoding === 'br' ? brotli(body) : gzipSync(body));
        sent = compressed.get(key);
        headers['Content-Encoding'] = encoding;
        headers.Vary = 'Accept-Encoding';
      }
    }
    res.writeHead(status, { ...headers, 'Content-Length': sent.length });
    send(res, req.method === 'HEAD' ? Buffer.alloc(0) : sent);
  });
  return new Promise((ready) => server.listen(port, '127.0.0.1', () => {
    if (!quiet) console.log(`Previewing ${root} at http://127.0.0.1:${server.address().port}/`);
    ready(server);
  }));
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  const portAt = args.indexOf('--port');
  const port = Number(portAt < 0 ? 8790 : args[portAt + 1]);
  const root = resolve(args.find((a, i) => !a.startsWith('--') && args[i - 1] !== '--port') ?? 'build/site');
  await serve(root, { port });
}
