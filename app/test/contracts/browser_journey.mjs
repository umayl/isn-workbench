// Run against a built workbench: node test/contracts/browser_journey.mjs
// Requires Chrome remote debugging (WORKBENCH_CDP, default port 9340).
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import {focusedInput, semanticRect} from './browser_semantics.mjs';
import {editorDiagnostics, recordInputEvents} from './browser_diagnostics.mjs';

const cdp = process.env.WORKBENCH_CDP ?? 'http://127.0.0.1:9340';
const app = process.env.WORKBENCH_URL ?? 'http://localhost:8483/';
const build = process.env.WORKBENCH_BUILD ?? path.join('build', 'web');
const frames = process.env.WORKBENCH_SCREENSHOTS;
const diagnostics = process.env.WORKBENCH_DIAGNOSTICS;
const siteOnly = process.argv.includes('--site');
const sitePositionOnly = process.argv.includes('--site-position');
const viewportOnly = process.argv.includes('--viewports');
const settingsOnly = process.argv.includes('--settings');
const historyOnly = process.argv.includes('--history');
const historySiteOnly = process.argv.includes('--history-site');
const trailMotionOnly = process.argv.includes('--trail-motion');
const trailVisualOnly = trailMotionOnly || process.argv.includes('--trail-visual');
const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
const inputActions = [];

function recordAction(action) {
  inputActions.push({at: Date.now(), ...action});
  if (inputActions.length > 64) inputActions.shift();
}

