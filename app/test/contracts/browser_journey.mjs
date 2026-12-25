// Run against a built workbench: node test/contracts/browser_journey.mjs
// Requires Chrome remote debugging (WORKBENCH_CDP, default port 9340).
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';

const cdp = process.env.WORKBENCH_CDP ?? 'http://127.0.0.1:9340';
const app = process.env.WORKBENCH_URL ?? 'http://localhost:8483/';
const build = process.env.WORKBENCH_BUILD ?? path.join('build', 'web');
const frames = process.env.WORKBENCH_SCREENSHOTS;
const siteOnly = process.argv.includes('--site');
const viewportOnly = process.argv.includes('--viewports');
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));

async function connect(url) {
  const ws = new WebSocket(url);
  await new Promise((resolve, reject) => {
    ws.addEventListener('open', resolve, {once: true});
    ws.addEventListener('error', reject, {once: true});
  });
  const calls = new Map();
  let sequence = 0;
  ws.addEventListener('message', ({data}) => {
    const message = JSON.parse(data);
    const scheduled = calls.get(message.id);
    if (!scheduled) return;
    calls.delete(message.id);
    clearTimeout(scheduled.timer);
    if (message.error) scheduled.reject(new Error(`${scheduled.method}: ${message.error.message}`));
    else scheduled.resolve(message.result);
  });
  return {
    close: () => ws.close(),
    send: (method, params = {}) => new Promise((resolve, reject) => {
      const id = ++sequence;
      const timer = setTimeout(() => reject(new Error(`CDP timeout: ${method}`)), 10000);
      calls.set(id, {resolve, reject, method, timer});
      ws.send(JSON.stringify({id, method, params}));
    }),
  };
}

const metadata = await (await fetch(`${cdp}/json/version`)).json();
const browser = await connect(metadata.webSocketDebuggerUrl);
const {browserContextId} = await browser.send('Target.createBrowserContext');
const {targetId} = await browser.send('Target.createTarget', {url: 'about:blank', browserContextId});
const targets = await (await fetch(`${cdp}/json/list`)).json();
const tab = await connect(targets.find(item => item.id === targetId).webSocketDebuggerUrl);

async function evalPage(fn, ...args) {
  const reply = await tab.send('Runtime.evaluate', {
    expression: `(${fn})(${args.map(x => JSON.stringify(x)).join(',')})`,
    returnByValue: true,
  });
  if (reply.exceptionDetails) throw Error(JSON.stringify(reply.exceptionDetails));
  return reply.result.value;
}

function semanticRect(pattern) {
  const matches = [];
  const labels = [];
  const expression = pattern === null ? null : new RegExp(pattern);
  function traverse(root) {
    for (const element of root.querySelectorAll('*')) {
      if (element.shadowRoot) traverse(element.shadowRoot);
      if (element.tagName === 'FLT-SEMANTICS') {
        const label = (element.getAttribute('aria-label') ?? element.textContent)
          .trim().replace(/\s+/g, ' ');
        if (label) labels.push(label);
        const r = element.getBoundingClientRect();
        if (expression?.test(label) && r.width && r.height &&
            r.right > 0 && r.left < innerWidth && r.bottom > 0 && r.top < innerHeight) {
          matches.push({label, x: r.x + r.width / 2, y: r.y + r.height / 2,
            left: r.left, width: r.width,
            area: r.width * r.height});
        }

      }
    }
  }
  traverse(document);
  return expression === null ? labels : matches.sort((a, b) => a.area - b.area)[0] ?? null;
}

async function waitFor(pattern) {
  const end = Date.now() + 45000;
  while (Date.now() < end) {
    const hit = await evalPage(semanticRect, pattern);
    if (hit) return hit;
    await sleep(100);
  }
  throw new Error(`UI did not show ${pattern}: ${JSON.stringify(await evalPage(semanticRect, null))}`);
}

async function click(pattern, button = 'left') {
  const {x, y} = await waitFor(pattern);
  await clickAt(x, y, button);
}

async function clickAt(x, y, button = 'left') {
  for (const type of ['mousePressed', 'mouseReleased']) {
    await tab.send('Input.dispatchMouseEvent', {type, x, y, button, clickCount: 1});
  }
}

async function key(key, code, windowsVirtualKeyCode, modifiers = 0) {
  for (const type of ['keyDown', 'keyUp']) {
    await tab.send('Input.dispatchKeyEvent', {type, key, code, windowsVirtualKeyCode, modifiers});
  }
}

