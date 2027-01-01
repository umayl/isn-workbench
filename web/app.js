import { loadReader, Workspace } from "/runtime/core.js";
import { applyUI, readCamera, readDomain, readLayout, writeLayout, projectPoint } from "/runtime/adapter.js";

const $ = (id) => document.getElementById(id);
const paths = ["model.isn", "canvas.visn", "orbit.visn", "shell.visn", "prefs.isn", "surface.isn"];
const libraryPaths = ["theme.isn", "layout.isn", "components.isn", "camera.isn", "primitives.visn"];
const builtInViews = ["canvas.visn", "orbit.visn"];
let viewPaths = [...builtInViews];
const initialAt = 0.5;
const svgNS = "http://www.w3.org/2000/svg";
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
let workspace, selected = null, defaultSelection = null, activeView = builtInViews[0], at = initialAt, current, timer, playing = false, previousFrame, drag, editingPath, animation;
let camera = null;
let domain = null;
let splitDrag = null;
const registeredViews = new Map();
let trace = [], traceRevision = 0;
const choiceDetails = new WeakMap();
const originals = new Map();

function node(tag, attrs = {}) {
  const element = document.createElementNS(svgNS, tag);
  for (const [key, value] of Object.entries(attrs)) element.setAttribute(key, value);
  return element;
}

function number(field, fallback = 0) {
  return field?.kind === "number" && Number.isFinite(field.value.float) ? field.value.float : fallback;
}

function color(fill) {
  if (fill?.kind !== "rgb") return "currentColor";
  return `rgb(${[fill.r, fill.g, fill.b].map((c) => Math.round(c.float * 255)).join(" ")})`;
}

function format(value) {
  return Number(value.toPrecision(12)).toString();
}

function displayScene(result) {
  const scene = result.scene;
  const svg = $("scene");
  svg.replaceChildren();
  if (!camera) return;
  const project = (x, y) => projectPoint(camera, x, y, 640, 420);
  const origin = project(0, 0), unit = project(0, 1);
  if (!origin || !unit) return;
  const scale = Math.abs(origin.y - unit.y);
  if (trace.length > 1) {
    let d = "", pen = false;
    for (const point of trace) {
      if (!point) { pen = false; continue; }
      const position = project(point.x, point.y);
      if (!position) { pen = false; continue; }
      d += `${pen ? "L" : "M"}${position.x} ${position.y} `;
      pen = true;
    }
    svg.append(node("path", { d, fill: "none", stroke: "currentColor", "stroke-width": "1.25", opacity: ".8", "pointer-events": "none" }));
  }
  let selectedVisible = false;
  for (const mark of scene?.marks || []) {
    if (!mark.drawn) continue;
    const position = project(number(mark.x), number(mark.y));
    const other = project(number(mark.x2), number(mark.y2));
    if (!position || !other) continue;
    const { x, y } = position;
    const size = Math.max(0.7, number(mark.size, mark.mark === "dot" ? 0.12 : 0.012) * scale);
    const ink = color(mark.fill);
    let shape;
    if (mark.mark === "dot") {
      shape = node("circle", { cx: x, cy: y, r: size / 2, fill: ink });
    } else if (mark.mark === "line") {
      shape = node("line", { x1: x, y1: y, x2: other.x, y2: other.y, stroke: ink, "stroke-width": size });
    } else if (mark.mark === "text" && mark.text?.kind === "text") {
      shape = node("text", { x, y, fill: ink, "font-size": size });
      shape.textContent = mark.text.value;
    } else continue;
    const group = node("g", { tabindex: "0", role: "button", "aria-label": `Inspect ${mark.member?.stream || mark.mark}` });
    group.style.cursor = "pointer";
    group.append(shape);
    if (mark.mark === "dot") group.append(node("circle", { cx: x, cy: y, r: Math.max(12, size / 2), fill: "transparent" }));
    if (mark.mark === "line") group.append(node("line", { x1: x, y1: y, x2: other.x, y2: other.y, stroke: "transparent", "stroke-width": Math.max(14, size) }));
    const inspect = (event) => {
      event.stopPropagation();
      selectMark(mark, result.spans);
    };
    group.addEventListener("pointerdown", (event) => event.stopPropagation());
    group.addEventListener("click", inspect);
    group.addEventListener("keydown", (event) => {
      if (event.key === "Enter" || event.key === " ") { event.preventDefault(); inspect(event); }
    });
    svg.append(group);
    if (selected === mark.member?.stream) { selectedVisible = true; showReading(mark); }
  }
  if (selected && !selectedVisible) $("result").textContent = "No reading at this coordinate";
}

