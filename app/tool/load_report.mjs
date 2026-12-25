// Measures the workbench in a combined site build under emulated networks, cold cache, and
// checks a §79 "Open in workbench" link end to end.
//
//     node tool/load_report.mjs [site dir, default build/site]
//
// Serves the directory with preview_site.mjs, which emulates each network on the server side
// so the core's worker shares the link. Uses playwright-core from ../../isn-website (ISN_SITE
// overrides) and the installed browser (BROWSER=msedge|chrome). Each run uses a fresh browser
// context, so the cache is cold. "Usable" is the first exact reading on screen: the semantics
// label `height 0.30625` of the bundled study. A fixture snapshot is written under
// examples/snapshots/ of the directory for the link check: use a preview copy, never the
// site's own dist/. RUNS=n limits the profiles; TRACE=1 prints each request.
import { mkdirSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';
import { serve } from './preview_site.mjs';

const root = resolve(process.argv[2] ?? 'build/site');
const site = resolve(process.env.ISN_SITE ?? join(import.meta.dirname, '..', '..', '..', 'isn-website'));
const { chromium } = createRequire(join(site, 'package.json'))('playwright-core');
const channel = process.env.BROWSER ?? (process.platform === 'win32' ? 'msedge' : 'chrome');

// Chrome DevTools' presets; the round trip includes Lighthouse's 2.75x request-latency factor.
const NETWORKS = {
  'fast 4G': { rtt: 165, bytesPerSecond: (9e6 / 8) * 0.9 },
  'slow 4G': { rtt: 562.5, bytesPerSecond: (1.6e6 / 8) * 0.9 },
};
const ALL_RUNS = [
  { network: 'fast 4G', cpu: 1 },
  { network: 'fast 4G', cpu: 4 },
  { network: 'slow 4G', cpu: 1 },
];
const RUNS = ALL_RUNS.slice(0, Number(process.env.RUNS ?? ALL_RUNS.length));
const BUDGET_MS = 3000;

const labelled = (pattern) => {
  const expression = new RegExp(pattern);
  const visit = (node) => {
    for (const element of node.querySelectorAll('*')) {
      if (element.shadowRoot && visit(element.shadowRoot)) return true;
      if (element.tagName !== 'FLT-SEMANTICS') continue;
      const label = (element.getAttribute('aria-label') ?? element.textContent).trim().replace(/\s+/g, ' ');
      if (expression.test(label)) return true;
    }
    return false;
  };
  return visit(document);
};

async function measure(browser, { network, cpu }, path, ready) {
  const server = await serve(root, { port: 0, link: NETWORKS[network], quiet: true });
  const origin = `http://127.0.0.1:${server.address().port}`;
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const page = await context.newPage();
  const problems = [];
  page.on('console', (m) => m.type() === 'error' && problems.push(`console: ${m.text().slice(0, 160)}`));
  page.on('pageerror', (e) => problems.push(`page: ${String(e).slice(0, 160)}`));
  const trace = [];
  context.on('requestfinished', async (request) => {
    const { responseBodySize, responseHeadersSize } = await request.sizes();
    const t = request.timing();
    trace.push({ url: request.url().replace(origin, ''), start: t.startTime, end: t.startTime + t.responseEnd, bytes: responseBodySize + responseHeadersSize });
  });
  await page.addInitScript(() => {
    addEventListener('flutter-first-frame', () => { globalThis.__firstFrame = performance.now(); });
    addEventListener('securitypolicyviolation', (e) => {
      (globalThis.__csp ??= []).push(`${e.violatedDirective} ${e.blockedURI}`);
    });
  });
  const cdp = await context.newCDPSession(page);
  await cdp.send('Emulation.setCPUThrottlingRate', { rate: cpu });
  await page.goto(`${origin}${path}`, { waitUntil: 'commit' });
  await page.waitForFunction(labelled, ready, { timeout: 90000, polling: 50 });
  const usable = await page.evaluate(() => performance.now());
  const { firstFrame, csp } = await page.evaluate(() => ({ firstFrame: globalThis.__firstFrame, csp: globalThis.__csp ?? [] }));
  await context.close();
  server.closeAllConnections();
  server.close();
  if (process.env.TRACE && network) {
    const zero = Math.min(...trace.map((x) => x.start));
    for (const x of trace.sort((a, b) => a.start - b.start)) {
      console.log(`    ${((x.start - zero) / 1000).toFixed(2).padStart(6)} → ${((x.end - zero) / 1000).toFixed(2).padStart(6)} s ${(x.bytes / 1024).toFixed(0).padStart(6)} KB ${x.url.slice(0, 70)}`);
    }
  }
  return {
    network, cpu, firstFrame, usable,
    bytes: trace.reduce((s, x) => s + x.bytes, 0), requests: trace.length,
    problems: [...new Set([...problems, ...csp.map((c) => `csp: ${c}`)])],
  };
}

const seconds = (ms) => `${(ms / 1000).toFixed(2)} s`;
const browser = await chromium.launch({ channel });
let failed = false;
try {
  console.log(`Workbench at /workbench/ in ${channel}, cold cache, 1440x900:`);
  // Unreported: compresses every file the page fetches, as the edge has before any visitor.
  await measure(browser, { network: null, cpu: 1 }, '/workbench/', '^height 0\\.30625$');
  for (const run of RUNS) {
    const r = await measure(browser, run, '/workbench/', '^height 0\\.30625$');
    const over = run.network === 'fast 4G' && run.cpu === 1 && r.usable > BUDGET_MS;
    failed ||= over || r.problems.length > 0;
    console.log(`  ${r.network}, CPU x${r.cpu}: first frame ${seconds(r.firstFrame)}, usable ${seconds(r.usable)}${over ? ` (over ${BUDGET_MS / 1000} s)` : ''}; ${(r.bytes / 1024).toFixed(0)} KB in ${r.requests} requests`);
    for (const p of r.problems) console.log(`    ${p}`);
  }

  const sha = '0123456789abcdef0123456789abcdef01234567';
  const dir = join(root, 'examples', 'snapshots', sha);
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, 'fall.json'), JSON.stringify({
    version: 1, revision: sha, path: 'fall.isn', title: 'Site example',
    source: 'signal: 2·factor\n', readingQuery: 'signal',
    views: [{ id: 'chart', label: 'View: Chart', source: 'chart() { [⇒] : { mark: dot, x: t, y: signal }, }\n', query: 'chart()' }],
  }));
  const query = new URLSearchParams({
    snapshot: `/examples/snapshots/${sha}/fall.json`, t: '17/7', view: 'chart',
    bindings: JSON.stringify({ factor: '3' }), return: '/learn/#top',
  });
  const r = await measure(browser, ALL_RUNS[0], `/workbench/?${query}`, '^signal 6$');
  failed ||= r.problems.length > 0;
  console.log(`  §79 link (pinned snapshot, t=17/7, view, bindings): "signal 6" read at ${seconds(r.usable)}`);
  for (const p of r.problems) console.log(`    ${p}`);
} finally {
  await browser.close();
}
process.exitCode = failed ? 1 : 0;