async function edit(text) {
  const focusedInput = () => {
    let target = document.activeElement;
    while (target?.shadowRoot?.activeElement) target = target.shadowRoot.activeElement;
    return target?.matches('textarea, input') ? {
      value: target.value,
      start: target.selectionStart,
      end: target.selectionEnd,
    } : null;
  };
  if (!await evalPage(focusedInput)) {
    const editor = await evalPage(semanticRect, '^ISN source editor$');
    // The 1440px layout keeps notation to the right of the instrument.
    // Some Chrome builds merge a TextField's label into an editable child.
    const {x, y} = editor ?? {x: 1100, y: 148};
    for (const type of ['mousePressed', 'mouseReleased']) {
      await tab.send('Input.dispatchMouseEvent', {
        type, x, y, button: 'left', clickCount: 1,
      });
    }
    for (let i = 0; i < 20 && !await evalPage(focusedInput); i++) await sleep(50);
  }
  await key('a', 'KeyA', 65, 2);
  for (let i = 0; i < 20; i++) {
    const active = await evalPage(focusedInput);
    if (active && active.start === 0 && active.end === active.value.length) break;
    await sleep(50);
  }
  await tab.send('Input.insertText', {text});
  await sleep(100);
  const active = await evalPage(focusedInput);
  if (active) assert.equal(active.value.replace(/\r/g, ''), text.replace(/\r/g, ''));
}

async function capture(name) {
  if (!frames) return;
  const {data} = await tab.send('Page.captureScreenshot', {format: 'png'});
  fs.mkdirSync(frames, {recursive: true});
  fs.writeFileSync(path.join(frames, `${name}.png`), Buffer.from(data, 'base64'));
}

function source(height) {
  return `height() {
    [0ₜ ⇒ 1ₜ] : ${height} - t,
    [1ₜ ⇒ 3ₜ] : ${height} - t,
    [3ₜ] : ${height - 3},
}

seen() {
    [0ₜ ⇒ 1.5ₜ] : height(t),
    [2ₜ ⇒ 3ₜ] : height(t),
}
`;
}

async function exerciseStudy() {
  await tab.send('Page.navigate', {url: app});
  await waitFor('\\bCoordinate 2\\.25 seconds\\b');
  await waitFor('height 0\\.30625');
  const viewport = await evalPage(() => [innerWidth, innerHeight, document.scrollingElement.scrollHeight]);
  assert.deepEqual(viewport, [1440, 900, 900]);
  await sleep(1500);
  await capture('01-orbit-rest');
  await edit(source(12));
  await waitFor('height 9\\.75');
  await waitFor('^Node 2, Edited source');
  await edit(source(12).replace('12 - t', '12 - '));
  await waitFor('Showing revision 2 · draft has [0-9]+ error');
  await waitFor('height 9\\.75');
  assert.equal(await evalPage(semanticRect, '^Node 3,'), null);
  await capture('02-invalid-draft');
  await edit(source(14));
  await waitFor('height 11\\.75');
  assert.equal(await evalPage(semanticRect, 'draft has [0-9]+ error'), null);
  const scrubber = await waitFor('^Scrub t, in seconds$');
  await clickAt(scrubber.width > 100 ? scrubber.left + 12 : 229, scrubber.y);
  await waitFor('\\bCoordinate 0 seconds\\b');
  await waitFor('height 14$');
  await click('height 14$');
  await waitFor('^Node 4, Inspected height');
  await click('^Study: Falling ball');
  await click('^Undo model edit$');
  await waitFor('^Node 5, Undid edited source');
  await waitFor('height 12$');
  await click('^Node 2, Edited source');
  await waitFor('\\bCoordinate 2\\.25 seconds\\b');
  await waitFor('height 9\\.75');
  await edit(source(20));
  await waitFor('^Node 6, Edited source, branch from 2');
  await waitFor('height 17\\.75');
  await click('^Node 4, Inspected height');
  await waitFor('\\bCoordinate 0 seconds\\b');
  await waitFor('height 14$');
  await capture('03-returned-branch');
  console.log('Browser journey passed: edit → invalid draft → recovery → scrub → Undo → return → branch.');
  await click('^View: ◠ Orbit ▾$');
  await click('^View: Lanes$');
  await waitFor('^Use for this study$');
  await click('^Use for this study$');
  await waitFor('^View: Lanes ▾$');
  await waitFor('height 14$');
  await sleep(1000);
  await capture('04-lanes');
  console.log('Browser view switch passed without changing the reading.');
  await tab.send('Page.reload');
  await waitFor('^View: Lanes ▾$');
  await waitFor('height 14$');
  await click('^Node 6, Edited source, branch from 2');
  await waitFor('height 17\\.75');
  await capture('06-restored-trail');
  console.log('Browser trail survived reload with both branches and the saved cursor.');
}

