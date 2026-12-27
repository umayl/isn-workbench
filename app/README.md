# ISN workbench

The browser opens the bundled **Falling ball** study. Scrub `t` from 0 to 3
seconds by dragging or tapping the slider, or tab to it and use:

- Arrow keys: 0.01 second.
- Page Up / Page Down: 0.3 second, one tenth of this study's extent.
- Home / End: the first or last coordinate.

The workbench defaults to its built-in dark theme. The instrument
fits the viewport without scrolling the page. On narrow screens the
notation opens from **Falling ball → ISN source** (or the current study name).
The editor numbers logical source lines; wrapped continuations are unnumbered.
Only overflowing regions scroll; wheel scrolling has no added animation
when the operating system requests reduced motion.
The coordinate follows the current reading; its size can be changed in
Settings.

The source pane requests `semantic_tokens` from the pinned core on its own
request line and applies them only to the matching draft. The standalone
notation editor accepts the same `CoreTokenSemantics` adapter and retains
lexical styling for uncovered text; the source pane leaves uncovered text in
its base notation style. Resolved streams use the existing name role whether
called or referenced. Dropped requests are ignored; transport
and response failures are reported through Flutter's error reporting. Token
modifiers are retained, but do not introduce new visual treatments.

With the canvas focused, use Space to play or pause, and `+`/`−` to zoom.
Playback waits for each reading; with reduced motion, **Step coordinate**
moves by 0.01 second instead. Right-click, long-press, or use the labelled
view menu to preview Orbit or Lanes. Selecting a view, or choosing **Use for
this study** from a preview, commits it without editing the model.

The bundled model passes its position explicitly. `t` is an ordinary ISN name,
not an implicit coordinate. A workbench query may explicitly use
`{coordinate}` to insert the exact coordinate key as an argument; the core's
read coordinate is still sent independently. Streams with inputs are read by
the study engine only when a query for them is configured. User-authored
sources and queries are not otherwise rewritten.
Site-generated Lanes and Orbit looks use the snapshot's complete reading query,
including any fixed inputs or anchor, rather than guessing its arguments.
History replay takes the selected stream's explicit query and retains it
separately from the read coordinate.

## Run in Chrome

From the repository root, using Flutter 3.47.8, Chrome, and stable Rust with
`wasm32-unknown-unknown` installed (PowerShell):

```powershell
rustup target add wasm32-unknown-unknown
Push-Location packages\isn_core
dart run tool\build_bridge.dart web
Pop-Location
Copy-Item packages\isn_core\build\isn_bridge.wasm app\web\isn_bridge.wasm -Force
Set-Location app
flutter pub get
flutter run -d chrome --no-web-resources-cdn
```

The build script respects `CARGO_TARGET_DIR`. The staged wasm is ignored by
Git; restage it after rebuilding the bridge. From `app`, run `flutter analyze`
and `flutter build web --no-web-resources-cdn`. Serve `build\web` over HTTP,
including its `isn_bridge.wasm` next to `index.html`.
For a deployment at `/workbench/`, build with `--base-href /workbench/`
and serve the module from `/workbench/isn_bridge.wasm`.

## Build into the website

With the website built (`npm run build` in `isn-website`), from `app`:

```powershell
node tool\build_site_bundle.mjs --out build\site
node tool\preview_site.mjs build\site
node tool\load_report.mjs build\site
```

