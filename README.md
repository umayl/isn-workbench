**Author:** Oladapo Oyelaja  
**Date:** 26 December 2026

# ISN workbench

The workbench is a surface for studying ISN programs: edit the text, scrub along the axis to watch readings change, see which line supplied each value, and step through the trail of choices that led to the current moment. It draws everything as a VISN view, which is itself an ISN stream, so the reader remains the authority on what is shown. The workbench adds no meaning: its trail, editor, inspector and canvas are conduits for readings and choices. It is built from the [ISN core](https://github.com/umayl/isn) and [VISN](https://github.com/umayl/visn) outward, one piece at a time, along [ROADMAP IV](https://github.com/umayl/isn/blob/main/ROADMAP.md#iv-workbench). Its planned home is [isn-lang.org/workbench](https://isn-lang.org/workbench).

The Flutter app is live in Chrome: open the bundled falling-ball study, edit its notation, scrub its time axis with a slider, switch views, and step backward and forward through your session's trail of choices. The app composes the study engine, editor, trail, intake service and canvas into one shell. Each surface is a package, communicating through a stable contract.

## What the user does

**Editor.** Write ISN notation. The editor shows the program in both ASCII and Unicode, with diagnostics from `isn check` underlined at their source. Quick fixes rename, merge, delete or add lines. Undo and Redo work per-keystroke. The editor is live: each pause triggers a `isn json` read, and the reading appears instantly on the canvas.

**Timeline.** Scrub *t* from 0 to 3 seconds (or the study's range) by dragging a slider, using arrow keys (0.01 s), page up/down (0.3 s), or Home/End. The timeline shows the axis as a bar, with scopes rendered by the same rules ISN uses to settle precedence: width for spans, marks for points, hatching for gaps. The scrubber shows the current coordinate and plays at the study's natural rate, or steps by 0.01 s when motion is reduced.

**Inspector.** Click a value on the canvas to see the line that won it. The winning line is highlighted in the editor and linked to the entry that wrote it. Hover over a line to see which keys on the canvas come from it.

**Free inputs.** The program's free names—`gap`, `r`, `turn`, `mint`, `red`—are listed with their current readings. Click to edit, or leave as symbols. Bindings live in the trail, so changing one starts a new branch.

**Canvas.** Watch the VISN view redraw at every coordinate. With the canvas focused, Space plays or pauses, `+` and `−` zoom, and right-click opens the view menu. The view menu shows Lanes and Orbit; click **Use for this study** to commit the view choice to the trail. Views come from the program or from copies stored in the session.

**Trail.** A tree of every choice: edits, view switches, solver applications, and coordinate jumps. Click to visit any node and see what the program and reading were at that moment. Undo reverts to a node and appends a reverting edit to the trail, keeping both branches. The trail persists to the browser's local storage and can be exported.

**Settings.** The workbench comes in light and dark themes. Settings control layout (compact or wide), motion (play smoothly or step), font size and keyboard bindings. The theme is a bundle of colours and tokens that the program's view does not control.

## Architecture

The workbench is [Flutter](https://flutter.dev) on the web, connecting to the ISN and VISN cores through a bridge. The bridge is Rust code that compiles to WebAssembly (`wasm32-unknown-unknown`). One web worker runs the core; Flutter on the main thread calls it without generated glue, using `dart:js_interop`. On the desktop, the bridge is a native library compiled to the target OS, called through `dart:ffi`.

The app talks to the bridge through one stable interface, `IsnCore`, defined in [packages/isn_core](packages/isn_core/lib/isn_core.dart). The same interface works on desktop and web; the transport changes, but the boundary does not. The bridge reads a request and writes a response as JSON, following the contracts in [docs/json.md](https://github.com/umayl/isn/blob/main/docs/json.md) (ISN) and [docs/scene.md](https://github.com/umayl/visn/blob/main/docs/scene.md) (VISN). Every read runs on the helper isolate (desktop) or worker (web), so the UI stays responsive.

| Layer | Holds | Language |
| --- | --- | --- |
| Shell, canvas, editor, trail, intake, preferences | The app's surfaces, the session state machine, and the routing between them. | Flutter/Dart |
| Integration | The contract: `WorkbenchSession`, each surface's public API, and shared types like `ReadFrame`. | Dart |
| Study engine | Model source, model revisions, reads, and the VISN frame. Maps ISN diagnostics to editor ranges. | Dart |
| Core bridge | ISN readings and VISN scenes over a C ABI, to WebAssembly or native. | Rust |

Each surface owns its package, its test directory, and its interface to integration. See [app/WORKBENCH-CONTRACT.md](app/WORKBENCH-CONTRACT.md) for the full contract.

## Building and running

You need Flutter 3.47.8 or later, stable Rust with the `wasm32-unknown-unknown` target, and Chrome.

**Build the bridge for the web:**

```sh
cd packages/isn_core
dart run tool/build_bridge.dart web
# Output: build/isn_bridge.wasm
cp build/isn_bridge.wasm ../app/web/
cd ../app
flutter pub get
```

**Run in Chrome:**

```sh
flutter run -d chrome --no-web-resources-cdn
```

**Build for deployment:**

```sh
flutter build web --no-web-resources-cdn --base-href /workbench/
# Output: build/web/
# Serve with the module at /workbench/isn_bridge.wasm next to index.html
```

**Build the bridge for the desktop:**

```sh
cd packages/isn_core
dart run tool/build_bridge.dart native
# Output: build/isn_bridge.dll (Windows), libisn_bridge.so (Linux), libisn_bridge.dylib (macOS)
cd ../app
flutter run
```

## Testing

Run the Dart analyzer and all tests:

```sh
dart analyze --fatal-infos
dart run tool/build_bridge.dart native
dart test -p vm
```

Run the web tests (needs a web server on port 8483 and Chrome listening on port 9340):

```sh
dart run tool/build_bridge.dart web
dart run tool/serve_web.dart
# In another terminal:
node test/contracts/browser_journey.mjs
# Or with extra checks:
node test/contracts/browser_journey.mjs --site --viewports
```

The browser journey test exercises the live editor, Undo and Redo, trail return and branching, view switching, and import of Orbit bindings. It checks that the scrubber fits without scrolling at four viewport sizes.

## What is merged on main

The app opens a bundled **falling ball** study: a stream with velocity, gravity and impact. It reads from the ISN core, draws the VISN Orbit view, and scrubs the axis.

**Merged:**
- Editor: live notation editing with diagnostics and quick fixes; Undo/Redo per keystroke.
- Timeline: scrubber with keyboard and mouse control; reduced-motion support.
- Trail: graph of choices with visit, branch and return; local storage persistence.
- Intake: preview and import of libraries, data, themes and Orbit binding offers without modifying live state.
- Settings: layout, motion and motion-reduction preferences; light and dark themes; keyboard bindings.
- Canvas: draws the VISN Orbit view; on-canvas diagnostics and value inspection by clicking.
- Study engine: incremental reads through the core; memoised readings; model revisions and provenance.
- Playback: plays the axis at the study's natural rate, or steps on reduced-motion displays.

**Planned:**
- Views: Lanes view, and user-authored views from the program.
- Solver integration: apply ISN solvers and step through their solutions.
- Editing through the canvas: drag a mark and flow edits back to the notation.

## Conclusion

The workbench is a surface for the ISN core and VISN views. Because views are ordinary ISN, the same program can be edited, stepped, reasoned over and drawn in multiple ways without leaving the workbench. Everything visible comes from a reading and a line of source, so a user can click to find where a value came from.

## Acknowledgements

The design of a trail as a persistent append with return, without truncation, comes from time-travel debugging in Elm and Debugger. The contract between packages follows the pattern of a renderer's independence from geometry and physics engines. The idea of views as ISN streams came from reactive systems and temporal reactive programming.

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

The Flutter app is built from packages in `app/lib/`, each handling one surface of the workbench:

| Package | Holds |
| --- | --- |
| `study/` | The study engine: reads from ISN and VISN, maps diagnostics and readings, and holds the model at the scrubbed coordinate. |
| `editor/` | The source editor: renders the ISN text, emits edits with source ranges for validation and reading, and displays diagnostics and quick fixes. |
| `trail/` | The session trail: a graph of every choice made, with a store that persists appends atomically, and a UI that walks back and forth. |
| `intake/` | Intake service: previews views, libraries, themes and data before import, and resolves remote sources without modifying live state. |
| `shell/` | The main shell: composes one `WorkbenchSession`, routes commands from each package, owns the viewport and canvas layout. |
| `preferences/` | Preferences store: holds user settings, theme tokens, and keyboard shortcuts. |
| `canvas/` | The drawing canvas: renders VISN scenes from the study engine without knowing ISN or VISN. |
| `contracts/` | Integration seams: shared types and the boundary between packages. |

Each package owns its test directory and publishes a stable interface. See [app/WORKBENCH-CONTRACT.md](app/WORKBENCH-CONTRACT.md) for the full seam between packages.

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