function refreshTrace() {
  const revision = ++traceRevision;
  const points = [];
  let index = 0;
  const member = selected;
  const selectedMark = current?.scene?.marks?.find((mark) => mark.member?.stream === member);
  if (!domain || !member || selectedMark?.mark !== "dot" || !/^[A-Za-z][A-Za-z0-9_]*$/.test(member)) {
    trace = [];
    if (current) displayScene(current);
    return;
  }
  const sample = () => {
    if (revision !== traceRevision) return;
    if (current?.errors?.length) return;
    for (let count = 0; count < 4 && index <= 40; count++, index++) {
      const t = domain.min + (domain.max - domain.min) * index / 40;
      const source = workspace.layers.map((path) => path === "<coordinate>" ? `t: ${t}\n` : workspace.files.get(path)).join("\n");
      try {
        const scene = workspace.reader.scene({ source, query: `${member}()`, at: String(t) });
        const mark = scene.marks?.find((item) => item.drawn);
        points.push(mark && mark.x?.kind === "number" && mark.y?.kind === "number" ? { x: number(mark.x), y: number(mark.y) } : null);
      } catch { points.push(null); }
    }
    if (index <= 40) requestAnimationFrame(sample);
    else {
      trace = points;
      if (current) displayScene(current);
    }
  };
  requestAnimationFrame(sample);
}

function darkTheme() {
  return document.documentElement.dataset.theme ? document.documentElement.dataset.theme === "dark" : matchMedia("(prefers-color-scheme: dark)").matches;
}

function showReading(mark) {
  const value = mark.y?.kind === "number" ? mark.y.value : null;
  $("result").textContent = value ? `y = ${value.display}${value.exact ? " · exact" : " · approximate"}` : "";
}

function selectMark(mark, spans) {
  if (current?.stale) return;
  flushEdit();
  const from = mark.y?.from || mark.from;
  const place = from && (workspace.locateSpan ? workspace.locateSpan(from, spans) : workspace.locate(from.line, spans));
  selected = mark.member?.stream || mark.mark;
  $("selection").textContent = selected;
  showReading(mark);
  rememberCoordinate(`Selected ${selected}`);
  refreshTrace();
  if (place && workspace.files.has(place.path)) {
    showFile(place.path);
    const lines = $("editor").value.split("\n");
    const start = lines.slice(0, place.line - 1).reduce((n, line) => n + line.length + 1, 0);
    $("editor").focus();
    $("editor").setSelectionRange(start, start + (lines[place.line - 1] || "").length);
    $("location").textContent = `${place.path} · line ${place.line}`;
  }
}

