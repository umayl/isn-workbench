# ISN workbench

The browser opens the bundled **Falling ball** study. Scrub `t` from 0 to 5
seconds by dragging or tapping the slider, or tab to it and use:

- Arrow keys: 0.01 second.
- Page Up / Page Down: 0.5 second, one tenth of this study's extent.
- Home / End: the first or last coordinate.

The workbench defaults to its built-in dark theme. The instrument
fits the viewport without scrolling the page. On narrow screens the
notation moves below it, or opens from **ISN source** on short screens.
Only overflowing regions scroll; wheel scrolling has no added animation
when the operating system requests reduced motion.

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

For `flutter test`, first run `dart run tool\build_bridge.dart native` from
`packages\isn_core`. The scrub test uses the actual native bridge.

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

[`falling-ball.isn`](assets/studies/falling-ball.isn) uses the published
[VISN example's](https://github.com/umayl/visn/blob/7b0df5fb556cf39f634d606e55d32c19b9f7f4fb/docs/scene.md#i-a-first-scene)
`height(t) = 10 − t` on the closed interval `[0, 5]`. The study includes the
upstream Orbit view formula and explicitly binds its two inputs: `r = 10`, the
maximum height on that interval, and `turn ≈ 2π / 5`, one revolution across the
five-second extent. The source literally defines `turn: 2·π/5` using
its own explicitly approximate decimal binding for `π`. The scrubber's
0.01-second steps are input resolution, not samples or precomputed frames.

For each selected coordinate, a Web Worker calls the actual Rust wasm
module: `IsnCore.scene` queries `orbit(height)` for the coordinate and dot,
and `IsnCore.respond` reads `height` at the same `t`. Flutter draws the
returned x/y on equal scales, positive y upwards. The camera fits the
proven extent `±(r + max(height)) = ±20` on both axes plus the size of the
dot; the grid interval is `r`. Approximate readouts are formatted to two
decimal places without rounding the coordinates sent to the renderer.
The dot's screen size is presentation only: the view does not write a
`size`. While a new reading is outstanding, the display holds the last
returned coordinate, readouts and dot together. Only the newest answer
replaces them, without a progress message. An error replaces the plot with
a retry. This slice does not sample or draw the orbit path.

This slice does not include a trail, autoplay, editing, importing studies,
stream spread, persistence, or app settings. It does not decide whether
scrubbing should create a trail entry.