`build_site_bundle.mjs` builds the bridge and the release web app with
base href `/workbench/`, then copies the site's `dist` to `build\site`
and the app into `build\site\workbench\`. Without `--out` it writes into
the site's `dist` itself (`--dist` or `ISN_SITE_DIST` locate it). It
adds preload links for everything the first reading waits for, merges
a `/workbench/*` block into `_headers` (its own CSP, which allows wasm
compilation and the core's `blob:` worker, and `Cache-Control:
max-age=0, must-revalidate`, because Flutter's file names are not
hashed), and drops any `/workbench` redirect from `_redirects`. It
deploys nothing. `--skip-build` reuses `build\web`.

`preview_site.mjs` serves the result at http://127.0.0.1:8790/ with
the Cloudflare static-assets rules: `_redirects`, `_headers`,
trailing slashes, `404.html`, and compression. `load_report.mjs`
loads `/workbench/` from a cold cache on emulated fast 4G (also with
a 4x slower CPU) and slow 4G, reports bytes, first frame and the
first exact reading, and opens a §79 link to a fixture snapshot. It
uses `playwright-core` from `isn-website` and Edge or Chrome. It
exits non-zero over 3 s on fast 4G or on any console error or CSP
violation.

For `flutter test`, first run `dart run tool\build_bridge.dart native` from
`packages\isn_core`. The scrub test uses the actual native bridge.
CI builds the bridges and runs app analysis, widget tests, browser journeys,
viewport checks, and the site handoff on Linux against the pinned revisions;
this does not test uncommitted ISN changes.
The view registry uses the bridge's pinned VISN revision. Set
`VISN_CHECKOUT` to a VISN checkout to verify the registry fixtures against that
revision's Git objects; CI performs this check.
With a web build served on port 8483 and a test Chrome instance listening
for debugging on port 9340, run `node test\contracts\browser_journey.mjs`
to exercise the live editor, Undo, trail return, branching, and view switch.
Add `--site` to check the pinned site example and both return paths, or
`--viewports` to check that the scrubber fits without page scrolling at
four viewport sizes. Use `--settings` to check the Settings shortcut,
button and touch controls, including narrow-screen scrolling. For a staged
build, set `WORKBENCH_URL` to its
server URL and `WORKBENCH_BUILD` to its output folder.

## Export built-in tokens for the site

From `app`, run `dart run tool\export_theme_tokens.dart tokens.json`. The
export reads `assets\theme\b-light.json` and `assets\theme\b-dark.json`;
both remain the workbench's source of truth. It writes UTF-8 JSON with
`version: 1` and `schemes.light` and `schemes.dark`. Each scheme contains
`surface`, `ink`, `meaning`, `hairline` (CSS pixels), `notationFace`, and
`motion` (durations in milliseconds). Colour aliases such as `@ink.3`
refer to roles in the same scheme; hex colours are RGB or RGBA.

The website build maps those roles to its own CSS. The export does not
include workbench UI or display fonts, density, or community themes. It
does not write a browser preference or link the two surfaces.

## What is being read

The source in [`falling_ball.dart`](lib/canvas/falling_ball.dart) uses a
bounded, recursive bounce and an independently scoped `seen` stream.
The bundled Orbit view authors its radius, track offset and angular range
explicitly. Flutter fits the path returned by VISN; it does not compute
the orbit. A separate worker samples the floor and both tracks at
0.05-second intervals for drawing. The scrubber queries the actual
selected coordinate at 0.01-second resolution, not the path samples.
The initial exact height is `0.30625` at `2.25` seconds.

While a scrub read is pending, the last completed reading remains in
place without a progress message. The editor preserves the draft's exact
source text. Until a broken draft recovers, the last valid revision stays
on the canvas, and the editor links to its errors.

The trail keeps model edits and observations across reloads in this
browser. Undo appends a reversing edit; trail return restores a node
without erasing later choices. Opening a pinned site example starts a
fresh trail. The full trail view, editor, repository intake, solvers,
and Settings are not yet connected. See [the contract](WORKBENCH-CONTRACT.md)
for the site handoff, ownership, and acceptance journey.

The Share menu is available from the trail context menu, Study menu, action
search, or Alt+Shift+S. Moment links contain only the displayed moment;
full-trail links retain branches, the active coordinate, bindings and pinned
import contents. Links are compressed into the URL fragment; links over
8 KiB are rejected with an instruction to save a file instead. System share
is offered on supporting browsers. Save program keeps the exact draft; a
trail or link contains only published revisions and the menu warns when a
draft is excluded.

Save trail writes a `.trail.isn` file with the trail, version directory and
pinned definition versions, plus readable workbench metadata for exact
restoration. Open trail validates the file before creating a separate study.
Stored definitions can be edited; references are restored to their original
names. Edits to pinned imports, bindings or overlapping provenance are
rejected rather than silently changing the recorded context. An unused
stored version is reported with its line number and is not retained. The
source header's Edit as ISN opens a separate ordinary program; Back to trail
re-parses its current draft and leaves it intact on error. Browser history and
desktop application storage remember an opened trail for reload.

Directory entries can select an existing version when its dependencies match
the versions live at that step, or omit an independent source definition;
inconsistent selections are rejected. A key with no stored version is
reported as a gap. Adding or reordering directory keys and edits to trail
structure are reported rather than imported. Coordinates that depend on model
definitions cannot yet be exported as a trail file. Reading and image
saves are not available from Share yet. Browser and visual acceptance
remain unverified.