function render() {
  try {
    workspace.files.set("<coordinate>", `t: ${at}\n`);
    const nextDomain = readDomain(workspace.read("domain()", at));
    const domainChanged = !nextDomain.errors.length && !nextDomain.stale &&
      (!domain || domain.min !== nextDomain.min || domain.max !== nextDomain.max);
    if (!nextDomain.errors.length && !nextDomain.stale) domain = nextDomain;
    if (domain) {
      at = Math.max(domain.min, Math.min(domain.max, at));
      $("coordinate").min = domain.min;
      $("coordinate").max = domain.max;
      $("coordinate").value = String(at);
      workspace.files.set("<coordinate>", `t: ${at}\n`);
    }
    if (editingPath === "<coordinate>") $("editor").value = workspace.files.get(editingPath);
    current = workspace.renderView(activeView, at);
    const surface = workspace.read(darkTheme() ? "surface_dark()" : "surface_light()", at);
    const ui = applyUI(document.body, surface);
    const layout = readLayout(surface);
    const splitReady = ui.applied && !layout.errors.length && !layout.stale &&
      layout.sourcePosition !== null && layout.sourceWidth !== null;
    $("splitter").setAttribute("aria-disabled", String(!splitReady));
    if (splitReady) setSplitterValue(layout.sourceWidth, layout.sourcePosition);
    const nextCamera = readCamera(workspace.read("camera()", at));
    if (!nextCamera.errors.length && !nextCamera.stale) camera = nextCamera;
    if (editingPath === "<coordinate>") $("editor").readOnly = true;
    if (!defaultSelection && !current.errors.length) {
      defaultSelection = current.scene?.marks?.find((mark) => mark.drawn && mark.mark === "dot")?.member?.stream || null;
      selected = defaultSelection;
      $("selection").textContent = selected || "No mark selected";
    }
    displayScene(current);
    const sceneErrors = current.errors || [];
    const errors = [...sceneErrors, ...(ui.errors || []), ...nextCamera.errors, ...nextDomain.errors];
    if (ui.applied && !splitReady) errors.push({ message: "Source split requires source_position and source_width in layout settings." });
    $("status").classList.toggle("error", errors.length > 0);
    if (errors.length) {
      const message = [...new Set(errors.map((e) => e.message || String(e)))].join(" · ");
      const prefix = sceneErrors.length
        ? (current.stale ? `Showing last good scene at approximately ${format(current.sceneAt)}. ` : "Scene unavailable. ")
        : ((ui.stale || nextCamera.stale || nextDomain.stale || camera || domain) ? "Showing last good interface values where available. " : "Interface values unavailable. ");
      $("status").textContent = prefix + message;
    } else if (!current.scene?.marks?.some((mark) => mark.drawn)) {
      $("status").textContent = "No visible marks at this coordinate. Edit the view or choose another coordinate.";
    } else {
      const warnings = current.scene.diagnostics.filter((d) => d.severity === "warning");
      $("status").textContent = warnings.map((d) => d.message).join(" · ");
    }
    if (domainChanged) refreshTrace();
  } catch (error) {
    $("status").classList.add("error");
    $("status").textContent = `Could not read the scene: ${error.message}`;
  }
}

function setAt(value) {
  if (!Number.isFinite(value)) return;
  at = Number((domain ? Math.max(domain.min, Math.min(domain.max, value)) : value).toPrecision(12));
  $("coordinate").value = String(at);
  render();
}

function selectAvailableMark() {
  const marks = current?.scene?.marks || [];
  if (marks.some((mark) => mark.drawn && mark.member?.stream === selected)) return;
  selected = marks.find((mark) => mark.drawn)?.member?.stream || null;
  $("selection").textContent = selected || "No mark selected";
  $("result").textContent = "";
  if (current) displayScene(current);
}

function animateTo(target) {
  cancelAnimationFrame(animation);
  if (domain) target = Math.max(domain.min, Math.min(domain.max, target));
  if (reducedMotion.matches || Math.abs(target - at) < 0.001) { setAt(target); return; }
  const from = at;
  const started = performance.now();
  const frame = (time) => {
    const p = Math.min(1, (time - started) / 180);
    setAt(p === 1 ? target : Number((from + (target - from) * (1 - (1 - p) ** 3)).toFixed(4)));
    if (p < 1) animation = requestAnimationFrame(frame);
  };
  animation = requestAnimationFrame(frame);
}

function rememberCoordinate(label, coordinate = at) {
  workspace.push(coordinate, `selected: ${selected || "none"}`);
  choiceDetails.set(workspace.history[workspace.cursor - 1], { at: coordinate, selected, view: activeView, views: [...viewPaths], label });
  updateTrail();
}

function flushEdit() {
  clearTimeout(timer);
  timer = null;
  const path = editingPath;
  if (path === "<coordinate>") return;
  const text = $("editor").value;
  if (workspace.files.get(path) !== text) {
    workspace.write(path, text);
    updateTrail();
    refreshTrace();
  }
}

