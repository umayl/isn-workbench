import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';
import vm from 'node:vm';

const html = fs.readFileSync(new URL('../../web/index.html', import.meta.url), 'utf8');
const handler = html.match(/<script>\s*(function workbenchReturnToExample[\s\S]+?)\s*<\/script>/)[1];
const target = 'https://isn-lang.org/examples/?mode=all&t=17%2F7#fall';

function navigate(previous, destination = target) {
  const calls = [];
  const navigation = {
    currentEntry: {index: previous ? 1 : 0},
    entries: () => [{url: previous}, {url: 'https://isn-lang.org/workbench/'}],
  };
  const sandbox = vm.createContext({
    URL,
    window: {navigation},
    history: {back: () => calls.push('back')},
    location: {origin: 'https://isn-lang.org', assign: url => calls.push(url)},
    destination,
  });
  vm.runInContext(`${handler}\nworkbenchReturnToExample(destination);`, sandbox);
  return calls;
}

test('uses Back for the same example page regardless of its fragment or t', () => {
  assert.deepEqual(navigate('https://isn-lang.org/examples/?t=2&mode=all'), ['back']);
});

test('opens the exact anchor and coordinate without a matching history entry', () => {
  assert.deepEqual(navigate(null), [target]);
  assert.deepEqual(navigate('https://isn-lang.org/examples/?mode=other'), [target]);
  assert.deepEqual(navigate('https://isn-lang.org/examples/other/'), [target]);
  assert.deepEqual(navigate(null, 'https://elsewhere.test/#fall'), []);
});
