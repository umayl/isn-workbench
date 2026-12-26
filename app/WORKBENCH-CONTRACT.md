# ISN workbench package contract

Integration owns this contract and `lib/contracts/workbench.dart`. These are
the seams between packages; do not duplicate their types or build separate
shells. Changes to shared files go through their owner. Decisions below
follow design record §§60–78 and the UX canon; §77 replaces §76 D.

| Work package and owner | Exclusive files in this repository | Boundary |
| --- | --- | --- |
| Shell, canvas, integration (retained) | `app/lib/main.dart`, `app/lib/shell/`, `app/lib/canvas/`, `app/lib/contracts/`, `app/lib/region_scroll.dart`, `app/web/`, `app/pubspec.*`, `app/test/contracts/`, `app/WORKBENCH-CONTRACT.md`, `app/README.md` | Composes one `WorkbenchSession`, owns command routing, the viewport, and VISN presentation. |
| Study and live runtime | `app/lib/study.dart`, `app/lib/study/`, `app/assets/studies/`, `app/test/study/`, `native/isn_bridge/`, `packages/isn_core/` | Implements `StudyEngine`, maps ISN/VISN diagnostics, reads, and provenance. |
| Editor | `app/lib/editor/`, `app/test/editor/` | Renders `Draft`, emits `EditSource`; maps picks and diagnostics via `SourceRange`. |
| Trail | `app/lib/trail/`, `app/test/trail/` | Implements `TrailStore`, renders `TrailGraph`, emits `ReturnToTrail`, and does not run ISN. |
| Intake and solvers | `app/lib/intake/`, `app/test/intake/` | Implements `IntakeService`; returns typed preview data, not commits or a new shell. |
| Preferences, theme, keyboard | `app/lib/preferences/`, `app/lib/orbit_theme.dart`, `app/assets/theme/`, `app/assets/fonts/`, `app/tool/export_theme_tokens.dart`, `app/test/preferences/` | Implements `PreferencesStore` and Settings; owns role tokens and shortcut configuration. |

Put package-specific tests in the owned test directory. Dependency or asset
registration requests go to integration. No builder edits `main.dart` or the
shared test separately.

## State, actions, and publication

- `ModelRevision` is immutable source, model inputs, and model imports. Its
  ID is monotonically allocated within a study, even on a branch. A trail
  node holds a `TrailContext` that also captures view, accepted view
  bindings, and coordinate. A cursor identifies the state returned to;
  it is not the newest revision ID. Collections crossing a port are read-only.
- `Draft.source` is exact user text, including whitespace and line endings.
  `EditSource` begins a new draft generation; editor and validation results
  are stamped with that generation. After the editor pause, errors are
  underlined at their exact spans and a single line links to the issue.
  The invalid draft is not a model revision. On validation and successful
  matching read, publish the new revision and frame together at the selected
  coordinate, and append one model edit for the accepted batch. Discard
  responses for superseded work, including after a return.
- `selected` is the requested coordinate. The complete `ReadFrame` says
  which coordinate, model, and view it actually describes. `ScrubTo` is
  latest-wins, with no pending text, no layout shift, and no frame clearing.
  Keep the last completed frame until replacement; announce the final
  coordinate on release, not intermediate pending values. Moving the
  playhead, camera, focus, or preview is not itself a trail append.
  `InspectReading` explicitly records an observation. A real gap is a
  reading, not a validation failure.
- Provenance ranges are half-open UTF-16 offsets into a named, immutable
  document with its recorded revision; the runtime converts ISN's byte
  spans at its boundary. The model source document ID is
  `${model.study}:${model.id}` and its offsets refer to the verbatim model
  text, not the combined evaluation program. An imported file's document
  ID is `importDocumentOf(source)`: `github:owner/repo/path@sha` or
  `local:name#contentId`, in every package. Mark and channel sources are
  not the same as transitive dependencies. `null` dependencies mean unknown,
  not “all marks”. Only marks with known intersections with
  `DraftCheck.affected` go stale. Do not darken the whole surface. Never
  fabricate a range. `StudyDiagnostic.fixes` holds only the core's proved
  rewrites (empty when none); a hint has one only when the rewrite changes
  no reading, and the editor applies it as an ordinary edit.
