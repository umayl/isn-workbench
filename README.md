**Author:** Oladapo Oyelaja  
**Date:** 26 December 2026

# ISN workbench
The ISN workbench is meant to be a live surface over [ISN](https://github.com/umayl/isn) programs: readings drawn as views written in [VISN](https://github.com/umayl/visn), a trail of every choice made in a session that can be walked back, and edits made on a drawing written back into the notation as text. It is to add no meaning of its own: everything it shows will be a reading by the ISN core, so it is being built from the core outwards, one piece at a time, along [ROADMAP IV](https://github.com/umayl/isn/blob/main/ROADMAP.md#iv-workbench). Its planned home is isn-lang.org/workbench.

The current implementation is a self-hosted foundation: authored ISN/VISN files describe parts of the interface and views, while a native web host supplies editing, rendering and file access. It requires the sibling `visn-ui` library and bridge. The current visual shell is **unapproved**; the product and self-hosting are incomplete. Files, views and choices are currently held in memory.

The earlier Flutter implementation is preserved in the repository as history, but is no longer the current workbench implementation. Sections I–IV below describe that earlier work; they are not a feature list or build guide for the new foundation.

## Running the self-hosted foundation

Place `visn-ui` alongside this repository. Install Node.js, Rust and the Rust `wasm32-unknown-unknown` target. From the `isn-workbench` directory:

```sh
npm run build
npm test
npm run dev
```

The build compiles the sibling `visn-ui` bridge to WebAssembly. Open `http://127.0.0.1:8501/`; the development server reads the sibling runtime and library files directly. The included sample can be edited in memory, and **Save copy** exports the selected source. This is a local development foundation, not a production release.

## Contents

* [I. What exists](#i-what-exists)
* [II. A first request](#ii-a-first-request)
* [III. Building and testing](#iii-building-and-testing)
* [IV. Limits](#iv-limits)
* [V. Where it sits](#v-where-it-sits)
* [VI. License](#vi-license)

## I. What exists

```
app/                       Flutter: a bundled study and a live Orbit view in Chrome
native/isn_bridge/         Rust: ISN readings and VISN scenes over a C ABI
packages/isn_core/         Dart: the same behind one interface, on the desktop and the web
.github/workflows/ci.yml   the Rust and Dart tests, on Linux, Windows and macOS
```

The app's code sits in `app/lib/`, one directory per surface. `app/lib/main.dart` and `app/lib/shell/` decide what is mounted.

| Directory | Holds |
| --- | --- |
| `shell/` | The screen, the session controller behind the `WorkbenchSession` interface, and the bundled and site studies. |
| `contracts/` | `workbench.dart`: the shared types and the interfaces between surfaces. |
| `study/` | The study engine over `isn_core`, and the playback rate. |
| `canvas/` | The falling-ball study and the Orbit instrument that draws its scene. |
| `trail/` | The trail graph, its store in local storage, and the trail view. |
| `editor/` | The notation editor: lexer, symbol spelling, hints and quick fixes. Not mounted. |
| `views/` | The view registry, view menu, thumbnails, playback bar and view editor. Not mounted. |
| `intake/` | Previews of views, libraries, themes and data before import. Not mounted. |
| `preferences/` | The preferences store, keymap, themes and the Settings window. The window is not mounted. |

**Mounted on `main`:**

* **Source pane.** A text field over the draft. Errors from the core are underlined; until a broken draft reads, the last valid revision stays on the canvas. **Undo model edit** appends a reversing edit.
* **Scrubber.** *t* from 0 to 3 s: arrows by 0.01 s, Page Up/Down by 0.3 s, Home/End to the ends.
* **Trail.** One line, a fork marked `? n/m`. ?/? step, Home/End go to the ends, ?/? switch branch at a fork, Esc goes back to the current step. Enter or **Return here** returns without erasing later choices. Kept per study in the browser's local storage.
* **Theme.** Dark. The site and the workbench take their tokens from one source, `app/assets/theme/`, exported by `app/tool/export_theme_tokens.dart`.

**In progress**, merged as code but not mounted, or landing from a `wb-*` branch:

* **Editor.** A typed `=>` becomes `?`, `*` becomes `?`, and `x_t` becomes `x?`; text under a hint fades instead of being underlined.
* **Playback** for the active view, Space to play or pause, stepping 0.01 s under reduced motion.
* **Draw this differently**: the view menu with live thumbnails, and **Lanes** beside Orbit.
* **Edit this view**: the view's VISN source beside a live drawing.
* **Settings window**: a Keyboard page with shortcut recording, conflicts and keymap files; Theme, Type and Motion pages with theme import, export and token editing.
* **Intake**: previews of views, libraries, themes and data before import.

**Planned:**

* Quick fixes for hints, once the core reports them.
* The rest of ROADMAP IV: the inspector from each key to its winning line, the panel of free inputs, scopes as bars on the axis, and edits on the canvas written back into the source.

### I.A. The bridge: `native/isn_bridge`

The ISN core meets a host at `isn::api::respond`. It takes a request in the shape of the core's [docs/json.md](https://github.com/umayl/isn/blob/fe6c7b3429b045fc84d68c23d5746e315f50cb98/docs/json.md) and returns the response, and `isn json` is the same function on standard input and output. VISN reads a view with `visn::scene`, documented in [docs/scene.md](https://github.com/umayl/visn/blob/7b0df5fb556cf39f634d606e55d32c19b9f7f4fb/docs/scene.md). Both share an ABI that dart:ffi on the desktop and JavaScript on the web call without generated glue. One crate builds both the native library and the `wasm32-unknown-unknown` module.

| Function | What it does |
| --- | --- |
| `isn_respond(request, len, out, out_len) -> i32` | Answers `len` bytes of UTF-8 JSON. It returns `0` with the response, `2` with the line `isn json` prints for a request it cannot read, or `101` with the message if the core panicked. The text is left in `*out` and `*out_len`, which need not be aligned. |
| `visn_respond(request, len, out, out_len) -> i32` | Reads a VISN view at one coordinate and returns a scene, using the same ABI. |
| `isn_alloc(len)` | Gives `len` zeroed bytes to write a request into. A WebAssembly host can reach only memory the module hands out. |
| `isn_free(ptr, len)` | Releases bytes from either of the other two. |

* **Pinned.** `Cargo.toml` takes the core from `umayl/isn` at rev `fe6c7b3`, without its `parallel` feature, and VISN from `umayl/visn` at rev `7b0df5f`. Without rayon the same build serves wasm32, which has no threads.
* **Checked byte for byte.** `packages/isn_core/test/fixtures/json.md` is a copy of docs/json.md. `tests/docs_json.rs` compares it with the file inside the pinned core, found through `cargo metadata`, so moving the pin without copying the file again fails.
* **Checked field for field.** The same tests send each of the file's 20 requests through `isn_respond` and compare the answer, as JSON, with the response printed under it. A request `isn json` cannot read must give status 2 and the exact line from docs/json.md VIII. A byte order mark is skipped, as `isn json` skips it.

### I.B. The Dart package: `packages/isn_core`

One interface. A conditional import picks the transport: `dart:ffi` on the desktop, `dart:js_interop` on the web.

```dart
static Future<IsnCore> open({String? module}); // throws IsnCoreUnavailable if it cannot load
Future<Answer> respond(String request);         // a request in the shape of docs/json.md
Future<Answer> scene(String request);           // a request in the shape of docs/scene.md
Future<void> close();                           // drops what is not answered yet
```

`module` is the path of the native library on the desktop, and the URL of `isn_bridge.wasm` on the web, resolved against the page. Every request ends in one of four answers:

| `Answer` | When |
| --- | --- |
| `Responded(json)` | The response, as `isn json` or `visn scene` writes it on standard output. |
| `Unreadable(reason)` | The request itself cannot be read: the line `isn json` prints when it exits with 2. |
| `Failed(message)` | The core stopped without a response: it panicked, or on the web its module trapped. |
| `Dropped()` | A newer request was made, or the core was closed, before this one was answered. |

**The latest request wins.** Requests are read one at a time. A new request drops every earlier one not yet answered, and their futures complete with `Dropped` at once. A request still waiting is never read. One already being read runs to its end, and its answer is thrown away. An answer is only ever delivered for the newest request, so no stale answer can arrive after a fresh one. `test/latest_wins_test.dart` holds this to six cases, among them three requests made together, a request dropped while the core is reading it, and a request pending at `close`.

**Off the isolate that asks.**

* **Desktop:** a helper isolate opens the native library and calls `isn_respond` or `visn_respond` through dart:ffi.
* **Web:** a Web Worker holds the WebAssembly module. The worker starts from JavaScript inlined in the package, so a host serves only `isn_bridge.wasm`. Where the browser has JavaScript Promise Integration (JSPI), each read runs on a stack of its own through `WebAssembly.promising`. After a trap the worker answers `Failed` and starts a fresh instance for the next request.
* **Tested:** while the core reads `count` at 300, the calling isolate's event loop counts its own turns, and the test fails if none came between the request and its answer.

## II. A first request

This program asks for `count` from the ISN README three times without waiting, as fast typing would. It mirrors the first case of `test/latest_wins_test.dart`, and runs from `packages/isn_core` on Windows after `dart run tool/build_bridge.dart native`.

```dart
import 'dart:convert';

import 'package:isn_core/isn_core.dart';

/// `count` from the ISN README (III.D.2), read at [at]. It reads `at + 1`.
String count(int at) => jsonEncode({
  'source': 'count() {\n    [⇒] : 0,\n    [0ₜ ⇒] : count(t - 1ₜ) + 1,\n}\n',
  'query': 'count',
  'at': '$at',
});

Future<void> main() async {
  final core = await IsnCore.open(module: 'build/isn_bridge.dll');
  final answers = await Future.wait([
    core.respond(count(1)),
    core.respond(count(2)),
    core.respond(count(3)),
  ]);
  for (final answer in answers) {
    print(switch (answer) {
      Responded(:final json) => 'display ${(jsonDecode(json) as Map)['display']}',
      Unreadable(:final reason) => 'unreadable: $reason',
      Failed(:final message) => 'failed: $message',
      Dropped() => 'dropped',
    });
  }
  await core.close();
}
```

```
dropped
dropped
display 4
```

On Linux and macOS the library is `build/libisn_bridge.so` or `build/libisn_bridge.dylib`. On the web, `module` is the URL of `isn_bridge.wasm`.

## III. Building and testing

Building needs Rust stable, with the `wasm32-unknown-unknown` target for the web, and Dart 3.13, alone or inside Flutter. The browser tests need Chrome. These are the commands `.github/workflows/ci.yml` runs, in its order. Under each block are the lines that matter from a run on Windows with rustc 1.99.1, Dart 3.13.7 and Chrome 159.0.8154.113, with paths shortened.

**The bridge**, in `native/isn_bridge`, on Linux, Windows and macOS:

```sh
cargo fmt --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
```

```
running 4 tests
test a_byte_order_mark_is_skipped_as_isn_json_skips_it ... ok
test an_unreadable_request_gets_the_line_isn_json_prints ... ok
test every_response_in_docs_json_comes_back_through_the_c_abi ... ok
test the_fixture_is_the_dependency_docs_byte_for_byte ... ok

test result: ok. 4 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 7.16s
```

**Dart on the desktop**, in `packages/isn_core`, on the same three:

```sh
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart run tool/build_bridge.dart native
dart test -p vm
```

```
Formatted 15 files (0 changed) in 0.09 seconds.
No issues found!
native: …\packages\isn_core\build\isn_bridge.dll
+9: All tests passed!
```

**Dart on the web**, in `packages/isn_core`, on Linux, compiled by dart2js and then by dart2wasm:

```sh
dart pub get
dart run tool/build_bridge.dart web
dart test -p chrome
dart test -p chrome -c dart2wasm
```

```
web: …\packages\isn_core\build\isn_bridge.wasm
+9 ~1: 1 skipped test.
+9 ~1: All other tests passed!
```

Both web runs end with those two lines. The skipped test is the depth probe of IV. `tool/build_bridge.dart` builds both targets when given no argument, and follows `CARGO_TARGET_DIR`. Edge, which is Chromium, passes the same way with `dart test -p edge`, or with `CHROME_EXECUTABLE` pointing at `msedge.exe`.

## IV. Limits

Every figure here was measured on the machine named in III, with the release build of the bridge.

### IV.A. The browser's stack bounds a read's depth

On the desktop the core's reader grows its own stack as it recurses. In the browser it cannot, and a read recurses on the engine's stack. The depth probe finds, for each recursive example in the ISN README and for the Unfinished pair of docs/json.md, the deepest read that answers and the first that fails:

```sh
dart test -p chrome -t probe --run-skipped -r expanded test/depth_probe_test.dart
```

| Example | Through JSPI: answers, fails | On the worker's own stack: answers, fails |
| --- | --- | --- |
| `count`, III.D.2 | 704, 705 | 352, 353 |
| `x(1ₜ)`, III.B | 571, 572 | 287, 288 |
| `light(0ₜ)`, III.C | 712, 713 | 357, 358 |
| `ping`, III.D.4 | 702, 703 | 348, 349 |
| `drop`, III.D.5 | 710, 711 | 355, 356 |
| Unfinished from docs/json.md, by budget | 713, 714 | 358, 359 |

These are Chrome 159.0.8154.113 on Windows, and Edge 159.0.4402.78 gave the same. Every failure is `RangeError: Maximum call stack size exceeded`, which the package returns as `Failed`. JSPI roughly doubles the depth. The second column is what a browser without JSPI gives: it was measured by having the worker call `isn_respond` directly instead of through `WebAssembly.promising`.

* **One pair of docs/json.md fails on the web.** The Unfinished request has a budget of 1000 and reads 1001 calls deep, past both columns. `test/docs_json_test.dart` expects `Failed` for it in the browser, so the test fails, and says why, the day that pair starts to read. The other 19 pairs must still match field for field.
* **The fix belongs to the core.** [ROADMAP I.B](https://github.com/umayl/isn/blob/main/ROADMAP.md#ib-read) plans to read anchor recursion whose value is only a call from a work list instead of the call stack, so that its depth is bounded by memory on every target, WebAssembly included. That covers the Unfinished pair, though not `count` or `x(1ₜ)`, whose calls sit inside arithmetic.

### IV.B. A long expression overflows the core's own stack

The core walks an expression's tree by recursion that its reader's stack growth does not cover, so a long enough expression runs out of any thread's stack. A sum `0 + 1 + … + (n − 1)` shows where:

* **Browser:** 2180 terms answer and 2181 fail with `RuntimeError: memory access out of bounds`, with or without JSPI. That is the module's own stack, in its memory. The worker recovers, and the probe above measures it.
* **Desktop:** on Windows, through the bridge in the Dart VM, 1220 terms answer. At 1225 the answer arrives and then the process crashes, its thread's stack spent; at 10000 it crashes before answering. Nothing in the bridge can catch this, and no test probes it, since it would take the test runner down with it.

The fix belongs to the core and is tracked in [umayl/isn](https://github.com/umayl/isn).

### IV.C. A read cannot be cancelled

The core has no way to stop a read early. A superseded read runs to its end, occupying the helper isolate or the worker, and a newer request waits for it; only its answer is dropped. Closing the core on the web terminates the worker and the read with it, but on the desktop even `close` leaves a running read to finish. The second half of the ROADMAP IV item "Views read off the interface thread and are cancelled by new input" needs a cancel hook in the core.

## V. Where it sits

| Repository | Holds | Relation |
| --- | --- | --- |
| [umayl/isn](https://github.com/umayl/isn) | The notation's specification, its Rust core with `isn json` and docs/json.md, and the roadmap. The README's [XI.C](https://github.com/umayl/isn#xic-the-workbench) describes the workbench. | The bridge depends on it at a pinned rev, and copies docs/json.md as its contract. |
| [umayl/visn](https://github.com/umayl/visn) | VISN: views written in ISN's own syntax, read into scenes a renderer draws without knowing ISN. | The bridge depends on it at a pinned rev. The workbench draws its Orbit scene. |
| [umayl/isn-workbench](https://github.com/umayl/isn-workbench) | This repository: the bridge, and the workbench as it is built. | |

## VI. License

MIT, in [LICENSE](LICENSE).