async function connect(url) {
  const ws = new WebSocket(url);
  await new Promise((resolve, reject) => {
    ws.addEventListener('open', resolve, {once: true});
    ws.addEventListener('error', reject, {once: true});
  });
  const calls = new Map();
  const listeners = new Set();
  const exceptions = [];
  let sequence = 0;
  ws.addEventListener('message', ({data}) => {
    const message = JSON.parse(data);
    if (message.method === 'Runtime.exceptionThrown') {
      exceptions.push(message.params);
      if (exceptions.length > 16) exceptions.shift();
    }
    if (message.method) {
      for (const listener of listeners) listener(message);
    }
    const scheduled = calls.get(message.id);
    if (!scheduled) return;
    calls.delete(message.id);
    clearTimeout(scheduled.timer);
    if (message.error) scheduled.reject(new Error(`${scheduled.method}: ${message.error.message}`));
    else scheduled.resolve(message.result);
  });
  return {
    close: () => ws.close(),
    exceptions,
    onEvent: listener => {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    send: (method, params = {}) => new Promise((resolve, reject) => {
      const id = ++sequence;
      const timer = setTimeout(() => reject(new Error(`CDP timeout: ${method}`)), 10000);
      calls.set(id, {resolve, reject, method, timer});
      ws.send(JSON.stringify({id, method, params}));
    }),
    // Subscribe before triggering navigation, so polling never races the old document.
    navigate: async action => {
      let listener;
      let timer;
      const arrived = new Promise((resolve, reject) => {
        listener = ({data}) => {
          const message = JSON.parse(data);
          if (message.method === 'Page.frameNavigated' && !message.params.frame.parentId) {
            resolve();
          }
        };
        ws.addEventListener('message', listener);
        timer = setTimeout(() => reject(new Error('CDP timeout: main-frame navigation')), 10000);
      });
      try {
        await Promise.all([arrived, action()]);
      } finally {
        clearTimeout(timer);
        ws.removeEventListener('message', listener);
      }
    },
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

async function waitFor(pattern, pointerReady = false) {
  const end = Date.now() + (trailVisualOnly ? 15000 : 45000);
  while (Date.now() < end) {
    const hit = await evalPage(semanticRect, pattern, pointerReady);
    if (hit) return hit;
    await sleep(100);
  }
  if (trailVisualOnly) throw new Error(`UI did not show ${pattern}`);
  throw new Error(`UI did not show ${pattern}: ${JSON.stringify(await evalPage(semanticRect, null))}`);
}

async function click(pattern, button = 'left') {
  // Flutter Web can place an empty semantics node over the scene. The
  // journeys verify the resulting action rather than DOM hit-test identity.
  const {x, y} = await waitFor(pattern);
  await clickAt(x, y, button, pattern);
}

async function clickAt(x, y, button = 'left', expected = null) {
  recordAction({type: 'mouse', x, y, button, expected});
  for (const type of ['mousePressed', 'mouseReleased']) {
    await tab.send('Input.dispatchMouseEvent', {type, x, y, button, clickCount: 1});
  }
}

async function touchAt(x, y) {
  recordAction({type: 'touch', x, y});
  await tab.send('Input.dispatchTouchEvent', {
    type: 'touchStart', touchPoints: [{x, y}],
  });
  await tab.send('Input.dispatchTouchEvent', {
    type: 'touchEnd', touchPoints: [],
  });
}

async function touchSwipe(x, from, to) {
  await tab.send('Input.dispatchTouchEvent', {
    type: 'touchStart', touchPoints: [{x, y: from}],
  });
  for (let i = 1; i <= 8; i++) {
    await tab.send('Input.dispatchTouchEvent', {
      type: 'touchMove', touchPoints: [{x, y: from + (to - from) * i / 8}],
    });
    await sleep(20);
  }
  await tab.send('Input.dispatchTouchEvent', {type: 'touchEnd', touchPoints: []});
  await sleep(400);
}

async function returnToStep(pattern, preview) {
  await click(pattern);
  // The previous step's return button can remain in semantics until the next frame.
  await waitFor(preview);
  await click('^Return here ⏎$');
}

async function key(key, code, windowsVirtualKeyCode, modifiers = 0) {
  recordAction({type: 'key', key, code, modifiers});
  for (const type of ['keyDown', 'keyUp']) {
    await tab.send('Input.dispatchKeyEvent', {type, key, code, windowsVirtualKeyCode, modifiers});
  }
}

async function waitForInput(predicate, message) {
  const end = Date.now() + 45000;
  while (Date.now() < end) {
    const active = await evalPage(focusedInput);
    if (active && predicate(active)) return active;
    await sleep(100);
  }
  assert.fail(`${message}: ${JSON.stringify(await evalPage(editorDiagnostics))}`);
}

async function edit(text) {
  if (!await evalPage(focusedInput)) {
    let editor = await evalPage(semanticRect, '^ISN source editor$');
    if (!editor) {
      await click('^Study: Falling ball$');
      await click('^ISN source$');
      editor = await waitFor('^ISN source editor$');
    }
    if (!await evalPage(focusedInput)) {
      assert.ok(editor, 'ISN source editor is not accessible');
      const {x, y} = editor;
      await clickAt(x, y, 'left', '^ISN source editor$');
    }
  }
  await waitForInput(() => true, 'ISN source editor did not receive focus');
  assert.ok(await evalPage(focusedInput), 'ISN source editor did not receive focus');
  await key('a', 'KeyA', 65, 2);
  await waitForInput(active => active.start === 0 && active.end === active.value.length,
    'ISN source editor did not select all source');
  await tab.send('Input.insertText', {text});
  const active = await waitForInput(
    active => active.value.replace(/\r/g, '') === text.replace(/\r/g, ''),
    'ISN source editor did not accept source');
  assert.ok(active, 'ISN source editor lost focus');
  assert.equal(active.value.replace(/\r/g, ''), text.replace(/\r/g, ''));
}

async function capture(name, directory = frames) {
  if (!directory) return;
  const {data} = await tab.send('Page.captureScreenshot', {format: 'png'});
  fs.mkdirSync(directory, {recursive: true});
  fs.writeFileSync(path.join(directory, `${name}.png`), Buffer.from(data, 'base64'));
}

async function captureFailure(error) {
  try {
    const evidence = {
      error: {message: error.message, stack: error.stack},
      browser: metadata, actions: inputActions, exceptions: tab.exceptions,
      editor: await evalPage(editorDiagnostics),
      labels: await evalPage(semanticRect, null),
    };
    console.error(`Browser failure: ${error.message.split(': [')[0]}`);
    if (diagnostics) {
      fs.mkdirSync(diagnostics, {recursive: true});
      fs.writeFileSync(path.join(diagnostics, 'browser-failure.json'),
        JSON.stringify(evidence, null, 2));
      const tree = await tab.send('Accessibility.getFullAXTree');
      fs.writeFileSync(path.join(diagnostics, 'accessibility-tree.json'),
        JSON.stringify(tree, null, 2));
    }
  } catch (diagnosticError) {
    console.error(`Could not capture browser diagnostics: ${diagnosticError.message}`);
  }
  try {
    await capture('browser-failure', diagnostics ?? frames);
  } catch (screenshotError) {
    console.error(`Could not capture failure screenshot: ${screenshotError.message}`);
  }
}

function source(height) {
  return `height(position) {
    [0ₜ ⇒ 1ₜ] : ${height} - position,
    [1ₜ ⇒ 3ₜ] : ${height} - position,
    [3ₜ] : ${height - 3},
}

seen(position) {
    [0ₜ ⇒ 1.5ₜ] : height(position),
    [2ₜ ⇒ 3ₜ] : height(position),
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
  await waitFor('^Step 2, Model edit: Edited source');
  await edit(source(12).replace('12 - position', '12 - '));
  await waitFor('Showing revision 2 · draft has [0-9]+ error');
  await waitFor('height 9\\.75');
  assert.equal(await evalPage(semanticRect, '^Step 3,'), null);
  await capture('02-invalid-draft');
  await edit(source(14));
  await waitFor('height 11\\.75');
  assert.equal(await evalPage(semanticRect, 'draft has [0-9]+ error'), null);
  const scrubber = await waitFor('^Scrub t, in seconds$');
  await clickAt(scrubber.x, scrubber.y);
  await key('Home', 'Home', 36);
  await waitFor('\\bCoordinate 0 seconds\\b');
  await waitFor('^height 14(?:\\s|$)');
  await click('^height 14(?:\\s|$)');
  await waitFor('^Step 4, Observation: Inspected height');
  await click('^Study: Falling ball');
  await click('^Undo model edit$');
  await waitFor('^Step 5, Undo \\(model edit\\): Undid edited source');
  await waitFor('^height 12(?:\\s|$)');
  await returnToStep('^Step 2, Model edit: Edited source',
    '^Return here:.*Model edit · revision 2 · .* at 2\\.25');
  await waitFor('\\bCoordinate 2\\.25 seconds\\b');
  await waitFor('height 9\\.75');
  await edit(source(20));
  await waitFor('^Step 6, Model edit: Edited source');
  await waitFor('height 17\\.75');
  await click('^Step 3, Model edit: Edited source, on another branch$');
  await sleep(400);
  await returnToStep('^Step 4, Observation: Inspected height',
    '^Return here:.*Observation · revision 3 · .* at 0');
  await waitFor('\\bCoordinate 0 seconds\\b');
  await waitFor('^height 14(?:\\s|$)');
  await capture('03-returned-branch');
  console.log('Browser journey passed: edit → invalid draft → recovery → scrub → Undo → return → branch.');
  await click('^View: Orbit$');
  await click('^View: Lanes$');
  await waitFor('^View: Lanes ▾$');
  await waitFor('^Step 7, Observation: View: Lanes');
  await waitFor('^height 14(?:\\s|$)');
  await sleep(1000);
  await capture('04-lanes');
  console.log('Browser view switch passed without changing the reading.');
  await tab.send('Page.reload');
  await waitFor('^View: Lanes ▾$');
  await waitFor('^height 14(?:\\s|$)');
  await click('^Step 6, Model edit: Edited source, on another branch$');
  await sleep(400);
  await returnToStep('^Step 6, Model edit: Edited source',
    '^Return here:.*Model edit · revision 5 · .* at 2\\.25');
  await waitFor('height 17\\.75');
  await capture('06-restored-trail');
  console.log('Browser trail survived reload with both branches and the saved cursor.');
}

async function exerciseHistory() {
  await tab.send('Page.navigate', {url: app});
  await waitFor('height 0\\.30625');
  await edit(source(12));
  await waitFor('height 9\\.75');
  await click('height 9\\.75', 'right');
  await click('^Read across edits$');
  const firstPlot = await waitFor('^height across 2 steps: 1 change');
  await capture('history-wide');
  await clickAt(firstPlot.left + 14, firstPlot.y);
  await waitFor('^Return to 0ₜ$');
  await key('Home', 'Home', 36);
  await waitFor('^Return to 0ₜ$');
  await click('^Return to 0ₜ$');
  await waitFor('height 0\\.30625');
  await click('height 0\\.30625', 'right');
  await click('^Read across edits$');
  const secondPlot = await waitFor('^height across 2 steps: 1 change');
  await clickAt(secondPlot.left + secondPlot.width - 14, secondPlot.y);
  await waitFor('^Return to 1ₜ$');
  await key('End', 'End', 35);
  await click('^Return to 1ₜ$');
  await waitFor('height 9\\.75');
  const draft = source(12).replace('12 - position', '12 - ');
  await edit(draft);
  await waitFor('Showing revision 2 · draft has [0-9]+ error');
  await click('height 9\\.75', 'right');
  await click('^Read across edits$');
  const draftPlot = await waitFor('^height across 2 steps: 1 change');
  await clickAt(draftPlot.left + 14, draftPlot.y);
  await click('^Return to 0ₜ$');
  await waitFor('^Discard the current draft\\?$');
  await click('^Cancel$');
  const editor = await waitFor('^ISN source editor$');
  await clickAt(editor.x, editor.y);
  await waitForInput(active => active.value.replace(/\r/g, '') === draft,
    'Cancel did not preserve the source draft');
  await tab.send('Emulation.setDeviceMetricsOverride', {
    width: 390, height: 844, deviceScaleFactor: 1, mobile: false,
  });
  await tab.send('Emulation.setEmulatedMedia', {
    features: [{name: 'prefers-reduced-motion', value: 'reduce'}],
  });
  await sleep(250);
  await click('height 9\\.75', 'right');
  await click('^Read across edits$');
  await waitFor('^height across 2 steps: 1 change');
  await capture('history-narrow-reduced');
  await key('Escape', 'Escape', 27);
  await sleep(250);
  assert.equal(await evalPage(semanticRect, '^height across 2 steps:'), null);
  console.log('Browser history passed: parameterized reading, replay and non-destructive return.');
}

async function exerciseTrailVisual() {
  await tab.send('Emulation.setDeviceMetricsOverride', {
    width: 453, height: 292, deviceScaleFactor: 1, mobile: false,
  });
  await tab.send('Page.navigate', {url: app});
  await waitFor('height 0\\.30625');
  await waitFor('^Trail, 1 steps$');
  await sleep(5000);
  await capture('trail-dark-compact-single');

  if (!trailMotionOnly) {
  await tab.send('Input.dispatchMouseEvent', {
    type: 'mousePressed', x: 225, y: 160, button: 'left', buttons: 1, clickCount: 1,
  });
  await tab.send('Input.dispatchMouseEvent', {
    type: 'mouseMoved', x: 300, y: 106, button: 'left', buttons: 1,
  });
  await waitFor('^Scrubbing from 2\\.25 to .*provisional, not a trail step$');
  await waitFor('^Trail, 1 steps$');
  await capture('trail-dark-compact-provisional');
  await tab.send('Input.dispatchMouseEvent', {
    type: 'mouseReleased', x: 300, y: 106, button: 'left', buttons: 0, clickCount: 1,
  });
  await sleep(500);
  assert.equal(await evalPage(semanticRect, '^Scrubbing from '), null);
  await waitFor('^Trail, 1 steps$');
  const startTouchScrub = async () => {
    await tab.send('Input.dispatchTouchEvent', {
      type: 'touchStart', touchPoints: [{x: 310, y: 105}],
    });
    await tab.send('Input.dispatchTouchEvent', {
      type: 'touchMove', touchPoints: [{x: 370, y: 130}],
    });
    return waitFor('^Scrubbing from .*provisional, not a trail step$');
  };
  const firstTouch = await startTouchScrub();
  await capture('trail-dark-compact-touch-provisional');
  await tab.send('Input.dispatchTouchEvent', {type: 'touchCancel', touchPoints: []});
  await sleep(500);
  assert.equal(await evalPage(semanticRect, '^Scrubbing from '), null);
  await waitFor('^Trail, 1 steps$');
  const secondTouch = await startTouchScrub();
  assert.equal(secondTouch.label.match(/^Scrubbing from (.*?) to /)?.[1],
    firstTouch.label.match(/^Scrubbing from (.*?) to /)?.[1],
    'Touch cancellation must restore the completed coordinate');
  await tab.send('Input.dispatchTouchEvent', {type: 'touchCancel', touchPoints: []});
  await sleep(250);
  }
  await tab.navigate(() => tab.send('Page.reload'));
  await waitFor('height 0\\.30625');
  await sleep(500);

  await click('^Study: Falling ball$');
  await click('^ISN source$');
  const editor = await waitFor('^ISN source editor$');
  await clickAt(editor.x, editor.y);
  const initialSource = (await waitForInput(() => true, 'Editor did not receive focus')).value;
  assert.ok(initialSource.includes('g: 9.8'), 'Expected the bundled falling-ball study');
  const compactEdit = async (value, step) => {
    await edit(initialSource.replace('g: 9.8', `g: ${value}`));
    await click('^Close$');
    await waitFor(`^Step ${step}, Model edit: Edited source, current step$`);
  };
  await compactEdit('8.8', 2);
  await compactEdit('8', 3);
  await compactEdit('7.8', 4);
  await compactEdit('7.6', 5);
  {
    const accessible = await evalPage(() => {
      let found;
      function walk(root) {
        for (const e of root.querySelectorAll('*')) {
          if (e.shadowRoot) walk(e.shadowRoot);
          if (e.tagName !== 'FLT-SEMANTICS' ||
              e.getAttribute('aria-label') !== 'Step 4, Model edit: Edited source, earlier step') continue;
          let p = e.parentElement;
          while (p && p.scrollWidth <= p.clientWidth) p = p.parentElement;
          const r = e.getBoundingClientRect();
          const viewport = p?.getBoundingClientRect();
          found = {scrollTop: p?.scrollTop, scrollHeight: p?.scrollHeight,
            clientHeight: p?.clientHeight, label: e.getAttribute('aria-label'),
            role: e.getAttribute('role'), nodeTop: r.top, nodeBottom: r.bottom,
            viewportTop: viewport?.top, viewportBottom: viewport?.bottom};
        }
      }
      walk(document);
      return found;
    });
    assert.ok(accessible, 'Earlier step must expose a named accessible control');
    console.log('Trail semantics geometry:', JSON.stringify(accessible));
    assert.equal(accessible.role, 'button');
    assert.equal(accessible.scrollTop, 0, 'Horizontal trail must not scroll vertically in semantics');
    assert.ok(accessible.nodeTop >= accessible.viewportTop &&
      accessible.nodeBottom <= accessible.viewportBottom,
    'Accessible node must align vertically with its visible trail');
    const tree = await tab.send('Accessibility.getFullAXTree');
    assert.ok(tree.nodes.some(node =>
      node.role?.value === 'button' &&
      node.name?.value === 'Step 4, Model edit: Edited source, earlier step'),
    'Browser accessibility tree must expose the named step button');
  }
  if (trailMotionOnly) {
    const recordHover = async (prefix, x, y) => {
      const observed = [];
      const unsubscribe = tab.onEvent(message => {
        if (message.method !== 'Page.screencastFrame') return;
        observed.push({at: Date.now(), data: message.params.data});
        tab.send('Page.screencastFrameAck', {sessionId: message.params.sessionId}).catch(() => {});
      });
      await tab.send('Page.startScreencast', {format: 'jpeg', quality: 75, everyNthFrame: 1});
      const start = Date.now();
      try {
        await tab.send('Input.dispatchMouseEvent', {type: 'mouseMoved', x, y, button: 'none'});
        await sleep(80);
        await capture(`${prefix}-80ms`);
        await sleep(240);
        await capture(`${prefix}-320ms`);
      } finally {
        await tab.send('Page.stopScreencast');
        unsubscribe();
      }
      if (frames) {
        fs.mkdirSync(frames, {recursive: true});
        for (const [index, frame] of observed.entries()) {
          fs.writeFileSync(path.join(frames, `${prefix}-frame-${index}-${frame.at - start}ms.jpg`),
            Buffer.from(frame.data, 'base64'));
        }
      }
      console.log(`${prefix}: ${observed.length} actual browser frames in ${Date.now() - start}ms`);
      return observed.length;
    };
    const node = await waitFor('^Step 4, Model edit: Edited source, earlier step$');
    await capture('trail-hover-before');
    await recordHover('trail-hover', node.x, node.y);
    console.log('Hover at physical trail location:', JSON.stringify(
      (await evalPage(semanticRect, null)).filter(label => label.includes('Return here:'))));
    {
      const target = await waitFor('^Return here ⏎$');
      for (let i = 1; i <= 8; i++) {
        await tab.send('Input.dispatchMouseEvent', {type: 'mouseMoved',
          x: node.x + (target.x - node.x) * i / 8,
          y: node.y + (target.y - node.y) * i / 8, button: 'none'});
        await sleep(45);
      }
      await sleep(180);
      await waitFor('^Return here ⏎$');
      await capture('trail-hover-card-accessible');
    }
    await tab.send('Input.dispatchMouseEvent', {type: 'mouseMoved', x: 450, y: 30, button: 'none'});
    await sleep(750);
    await capture('trail-hover-leave');
    const earlier = await waitFor('^Step 3, Model edit: Edited source, earlier step$');
    await clickAt(earlier.x, earlier.y);
    await waitFor('^Return here:.*Model edit · revision 3');
    await click('^Return here ⏎$');
    await waitFor('^Step 3, Model edit: Edited source, current step$');
    await compactEdit('7', 6);
    await capture('trail-branch-hover-before');
    const branch = await waitFor('^Step 4, Model edit: Edited source, on another branch$');
    assert.ok(branch && branch.x > 0 && branch.x < 453 && branch.y > 0 && branch.y < 292,
      'Real alternate branch must be visibly available');
    await recordHover('trail-branch-hover', branch.x, branch.y);
    await waitFor('^Return here:.*Model edit · revision 4');
    await tab.send('Input.dispatchMouseEvent', {type: 'mouseMoved', x: 150, y: 210, button: 'none'});
    await sleep(180);
    await capture('trail-branch-hover-leave');
    console.log('Real alternate branch pointer hover passed.');
    return;
  }
  await click('^Step 4, Model edit: Edited source, earlier step$');
  await tab.send('Input.dispatchMouseEvent', {type: 'mouseMoved', x: 450, y: 30, button: 'none'});
  await sleep(750);
  await waitFor('^Return here:.*Model edit · revision 4');
  await key('Home', 'Home', 36);
  await key('ArrowRight', 'ArrowRight', 39);
  await key('ArrowRight', 'ArrowRight', 39);
  await waitFor('^Return here:.*Model edit · revision 3');
  await click('^Return here ⏎$');
  await waitFor('^Step 3, Model edit: Edited source, current step$');
  const motion = [];
  const unsubscribe = tab.onEvent(message => {
    if (message.method !== 'Page.screencastFrame') return;
    motion.push({at: Date.now(), data: message.params.data});
    tab.send('Page.screencastFrameAck', {sessionId: message.params.sessionId}).catch(() => {});
  });
  let observed;
  await tab.send('Page.startScreencast', {format: 'jpeg', quality: 75, everyNthFrame: 1});
  try {
    await compactEdit('7', 6);
    observed = Date.now();
    await sleep(350);
  } finally {
    await tab.send('Page.stopScreencast');
    unsubscribe();
  }
  const transition = motion.filter(frame =>
    frame.at >= observed - 200 && frame.at <= observed + 350);
  assert.ok(transition.length >= 2, 'Too few browser frames to inspect branch motion');
  if (frames) {
    fs.mkdirSync(frames, {recursive: true});
    for (const [index, frame] of transition.entries()) {
      fs.writeFileSync(path.join(frames, `trail-motion-${index}-${frame.at - observed}ms.jpg`),
        Buffer.from(frame.data, 'base64'));
    }
  }
  console.log(`Captured ${transition.length} actual browser frames around branch creation.`);
  await compactEdit('6.8', 7);
  await click('^Step 6, Model edit: Edited source, earlier step$');
  await key('Home', 'Home', 36);
  await key('ArrowRight', 'ArrowRight', 39);
  await key('ArrowRight', 'ArrowRight', 39);
  const alternative = await waitFor('^Step 4, Model edit: Edited source, on another branch$');
  await sleep(1000);
  await capture('trail-dark-compact-fork');

  await touchAt(alternative.x, alternative.y);
  await waitFor('^Return here:.*Model edit · revision 4');
  await waitFor('^Step 5, Model edit: Edited source, on another branch$');
  await capture('trail-dark-compact-touch-preview');
  await key('ArrowRight', 'ArrowRight', 39);
  await waitFor('^Return here:.*Model edit · revision 5');
  await capture('trail-dark-compact-keyboard-focus');
  await key('Enter', 'Enter', 13);
  await waitFor('^Step 5, Model edit: Edited source, current step$');
  await key('Home', 'Home', 36);
  await key('ArrowRight', 'ArrowRight', 39);
  await waitFor('^Return here:.*Model edit · revision 2');
  await key('Enter', 'Enter', 13);
  await waitFor('^Step 2, Model edit: Edited source, current step$');
  await capture('trail-dark-compact-return');

  await evalPage(() => localStorage.setItem('isn.workbench.preferences', JSON.stringify({
    format: 'isn-workbench-preferences', version: 1,
    theme: {builtIn: 'light'}, values: {}, keymap: {}, themes: {},
  })));
  await tab.navigate(() => tab.send('Page.reload'));
  await waitFor('^Step 2, Model edit: Edited source, current step$');
  await sleep(500);
  await capture('trail-light-compact-return');
  await click('^Step 1, Start: Opened study, earlier step$');
  await tab.send('Input.dispatchMouseEvent', {type: 'mouseMoved', x: 450, y: 30, button: 'none'});
  await sleep(750);
  await waitFor('^Return here:.*revision 1');
  await key('ArrowRight', 'ArrowRight', 39);
  await key('ArrowRight', 'ArrowRight', 39);
  await waitFor('^Return here:.*revision 3');
  const lightAlternative = await waitFor('^Step 6, Model edit: Edited source, on another branch$');
  await touchAt(lightAlternative.x, lightAlternative.y);
  await waitFor('^Return here:.*Model edit · revision 6');
  await capture('trail-light-compact-touch-preview');
  await key('Escape', 'Escape', 27);
  await waitFor('^Step 2, Model edit: Edited source, current step$');

  await evalPage(() => localStorage.setItem('isn.workbench.preferences', JSON.stringify({
    format: 'isn-workbench-preferences', version: 1,
    theme: {builtIn: 'dark'}, values: {}, keymap: {}, themes: {},
  })));
  await tab.send('Emulation.setDeviceMetricsOverride', {
    width: 1920, height: 1200, deviceScaleFactor: 1, mobile: false,
  });
  await tab.navigate(() => tab.send('Page.reload'));
  await waitFor('^Step 2, Model edit: Edited source, current step$');
  await sleep(500);
  await capture('trail-dark-return');
  await evalPage(() => localStorage.setItem('isn.workbench.preferences', JSON.stringify({
    format: 'isn-workbench-preferences', version: 1,
    theme: {builtIn: 'light'}, values: {}, keymap: {}, themes: {},
  })));
  await tab.navigate(() => tab.send('Page.reload'));
  await waitFor('^Step 2, Model edit: Edited source, current step$');
  await sleep(500);
  await capture('trail-light-return');

  await evalPage(() => localStorage.setItem('isn.workbench.preferences', JSON.stringify({
    format: 'isn-workbench-preferences', version: 1,
    theme: {builtIn: 'light'}, values: {'interface.textScale': 2}, keymap: {}, themes: {},
  })));
  await tab.send('Emulation.setDeviceMetricsOverride', {
    width: 390, height: 844, deviceScaleFactor: 1, mobile: false,
  });
  await tab.send('Emulation.setEmulatedMedia', {
    features: [{name: 'prefers-reduced-motion', value: 'reduce'}],
  });
  await tab.navigate(() => tab.send('Page.reload'));
  await waitFor('^Step 2, Model edit: Edited source, current step$');
  await sleep(500);
  await capture('trail-light-enlarged-reduced');
  console.log('Trail visual journey passed: real fork, touch preview, keyboard return, light and enlarged reduced motion.');
}

async function exerciseSite(positionInput = false, history = false) {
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
        source: positionInput
          ? 'signal(position) { [⇒] : 2·factor + position - position, }\n'
          : 'signal: 2·factor\n',
        readingQuery: positionInput ? 'signal({coordinate})' : 'signal',
        views: [{id: 'chart', label: 'View: Chart',
          source: positionInput
            ? 'chart(position) { [⇒] : { mark: dot, x: position, y: signal(position) }, }\n'
            : 'chart(position) { [⇒] : { mark: dot, x: position, y: signal }, }\n',
          query: 'chart({coordinate})'}],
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
  const reading = positionInput
    ? '^signal\\(\\{coordinate\\}\\) 6(?:\\s|$)'
    : '^signal 6(?:\\s|$)';
  const returnToExample = async () => {
    await waitFor('\\bCoordinate 17/7\\b');
    await waitFor(reading);
    await capture('05-linked-example');
    await click('^Study: Site example');
    await tab.navigate(() => click('^Return to example$'));
  };
  try {
    await tab.navigate(() => tab.send('Page.navigate', {url: `${origin}/examples/`}));
    await expectExample(false);
    const anchor = await evalPage(() => {
      const link = document.querySelector('a');
      const r = link.getBoundingClientRect();
      return {target: link.target, x: r.x + r.width / 2, y: r.y + r.height / 2};
    });
    assert.equal(anchor.target, '');
    await tab.navigate(() => clickAt(anchor.x, anchor.y));
    if (positionInput) {
      await waitFor(reading);
      if (history) {
        await edit('signal(position) { [⇒] : 3·factor + position - position, }\n');
        const changed = '^signal\\(\\{coordinate\\}\\) 9(?:\\s|$)';
        const plot = '^signal\\(\\{coordinate\\}\\) across 2 steps:';
        await waitFor(changed);
        await click(changed, 'right');
        await click('^Read across edits$');
        const historyPlot = await waitFor(`${plot} 1 change`);
        await clickAt(historyPlot.left + 14, historyPlot.y);
        await waitFor('^Return to 0ₜ$');
        await key('Home', 'Home', 36);
        await click('^Return to 0ₜ$');
        await waitFor(reading);
        console.log('Site history passed: exact-coordinate expression and return.');
      }
      await click('^View: Chart ▾$');
      await click('^View: Lanes$');
      await waitFor('^View: Lanes ▾$');
      await waitFor(reading);
      await click('^View: Lanes ▾$');
      await click('^View: Orbit$');
      await waitFor('^View: Orbit ▾$');
      await waitFor(reading);
      console.log('Site explicit-input Lanes and Orbit selections passed.');
    }
    await returnToExample();
    await expectExample(false);
    await tab.navigate(() => clickAt(anchor.x, anchor.y));
    await waitFor(reading);
    await tab.navigate(() => evalPage(() => history.back()));
    await expectExample(false);
    await tab.navigate(() => tab.send('Page.navigate', {url: `${origin}/other/`}));
    await tab.navigate(() => tab.send('Page.navigate', {url: `${origin}${linked}`}));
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

async function exerciseSettingsShortcut() {
  for (const [width, height] of [[320, 844], [390, 844], [1440, 900]]) {
    await tab.send('Emulation.setDeviceMetricsOverride', {
      width, height, deviceScaleFactor: 1, mobile: false,
    });
    await tab.send('Page.navigate', {url: app});
    await waitFor('height 0\\.30625');
    await tab.send('Input.dispatchKeyEvent', {
      type: 'keyDown', key: 'Control', code: 'ControlLeft',
      windowsVirtualKeyCode: 17, modifiers: 2,
    });
    await key(',', 'Comma', 188, 2);
    await tab.send('Input.dispatchKeyEvent', {
      type: 'keyUp', key: 'Control', code: 'ControlLeft', windowsVirtualKeyCode: 17,
    });
    await waitFor('^Close settings \\(Esc\\)$');
    await capture(`settings-${width}`);
    await key('Escape', 'Escape', 27);
    await sleep(300);
    assert.equal(await evalPage(semanticRect, '^Close settings \\(Esc\\)$'), null);
    await click('^Settings$');
    await waitFor('^Close settings \\(Esc\\)$');
    await key('Escape', 'Escape', 27);
    await sleep(300);
    {
      const {x, y} = await waitFor('^Settings$');
      await touchAt(x, y);
      await waitFor('^Close settings \\(Esc\\)$');
      const density = width === 390 ? 'Spacious' : 'Compact';
      const choice = await waitFor(`^${density} ${density}$`);
      await touchAt(choice.x, choice.y);
      let saved;
      for (let i = 0; i < 30; i++) {
        saved = await evalPage(() => JSON.parse(localStorage.getItem('isn.workbench.preferences') ?? '{}')
          .values?.['interface.density']);
        if (saved === density.toLowerCase()) break;
        await sleep(50);
      }
      assert.equal(saved, density.toLowerCase(), 'Touch did not change density');
      if (width <= 390) {
        const hints = await waitFor('^Hints, expanded Hints$');
        await touchSwipe(width / 2, 740, 410);
        const scrolledHints = await evalPage(semanticRect, '^Hints, expanded Hints$');
        assert.ok(!scrolledHints || scrolledHints.y < hints.y, 'Settings content did not scroll');
        const theme = await waitFor('^Theme Theme$');
        await touchSwipe(width / 2, 220, 125);
        const scrolledTheme = await evalPage(semanticRect, '^Theme Theme$');
        assert.ok(!scrolledTheme || scrolledTheme.y < theme.y, 'Settings navigation did not scroll');
      }
      await key('Escape', 'Escape', 27);
    }
    console.log(`Settings keyboard, pointer and touch verified at ${width}x${height}.`);
  }
}

try {
  await tab.send('Page.enable');
  await tab.send('Runtime.enable');
  await tab.send('Accessibility.enable');
  await tab.send('Page.addScriptToEvaluateOnNewDocument', {
    source: `(${recordInputEvents})();`,
  });
  await tab.send('Emulation.setDeviceMetricsOverride', {
    width: 1440, height: 900, deviceScaleFactor: 1, mobile: false,
  });
  if (historyOnly) await exerciseHistory();
  else if (historySiteOnly) await exerciseSite(true, true);
  else if (trailVisualOnly) await exerciseTrailVisual();
  else if (settingsOnly) await exerciseSettingsShortcut();
  else if (siteOnly || sitePositionOnly) await exerciseSite(sitePositionOnly);
  else if (viewportOnly) await exerciseViewports();
  else await exerciseStudy();
} catch (error) {
  await captureFailure(error);
  throw error;
} finally {
  tab.close();
  await browser.send('Target.disposeBrowserContext', {browserContextId});
  browser.close();
}