- `ViewState.spread` is VISN's scene `spread` object (e.g.
  `{stream: f, index: row}`), passed through to the scene request so a view
  such as Lanes draws every stream; `null` draws only `query`.
- Keep the core's presentation of numbers and expressions; presentation
  may map the pinned core's ASCII operators to README notation and round
  an approximate display. This is never applied to source, underlying
  values, or exact coordinate keys.

## Trail and Undo

Trails for explicit-coordinate semantics use a fresh platform storage
namespace and format version 2. They never read, rewrite, or remove data in
the previous trail namespace. The exact coordinate key, authored model and
view queries, inputs, and view bindings are stored verbatim; the numeric
coordinate is only a projection. An injected storage implementation must
likewise be dedicated to this namespace.
Baseline matching compares the root's exact coordinate key, not its display
or numeric projection. A site study's identity includes that same exact key,
so reopening the same link resumes its trail without conflating coordinates.

`TrailStore` persists an append and its resulting cursor atomically.
Returning persists only the cursor and restores the selected node's
source, inputs, view, and coordinate; it appends nothing and never
truncates descendants. The next decision has the returned-to node as its
parent. Keep both children. A delayed single-tap preview must not reclaim
focus or override a newer trail tap, keyboard navigation, return, cursor
change or focus target.

Model edits (including applied solvers) are distinct from ◇ observations
such as an accepted view, an explicit probe, or an inspected empty
reading. Hover preview and cancellation are not decisions. `UndoModelEdit`
looks back on the cursor's ancestry for the latest unreverted model edit,
ignoring observations and reverting nodes as targets. Append a **new**
reverting model revision and node, linked to the edit it reverts, keeping
the current observation context. Do not move the cursor to an earlier
node as a substitute for Undo. Native editor text undo is separate.

## Views and inputs

`PreviewView` changes the drawing only; cancel restores, and selecting
via `ChooseView` appends one observation, with the same view label across
surfaces. The engine computes the VISN frame; the canvas never changes
model readings or invents coordinates. Absent mark channels stay absent.
Axis bounds, singleton stops, and playback rates use proven or explicitly
selected values, never inferred defaults. Reduced motion uses a discrete
**Step coordinate** command.

An authored Orbit binding in the loaded source stands as written. An
inferred one is an `OrbitOffer`: show exact expressions, rationale and
evidence and leave it unapplied. Only `AcceptOrbitBindings` against a
still-current offer for the same model revision and view may adopt it.
Declining or returning does not silently accept anything. No hidden fit
constants or redraw with secretly tuned values.

## Intake and preferences

Choose one of `view`, `library`, `theme`, and `data` explicitly. Preview
names the destination, content, and origin before apply. Remote items
resolve and pin owner/repository/path/commit; local imports keep an exact
read-only copy. Neither input kind can alter live state before apply.
Pin views as observations and model inputs as model edits. Themes go to
preferences, never to the study. A solver preview includes source and
readings before/after on the same coordinate; never invent a step width.
Reject an apply if its base revision is stale.

Intake previews; the session applies. `ApplyImport` pins a `view` artifact
as a chosen view (one observation) and a `library`/`data` artifact as one
model edit that appends it, or replaces the same repository path at
another commit; a theme preview has no `base` and is not dispatched.
`ImportPreview.target` carries the request's target range. A
`SolveRequest` names its solver `stream` (`null`: the stream matching the
call's callee) and explicit named `arguments` (input name to expression;
nothing is filled that the user did not write). `ApplySolver` publishes the
preview's `proposedSource` with the imports its `after` frame read, as one
model edit; previews with error `diagnostics` are not applied. When a view
is previewed the session asks `IntakeService.offerOrbit` for the Orbit
offer for that view and revision, and shows it unapplied.

The workbench defaults dark; the site defaults light. The canonical
built-ins are `assets/theme/b-light.json` and `b-dark.json`. The §78
export (`dart run tool/export_theme_tokens.dart tokens.json`) puts v1
shared tokens under `schemes.light` and `schemes.dark`. The site maps
roles explicitly. Only semantic roles, hairline, notation face and motion
are shared, not density or the workbench skin. Linking is a later,
explicit built-in-only opt-in on the same origin and browser, applied
on navigation. Opening either surface never writes its default as the
shared choice. Imported and custom themes never affect the site.