function updateTrail() {
  const nav = $("history");
  nav.replaceChildren();
  if (!workspace.history.length) {
    const empty = document.createElement("span");
    empty.className = "trail-empty";
    empty.textContent = "Your choices appear here.";
    nav.append(empty);
  }
  workspace.history.forEach((entry, index) => {
    const button = document.createElement("button");
    button.type = "button";
    const detail = choiceDetails.get(entry);
    button.textContent = detail?.label || (entry.type === "write" ? `Edited ${entry.path}` : `At ${entry.at}`);
    if (index + 1 === workspace.cursor) button.setAttribute("aria-current", "true");
    button.addEventListener("click", () => travel(index + 1));
    nav.append(button);
  });
  $("undo").disabled = workspace.cursor === 0;
  $("redo").disabled = workspace.cursor === workspace.history.length;
}

function travel(target) {
  stopPlayback();
  flushEdit();
  const undone = target === workspace.cursor - 1 ? choiceDetails.get(workspace.history[target]) : null;
  while (workspace.cursor > target && workspace.undo()) {}
  while (workspace.cursor < target && workspace.redo()) {}
  let coordinate = initialAt;
  selected = defaultSelection;
  viewPaths = [...builtInViews];
  activeView = builtInViews[0];
  for (const entry of workspace.history.slice(0, workspace.cursor)) {
    const detail = choiceDetails.get(entry);
    if (detail) { coordinate = detail.at; selected = detail.selected; activeView = detail.view; viewPaths = [...detail.views]; }
  }
  if (undone?.layoutResize) {
    coordinate = undone.at;
    selected = undone.selected;
    activeView = undone.view;
    viewPaths = [...undone.views];
  }
  updateViews();
  setView(activeView);
  $("selection").textContent = selected || "Select a mark to inspect its source";
  $("result").textContent = "";
  updateFiles();
  showFile(workspace.files.has(editingPath) ? editingPath : paths[0]);
  refreshTrace();
  animateTo(coordinate);
  updateTrail();
}

function showFile(path) {
  editingPath = path;
  $("files").value = path;
  $("editor").value = workspace.files.get(path);
  $("editor").readOnly = path === "<coordinate>";
  $("restore").disabled = !originals.has(path);
  $("open").disabled = path === "<coordinate>";
  $("hook-view").disabled = !path.endsWith(".visn") || viewPaths.includes(path);
  $("location").textContent = path === "<coordinate>" ? "Host-supplied coordinate input" : "Edits are in memory";
}

function setView(path) {
  activeView = path;
  const models = [...workspace.files.keys()].filter((name) => name.endsWith(".isn"));
  workspace.layers = [...models, "lib/primitives.visn", path, "<coordinate>"].filter((name, index, list) => list.indexOf(name) === index);
  $("view").value = path;
}

function updateViews() {
  for (const [path, unregister] of registeredViews) {
    if (!viewPaths.includes(path)) { unregister(); registeredViews.delete(path); }
  }
  for (const path of viewPaths) {
    if (!registeredViews.has(path)) registeredViews.set(path, workspace.registerView(path, { layer: path }));
  }
  const options = $("view");
  options.replaceChildren();
  for (const path of viewPaths) {
    const option = document.createElement("option");
    option.value = path;
    option.textContent = path === "canvas.visn" ? "Lanes" : path === "orbit.visn" ? "Orbit" : path;
    options.append(option);
  }
  options.value = activeView;
}

function updateFiles() {
  const options = $("files");
  options.replaceChildren();
  for (const path of workspace.files.keys()) {
    const option = document.createElement("option");
    option.value = path;
    option.textContent = path === "<coordinate>" ? "Coordinate input (host)" : path;
    options.append(option);
  }
}

function stopPlayback() {
  playing = false;
  previousFrame = undefined;
  $("play").innerHTML = "▷ <span>Play</span>";
  $("play").setAttribute("aria-label", "Play coordinate");
}

function setSplitterValue(width, position) {
  const splitter = $("splitter");
  const visible = Math.round($("source-panel").getBoundingClientRect().width * 100) / 100;
  const maximum = Math.max(splitLimit(), visible);
  splitter.setAttribute("aria-valuemax", String(maximum));
  splitter.setAttribute("aria-valuenow", String(visible));
  const authored = Math.abs(visible - width) < 0.01 ? "" : `, ${width} pixels authored`;
  splitter.setAttribute("aria-valuetext", `${visible} pixels displayed${authored}, source on the ${position}. Use left and right arrows to resize.`);
}

