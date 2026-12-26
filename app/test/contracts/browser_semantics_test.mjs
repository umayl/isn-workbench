import assert from 'node:assert/strict';
import test from 'node:test';
import vm from 'node:vm';
import {focusedInput, semanticRect} from './browser_semantics.mjs';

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

function evaluate(fn, context, arg = null) {
  return vm.runInContext(`(${fn})(${JSON.stringify(arg)})`, context);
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
