import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import {focusedInput, semanticRect} from './browser_semantics.mjs';
import {editorDiagnostics, recordInputEvents} from './browser_diagnostics.mjs';

function element(tagName, label, {x = 10, y = 20, width = 200, height = 100} = {}) {
  return {
    tagName,
    textContent: '',
    matches: () => ['TEXTAREA', 'INPUT'].includes(tagName),
    hasAttribute: name => name === 'aria-label' && label !== null,
    getAttribute: name => name === 'aria-label' ? label : null,
    getBoundingClientRect: () => ({
      x, y, left: x, top: y, width, height, right: x + width, bottom: y + height,
    }),
  };
}

function page(nodes, activeElement = null) {
  return vm.createContext({
    document: {querySelectorAll: () => nodes, activeElement},
    innerWidth: 1440,
    innerHeight: 900,
  });
}

function evaluate(fn, context, arg = null, ...args) {
  return vm.runInContext(`(${fn})(${[arg, ...args].map(x => JSON.stringify(x)).join(',')})`, context);
}

test('finds the native labelled editor inside Flutter shadow semantics', () => {
  const editor = element('TEXTAREA', 'ISN source editor');
  const wrapper = element('FLT-SEMANTICS', null);
  const context = page([{shadowRoot: {querySelectorAll: () => [wrapper, editor]},
    tagName: 'FLT-GLASS-PANE', matches: () => false}]);
  const hit = evaluate(semanticRect, context, '^ISN source editor$');
  assert.equal(hit.label, 'ISN source editor');
  assert.equal(hit.x, 110);
  assert.equal(hit.y, 70);
  assert.ok(evaluate(semanticRect, context, null).includes('ISN source editor'));
});

test('keeps Flutter semantic buttons reachable', () => {
  const button = element('FLT-SEMANTICS', null);
  button.textContent = 'Study: Falling ball';
  assert.equal(evaluate(semanticRect, page([button]), '^Study: Falling ball$').label,
    'Study: Falling ball');
});

test('pointer readiness rejects an editor covered by an anonymous semantic overlay', () => {
  const editor = element('TEXTAREA', 'ISN source editor');
  editor.contains = () => false;
  const overlay = element('FLT-SEMANTICS', null);
  const context = page([editor, overlay]);
  context.document.elementFromPoint = () => overlay;
  assert.ok(evaluate(semanticRect, context, '^ISN source editor$'));
  assert.equal(evaluate(semanticRect, context, '^ISN source editor$', true), null);
  context.document.elementFromPoint = () => editor;
  assert.equal(evaluate(semanticRect, context, '^ISN source editor$', true).label,
    'ISN source editor');
});

test('pointer readiness follows the actual hit target through shadow roots', () => {
  const editor = element('TEXTAREA', 'ISN source editor');
  const host = element('FLT-GLASS-PANE', null);
  host.shadowRoot = {
    querySelectorAll: () => [editor],
    elementFromPoint: () => editor,
  };
  const context = page([host]);
  context.document.elementFromPoint = () => host;
  assert.equal(evaluate(semanticRect, context, '^ISN source editor$', true).label,
    'ISN source editor');
});

test('does not treat a missing, unlabelled, hidden or offscreen field as accessible', () => {
  for (const nodes of [
    [],
    [element('TEXTAREA', null)],
    [element('TEXTAREA', 'ISN source editor', {width: 0})],
    [element('TEXTAREA', 'ISN source editor', {x: 1440})],
  ]) {
    assert.equal(evaluate(semanticRect, page(nodes), '^ISN source editor$'), null);
  }
});

test('focus readiness requires the named source editor, not another input', () => {
  const editor = element('TEXTAREA', 'ISN source editor');
  Object.assign(editor, {value: 'height()', selectionStart: 0, selectionEnd: 8});
  const context = page([], {shadowRoot: {activeElement: {
    shadowRoot: {activeElement: editor},
  }}});
  const active = evaluate(focusedInput, context);
  assert.equal(active.value, 'height()');
  assert.equal(active.start, 0);
  assert.equal(active.end, 8);
  assert.equal(evaluate(focusedInput, page([], element('INPUT', 'Search'))), null);
  assert.equal(evaluate(focusedInput, page([], element('TEXTAREA', null))), null);
  assert.equal(evaluate(focusedInput, page([])), null);
});

test('diagnostics distinguish a visible editor from a different click recipient', () => {
  const editor = element('TEXTAREA', 'ISN source editor');
  Object.assign(editor, {value: 'height()', selectionStart: 0, selectionEnd: 8});
  const overlay = element('FLT-SEMANTICS', null, {x: 0, y: 0, width: 1440, height: 900});
  const owner = element('FLT-SEMANTICS', null);
  owner.textContent = 'Scrub t, in seconds';
  overlay.parentElement = owner;
  const context = page([editor], overlay);
  Object.assign(context, {
    window: {workbenchInputEvents: []},
    navigator: {platform: 'Linux x86_64', userAgent: 'test', maxTouchPoints: 0},
    devicePixelRatio: 1,
    performance: {timeOrigin: 1000, now: () => 12},
    getComputedStyle: () => ({pointerEvents: 'auto', zIndex: '2'}),
  });
  context.document.hasFocus = () => true;
  context.document.elementFromPoint = () => overlay;
  const state = evaluate(editorDiagnostics, context);
  assert.equal(state.editors[0].element.label, 'ISN source editor');
  assert.equal(state.editors[0].centerHits[0].tag, 'FLT-SEMANTICS');
  assert.equal(state.editors[0].centerHits[0].label, null);
  assert.equal(state.editors[0].centerHits[0].ancestors[0].text, 'Scrub t, in seconds');
  assert.equal(state.activeChain[0].tag, 'FLT-SEMANTICS');
  assert.equal(state.device.platform, 'Linux x86_64');
});

test('event evidence captures the composed target and final default prevention', () => {
  const listeners = new Map();
  const tasks = [];
  const context = page([]);
  Object.assign(context, {
    window: {}, performance: {now: () => 12},
    setTimeout: task => tasks.push(task),
  });
  context.document.addEventListener = (type, listener) => listeners.set(type, listener);
  evaluate(recordInputEvents, context);
  const target = element('TEXTAREA', 'ISN source editor');
  const parent = element('FLT-SEMANTICS', null);
  target.getRootNode = () => ({host: parent});
  const event = {
    clientX: 110, clientY: 70, buttons: 1, pointerType: 'mouse',
    isTrusted: true, defaultPrevented: false, composedPath: () => [target],
  };
  listeners.get('pointerdown')(event);
  event.defaultPrevented = true;
  tasks.forEach(task => task());
  const recorded = context.window.workbenchInputEvents[0];
  assert.equal(recorded.target.label, 'ISN source editor');
  assert.equal(recorded.trusted, true);
  assert.equal(recorded.buttons, 1);
  assert.equal(recorded.ancestors[0].tag, 'FLT-SEMANTICS');
  assert.equal(recorded.defaultPrevented, true);
});