function splitLimit() {
  return Math.max(1, Math.min(10000, Math.floor(document.querySelector("main").clientWidth - 176)));
}

function currentSplit() {
  const response = workspace.read("layout_settings()", at);
  const layout = readLayout(response);
  if (response.errors.length || layout.errors.length || layout.stale ||
      layout.sourceWidth === null || layout.sourcePosition === null ||
      $("splitter").getAttribute("aria-disabled") === "true") return null;
  return layout;
}

function resizeError(message) {
  $("status").classList.add("error");
  $("status").textContent = `Could not resize source: ${message}`;
}

function syncPreferencesEditor() {
  if (editingPath !== "prefs.isn") return;
  const editor = $("editor"), text = workspace.files.get("prefs.isn");
  if (editor.value === text) return;
  const start = editor.selectionStart, end = editor.selectionEnd, direction = editor.selectionDirection;
  editor.value = text;
  editor.setSelectionRange(Math.min(start, text.length), Math.min(end, text.length), direction);
}

function commitSourceWidth(width) {
  const layout = currentSplit();
  if (!layout) { render(); resizeError("repair the authored layout before resizing."); return; }
  const result = writeLayout(workspace, {
    path: "prefs.isn", query: "layout_settings()", patch: { source_width: width }, at,
  });
  if (result.errors.length) {
    render();
    resizeError(result.errors.map((error) => error.message).join(" · "));
    return;
  }
  if (result.changed) {
    choiceDetails.set(workspace.history[workspace.cursor - 1], {
      at, selected, view: activeView, views: [...viewPaths], layoutResize: true,
      label: `Source width: ${width}px`,
    });
    syncPreferencesEditor();
    updateTrail();
  }
  render();
}

function tick(time) {
  if (!playing) return;
  if (previousFrame !== undefined && domain) setAt(at + Math.min((time - previousFrame) / 1000, 0.05) * (domain.max - domain.min) / 4);
  previousFrame = time;
  if (!domain || at >= domain.max) {
    stopPlayback();
    rememberCoordinate(`Played to ${format(at)}`);
  } else requestAnimationFrame(tick);
}

async function start() {
  try {
    const [wasm, ...files] = await Promise.all([
      fetch("/runtime/reader.wasm").then((response) => { if (!response.ok) throw new Error("Reader unavailable"); return response.arrayBuffer(); }),
      ...paths.map((path) => fetch(`/workbench/${path}`).then((response) => { if (!response.ok) throw new Error(`Could not load ${path}`); return response.text(); }).then((text) => text.replace(/\r\n/g, "\n"))),
      ...libraryPaths.map((path) => fetch(`/runtime/lib/${path}`).then((response) => { if (!response.ok) throw new Error(`Could not load UI library ${path}`); return response.text(); }).then((text) => text.replace(/\r\n/g, "\n"))),
    ]);
    const reader = await loadReader(wasm);
    const entries = [
      ...libraryPaths.map((path, i) => ({ path: `lib/${path}`, text: files[paths.length + i] })),
      ...paths.map((path, i) => ({ path, text: files[i] })),
      { path: "<coordinate>", text: `t: ${initialAt}\n` },
    ];
    entries.forEach(({ path, text }) => originals.set(path, text));
    workspace = new Workspace(reader, entries);
    updateViews();
    setView(activeView);
    updateFiles();
    $("editor").disabled = false;
    showFile(paths[0]);
    setAt(initialAt);
    updateTrail();
    refreshTrace();
  } catch (error) {
    $("status").classList.add("error");
    $("status").textContent = `Could not start: ${error.message}. Reload to retry.`;
  }
}

