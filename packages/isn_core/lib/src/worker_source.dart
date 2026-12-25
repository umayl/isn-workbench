/// The Web Worker that holds the WebAssembly core. It is started from this text, so a host serves
/// only `isn_bridge.wasm`.
///
/// The first message names the module's URL and is answered with `{ready}` or `{error}`. Every
/// later message is a request, answered with the status and text of `isn_respond` or `visn_respond`.
/// A trap leaves the instance where it stopped, so the worker answers with the trap and starts
/// a fresh instance from the compiled module.
///
/// Where the browser has JavaScript Promise Integration, each read runs on a stack of its own
/// through `WebAssembly.promising`. In Chromium that stack holds about twice as deep a recursion
/// as the worker's own; elsewhere the read runs on the worker's stack.
const workerSource = r'''
'use strict';
const FAILED = 101;
const encoder = new TextEncoder();
const decoder = new TextDecoder();
let module;
let core;
let read;
let scene;

function start() {
  core = new WebAssembly.Instance(module, {}).exports;
  const wrap = fn => WebAssembly.promising ? WebAssembly.promising(fn) : fn;
  read = wrap(core.isn_respond);
  scene = wrap(core.visn_respond);
}

async function respond(request, operation) {
  const bytes = encoder.encode(request);
  const at = core.isn_alloc(bytes.length);
  new Uint8Array(core.memory.buffer, at, bytes.length).set(bytes);
  const slots = core.isn_alloc(8);
  const status = await operation(at, bytes.length, slots, slots + 4);
  const words = new DataView(core.memory.buffer);
  const out = words.getUint32(slots, true);
  const length = words.getUint32(slots + 4, true);
  const text = decoder.decode(new Uint8Array(core.memory.buffer, out, length));
  core.isn_free(out, length);
  core.isn_free(slots, 8);
  core.isn_free(at, bytes.length);
  return {status, text};
}

onmessage = async ({data}) => {
  if (data.module !== undefined) {
    try {
      const response = await fetch(data.module);
      if (!response.ok) throw new Error(`${data.module}: ${response.status} ${response.statusText}`);
      module = await WebAssembly.compile(await response.arrayBuffer());
      start();
      postMessage({ready: true});
    } catch (error) {
      postMessage({error: String(error)});
    }
    return;
  }
  let answer;
  try {
    answer = await respond(data.request, data.scene ? scene : read);
  } catch (error) {
    start();
    answer = {status: FAILED, text: String(error)};
  }
  postMessage(answer);
};
''';