async function exerciseSite() {
  const sha = '0123456789abcdef0123456789abcdef01234567';
  const snap = `/examples/snapshots/${sha}/fall.json`;
  const query = new URLSearchParams({
    snapshot: snap, t: '17/7', view: 'chart',
    bindings: JSON.stringify({factor: '3'}), return: '/examples/#fall',
  });
  const linked = `/workbench/?${query}`;
  const root = path.resolve(build);
  const contentTypes = {
    '.html': 'text/html;charset=utf-8', '.js': 'text/javascript',
    '.wasm': 'application/wasm', '.json': 'application/json',
    '.ttf': 'font/ttf', '.otf': 'font/otf',
  };
  const server = http.createServer((req, res) => {
    const pathname = new URL(req.url, 'http://localhost').pathname;
    if (pathname === '/examples/') {
      res.setHeader('Content-Type', contentTypes['.html']);
      res.end(`<title>Examples</title>
        <p id="fall">Example <output></output></p>
        <a href="${linked.replaceAll('&', '&amp;')}">Open in workbench</a>
        <script>
          addEventListener('pageshow', () => {
            const t = new URL(location).searchParams.get('t') ?? sessionStorage.exampleT;
            document.querySelector('output').textContent = t;
          });
          sessionStorage.exampleT ??= '17/7';
        </script>`);
      return;
    }
    if (pathname === snap) {
      res.setHeader('Content-Type', contentTypes['.json']);
      res.end(JSON.stringify({
        version: 1, revision: sha, path: 'fall.isn', title: 'Site example',
        source: 'signal: 2·factor\n', readingQuery: 'signal',
        views: [{id: 'chart', label: 'View: Chart',
          source: 'chart() { [⇒] : { mark: dot, x: t, y: signal }, }\n',
          query: 'chart()'}],
      }));
      return;
    }
    if (pathname === '/other/') {
      res.setHeader('Content-Type', contentTypes['.html']);
      res.end('<title>Other page</title>');
      return;
    }
    const mount = '/workbench';
    const asset = pathname === `${mount}/` ? '/index.html'
      : pathname.startsWith(`${mount}/`) ? pathname.slice(mount.length)
      : pathname;
    const filename = path.resolve(root, `.${asset}`);
    if (!filename.startsWith(`${root}${path.sep}`) || !fs.statSync(filename, {throwIfNoEntry: false})?.isFile()) {
      res.writeHead(404).end();
      return;
    }
    res.setHeader('Content-Type', contentTypes[path.extname(filename)] ?? 'application/octet-stream');
    fs.createReadStream(filename).pipe(res);
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const origin = `http://127.0.0.1:${server.address().port}`;
  const expectExample = async fallback => {
    for (let i = 0; i < 100; i++) {
      const arrived = await evalPage(() => ({
        location: location.href, coordinate: document.querySelector('output')?.value,
      }));
      if (arrived.coordinate === '17/7') {
        assert.equal(arrived.location, `${origin}/examples/${fallback ? '?t=17%2F7#fall' : ''}`);
        return;
      }
      await sleep(100);
    }
    throw Error('The example did not restore exact t');
  };
  const returnToExample = async () => {
    await waitFor('\\bCoordinate 17/7\\b');
    await waitFor('^signal 6$');
    await capture('05-linked-example');
    await click('^Study: Site example');
    await click('^Return to example$');
  };
  try {
    await tab.send('Page.navigate', {url: `${origin}/examples/`});
    await expectExample(false);
    const anchor = await evalPage(() => {
      const link = document.querySelector('a');
      const r = link.getBoundingClientRect();
      return {target: link.target, x: r.x + r.width / 2, y: r.y + r.height / 2};
    });
    assert.equal(anchor.target, '');
    await clickAt(anchor.x, anchor.y);
    await returnToExample();
    await expectExample(false);
    await clickAt(anchor.x, anchor.y);
    await waitFor('^signal 6$');
    await evalPage(() => history.back());
    await expectExample(false);
    await tab.send('Page.navigate', {url: `${origin}/other/`});
    await tab.send('Page.navigate', {url: `${origin}${linked}`});
    await returnToExample();
    await expectExample(true);
    console.log('Site handoff passed: plain same-tab link, real reading at 17/7, Back, exact fallback.');
  } finally {
    server.closeAllConnections();
    await new Promise(resolve => server.close(resolve));
  }
}

async function exerciseViewports() {
  await tab.send('Page.navigate', {url: app});
  await waitFor('height 0\\.30625');
  for (const [width, height] of [[1429, 675], [1280, 600], [800, 600], [390, 844]]) {
    await tab.send('Emulation.setDeviceMetricsOverride', {
      width, height, deviceScaleFactor: 1, mobile: false,
    });
    const viewport = await evalPage(() => [innerWidth, innerHeight, document.scrollingElement.scrollHeight]);
    assert.deepEqual(viewport, [width, height, height]);
    await waitFor('^Scrub t, in seconds$');
    await capture(`viewport-${width}x${height}`);
    console.log(`${width}x${height}: no page scroll, scrubber visible.`);
  }
}

try {
  await tab.send('Page.enable');
  await tab.send('Emulation.setDeviceMetricsOverride', {
    width: 1440, height: 900, deviceScaleFactor: 1, mobile: false,
  });
  if (siteOnly) await exerciseSite();
  else if (viewportOnly) await exerciseViewports();
  else await exerciseStudy();
} catch (error) {
  await capture('browser-failure');
  throw error;
} finally {
  tab.close();
  await browser.send('Target.disposeBrowserContext', {browserContextId});
  browser.close();
}