$("files").addEventListener("change", (event) => { if (!workspace) return; const path = event.target.value; flushEdit(); showFile(path); render(); });
$("new-file").addEventListener("submit", (event) => {
  event.preventDefault();
  if (!workspace) return;
  const path = $("new-name").value.trim();
  if (!/^[A-Za-z0-9][A-Za-z0-9_.-]*\.(isn|visn)$/.test(path) || workspace.files.has(path)) {
    $("status").classList.add("error");
    $("status").textContent = "Choose a new .isn or .visn file name.";
    return;
  }
  flushEdit();
  workspace.write(path, "");
  setView(activeView);
  updateFiles();
  showFile(path);
  updateTrail();
  render();
  $("new-name").value = "";
  event.target.closest("details").open = false;
  $("editor").focus();
});
$("hook-view").addEventListener("click", () => {
  if (!workspace || !editingPath.endsWith(".visn") || viewPaths.includes(editingPath)) return;
  flushEdit();
  viewPaths.push(editingPath);
  setView(editingPath);
  updateViews();
  showFile(editingPath);
  render();
  selectAvailableMark();
  rememberCoordinate(`View: ${editingPath}`);
  refreshTrace();
});
$("view").addEventListener("change", (event) => {
  if (!workspace) return;
  flushEdit();
  stopPlayback();
  cancelAnimationFrame(animation);
  setView(event.target.value);
  render();
  selectAvailableMark();
  rememberCoordinate(`View: ${event.target.selectedOptions[0].textContent}`);
  refreshTrace();
});
$("editor").addEventListener("input", (event) => {
  if (!workspace || event.isComposing) return;
  clearTimeout(timer);
  timer = setTimeout(() => { flushEdit(); render(); }, 180);
});
$("editor").addEventListener("compositionend", () => { clearTimeout(timer); timer = setTimeout(() => { flushEdit(); render(); }, 180); });
$("restore").addEventListener("click", () => { if (!workspace) return; $("editor").value = originals.get($("files").value); flushEdit(); render(); });
$("open").addEventListener("change", async (event) => {
  const file = event.target.files[0];
  if (!workspace || !file) return;
  try {
    $("editor").value = (await file.text()).replace(/\r\n/g, "\n");
    flushEdit();
    render();
  } catch (error) {
    $("status").classList.add("error");
    $("status").textContent = `Could not open file: ${error.message}`;
  }
  event.target.value = "";
});
$("save").addEventListener("click", () => {
  if (!workspace) return;
  flushEdit();
  const url = URL.createObjectURL(new Blob([$("editor").value], { type: "text/plain;charset=utf-8" }));
  const link = document.createElement("a");
  link.href = url;
  link.download = editingPath;
  link.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
});
$("splitter").addEventListener("pointerdown", (event) => {
  if (!workspace || event.button !== 0 || !event.isPrimary) return;
  stopPlayback();
  cancelAnimationFrame(animation);
  flushEdit();
  render();
  const layout = currentSplit();
  if (!layout) return;
  event.preventDefault();
  const source = $("source-panel");
  splitDrag = {
    pointerId: event.pointerId, startX: event.clientX, startWidth: source.getBoundingClientRect().width,
    width: layout.sourceWidth, position: layout.sourcePosition, moved: false,
  };
  event.currentTarget.focus();
  event.currentTarget.setPointerCapture(event.pointerId);
});
$("splitter").addEventListener("pointermove", (event) => {
  if (!splitDrag || event.pointerId !== splitDrag.pointerId) return;
  const delta = event.clientX - splitDrag.startX;
  if (Math.abs(delta) < 1 && !splitDrag.moved) return;
  splitDrag.moved = true;
  const sign = splitDrag.position === "left" ? 1 : -1;
  splitDrag.width = Math.max(1, Math.min(splitLimit(), Math.round(splitDrag.startWidth + sign * delta)));
  $("source-panel").style.flexBasis = `${splitDrag.width}px`;
  setSplitterValue(splitDrag.width, splitDrag.position);
});
$("splitter").addEventListener("pointerup", (event) => {
  if (!splitDrag || event.pointerId !== splitDrag.pointerId) return;
  const completed = splitDrag;
  splitDrag = null;
  if (completed.moved) commitSourceWidth(completed.width);
  else render();
});
function cancelSplit(event) {
  if (!splitDrag || event.pointerId !== splitDrag.pointerId) return;
  splitDrag = null;
  render();
}
$("splitter").addEventListener("pointercancel", cancelSplit);
$("splitter").addEventListener("lostpointercapture", cancelSplit);
$("splitter").addEventListener("keydown", (event) => {
  if (!workspace || !["ArrowLeft", "ArrowRight", "Home", "End"].includes(event.key)) return;
  event.preventDefault();
  stopPlayback();
  cancelAnimationFrame(animation);
  flushEdit();
  render();
  const layout = currentSplit();
  if (!layout) return;
  const sign = layout.sourcePosition === "left" ? 1 : -1;
  const step = event.shiftKey ? 50 : 10;
  const next = event.key === "Home" ? 1 : event.key === "End" ? splitLimit() :
    layout.sourceWidth + (event.key === "ArrowRight" ? sign : -sign) * step;
  commitSourceWidth(Math.max(1, Math.min(splitLimit(), Math.round(next))));
});
$("coordinate").addEventListener("change", (event) => { if (!workspace) return; const value = Number(event.target.value); if (event.target.value === "" || !Number.isFinite(value)) { event.target.value = format(at); return; } stopPlayback(); setAt(value); rememberCoordinate(`At ${format(at)}`); });
$("canvas").addEventListener("pointerdown", (event) => {
  if (!workspace || event.button !== 0) return;
  if (event.target !== event.currentTarget && event.target !== $("scene")) return;
  cancelAnimationFrame(animation);
  stopPlayback();
  const matrix = $("scene").getScreenCTM();
  if (!matrix || !camera) return;
  const origin = projectPoint(camera, 0, 0, 640, 420);
  const unit = projectPoint(camera, 1, 0, 640, 420);
  if (!origin || !unit || unit.x === origin.x) return;
  drag = { x: new DOMPoint(event.clientX, event.clientY).matrixTransform(matrix.inverse()).x, at, scale: unit.x - origin.x };
  event.currentTarget.setPointerCapture(event.pointerId);
});
$("canvas").addEventListener("pointermove", (event) => {
  if (!drag) return;
  const matrix = $("scene").getScreenCTM();
  if (!matrix) return;
  const x = new DOMPoint(event.clientX, event.clientY).matrixTransform(matrix.inverse()).x;
  setAt(drag.at + (x - drag.x) / drag.scale);
});
$("canvas").addEventListener("pointerup", () => { if (drag && Math.abs(at - drag.at) > 0.001) rememberCoordinate(`Scrubbed to ${format(at)}`); drag = null; });
$("canvas").addEventListener("pointercancel", () => { if (drag) setAt(drag.at); drag = null; });
$("canvas").addEventListener("keydown", (event) => {
  if (!workspace || !["ArrowLeft", "ArrowRight"].includes(event.key)) return;
  event.preventDefault();
  stopPlayback();
  if (!domain) return;
  const target = Math.max(domain.min, Math.min(domain.max, at + (event.key === "ArrowRight" ? 1 : -1) * (event.shiftKey ? 0.1 : 0.01)));
  rememberCoordinate(`At ${format(target)}`, target);
  animateTo(target);
});
$("play").addEventListener("click", () => {
  if (!workspace || !domain) return;
  cancelAnimationFrame(animation);
  if (playing) { stopPlayback(); rememberCoordinate(`Played to ${format(at)}`); return; }
  if (at >= domain.max) setAt(domain.min);
  playing = true;
  $("play").innerHTML = "Ⅱ <span>Pause</span>";
  $("play").setAttribute("aria-label", "Pause coordinate");
  if (reducedMotion.matches) $("status").textContent = "Playback moves the coordinate; pause at any time.";
  requestAnimationFrame(tick);
});
$("undo").addEventListener("click", () => { flushEdit(); travel(workspace.cursor - 1); });
$("redo").addEventListener("click", () => { flushEdit(); travel(workspace.cursor + 1); });
$("theme").addEventListener("click", () => {
  document.documentElement.dataset.theme = darkTheme() ? "light" : "dark";
  if (current) render();
});
matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => { if (!document.documentElement.dataset.theme && current) render(); });
window.addEventListener("resize", () => { if (workspace && !splitDrag) render(); });
start();