## Acceptance journey

Every package uses the same integration journey in `test/contracts/`:
open → edit → invalid draft → recover → scrub → Undo → return → branch.
It must assert the real engine's readings as well as revision, node, and
cursor identities. Include an observation before Undo to distinguish
its target from the latest node; assert that the previous branch remains
reachable. Invalid input may add diagnostics but must not append a node
or replace the frame. The test reads source verbatim and exercises the
public session seam, not private widget state or mocked coordinates.
Run it from `app` with `flutter test test/contracts` after building the
native bridge. A package is not accepted against a separate demo shell.

The browser counterpart, `app/test/contracts/browser_journey.mjs`, drives
the public editor, scrubber, Study menu and trail in an isolated Chrome
context against the served web build. For local runs, set `WORKBENCH_URL`
and `WORKBENCH_CDP` if not using localhost ports 8483 and 9340.
The journey locates both Flutter semantic nodes and labelled native inputs
inside shadow roots: text-field accessible names can live on the native
textarea rather than its Flutter wrapper. Editing waits for the named source
editor's focus, full selection and exact replacement value, not elapsed
animation time. Run the locator regressions with
`node --test test/contracts/browser_semantics_test.mjs` from `app`.
On failure, the journey records the attempted inputs, trusted DOM events,
focus and blur timeline, actual hit targets and ancestor styles, device
metadata and uncaught runtime exceptions. Pointer and focus events and hit
targets include their DOM ancestor chain to help identify overlay owners.
Set `WORKBENCH_DIAGNOSTICS` for
JSON evidence, the browser accessibility tree and a failure screenshot, and
`WORKBENCH_SCREENSHOTS` for normal journey snapshots. CI uploads failure
evidence as `browser-failure-evidence`; evidence
capture never replaces or suppresses the failing assertion. A semantic label
and visible rectangle alone do not establish that a physical click reaches
the editor, nor that another platform's successful run reproduces CI.

## UI and UX review

CI gates the automated checks, not the manual review below. Passing tests
are evidence of the asserted behavior, not proof of visual quality,
usability, reference parity, or user approval. For each visible or
interaction change:

1. Run the affected widget tests and browser journey; run its `--viewports`
   check when layout can change.
2. Compare the live change with the previous version and applicable original
   references at matching viewport sizes and states, including motion where
   relevant. Record the audience, task, intended reading order, and evidence
   for each distinct visual or interaction decision; distinguish requirements
   from hypotheses. If a reference or comparable state is unavailable, mark
   the comparison unverified instead of inferring parity.
3. Exercise keyboard and pointer or touch, narrow and wide layouts, enlarged
   text, reduced motion, and the relevant loading, empty, error, and recovery
   states. Verify the actual task and any information or choices it must retain.
4. Record the reviewer, date, builds and states compared, reference sources,
   observations, failed predictions, defects and their disposition, and what
   was not tested. Retain supporting evidence with the review. Unresolved
   issues or missing evidence must remain explicit rather than being reported
   as approval. Screenshots alone are not evidence of user approval.

## Site handoff (§79)

The site uses an ordinary, same-tab `<a href>` to `/workbench/`, with
URL-encoded query fields:

- `snapshot`: `/examples/snapshots/<40-character commit SHA>/<path>.json`.
- `t`: the exact coordinate expression, not a rounded number.
- `view`: the identifier of an authored view in the snapshot.
- `bindings`: an optional JSON object mapping names to exact ISN
  expressions. Omitted names remain unbound.
- `return`: the same-origin path and fragment of the source example.

The v1 snapshot contains `version`, `revision`, `path`, `title`, verbatim
`source`, `readingQuery`, and `views` (objects with `id`, `label`, `source`,
and `query`). Workbench opens a fresh study at `t` without changing the
snapshot, and never writes back to the site. The link does not carry
arbitrary source or invoke a third-party URL.

“Return to example” uses `history.back()` when the browser exposes a
matching preceding entry for the page. Otherwise it navigates
to the supplied anchor with `t` in its URL. The site owns exact coordinate
restoration on `pageshow` and when loading that fallback URL.
Flutter does not add an internal browser-history entry for this screen;
ordinary browser Back leaves the workbench.
