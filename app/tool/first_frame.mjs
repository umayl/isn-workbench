// The page's own first frame: plain HTML that shows the opened example's source where the
// workbench will show it, and one quiet line where the workbench will say it is opening the
// study, while the engine, the app and the core download. The workbench draws under it; the
// line goes at Flutter's first frame, the source when the workbench shows its own (the study
// opened), so nothing moves at the handover. Geometry mirrors shell/workbench_screen.dart:
// margin clamp(14, 3.2%, 58); the source column (flex 3 of 7 + 3, after a margin) from 980 px.
import { createHash } from 'node:crypto';

const escape = (text) => text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

// Runs in <head>, before the preloads, so a linked snapshot is requested first.
const SCRIPT = `(() => {
  const root = document.documentElement;
  const query = new URLSearchParams(location.search).get('snapshot');
  const linked = query && /^\\/examples\\/snapshots\\/[a-f0-9]{40}\\/[^?#\\\\]+\\.json$/.test(query);
  if (linked) root.classList.add('linked');
  const source = linked
    ? fetch(query, { priority: 'high' }).then((r) => (r.ok ? r.json() : null)).then((s) => (typeof s?.source === 'string' ? s.source : null)).catch(() => null)
    : null;
  addEventListener('DOMContentLoaded', () => {
    const frame = document.getElementById('first-frame');
    if (!frame) return;
    const pre = frame.querySelector('pre');
    source?.then((text) => { if (text !== null) { pre.textContent = text; root.classList.remove('linked'); } });
    let poll;
    const done = () => { clearInterval(poll); frame.remove(); };
    // The workbench's source pane, drawn once the study is open, has this label.
    const opened = (node) => [...node.querySelectorAll('*')].some((e) =>
      (e.shadowRoot && opened(e.shadowRoot)) || e.getAttribute('aria-label') === 'ISN source editor');
    addEventListener('flutter-first-frame', () => {
      // The workbench says it is opening the study where this line is; below 980 px it says so
      // where the source is, which has no pane of its own.
      frame.querySelector('p').remove();
      if (innerWidth < 980) return done();
      poll = setInterval(() => opened(document) && done(), 100);
      setTimeout(done, 30000);
    }, { once: true });
  });
})();`;

export function firstFrame({ source, theme }) {
  const { surface, ink, font } = theme.global;
  const { notation } = theme.regions;
  // The workbench's canvas draws the notation font 16/15 larger than CSS does at the same size,
  // on a whole-pixel line pitch (measured against its source pane, 1440x900).
  const pre = `${(notation.size * 16 / 15).toFixed(2)}px/${Math.round(notation.size * notation.lineHeight)}px`;
  const margin = 'clamp(14px, 3.2vw, 58px)';
  const head = `  <style>
    html, body { margin: 0; background: ${surface.ground}; }
    @font-face { font-family: '${font.notation}'; src: url('assets/assets/fonts/${font.notation}.ttf'); font-display: swap; }
    @font-face { font-family: '${font.ui}'; src: url('assets/assets/fonts/${font.ui}.ttf'); font-display: swap; }
    @font-face { font-family: '${font.ui}'; font-style: italic; src: url('assets/assets/fonts/${font.ui}-Italic.ttf'); font-display: swap; }
    #first-frame { position: fixed; inset: 0; z-index: 1; pointer-events: none; color: ${ink['2']}; }
    #first-frame p { position: absolute; left: 0; right: 0; top: calc(50% + 21px); margin: 0; transform: translateY(-50%);
      text-align: center; font: italic 14px/20px ${font.ui}, Georgia, serif; color: ${ink['3']}; }
    #first-frame section { position: absolute; left: ${margin}; right: calc(${margin} + 16px); top: 56px; bottom: 50px; background: ${surface.ground}; }
    #first-frame h2 { margin: 5px 0 0 0; height: 18px; font: 13px/18px ${font.ui}, Georgia, serif; color: ${ink['2']}; }
    #first-frame pre { margin: 15px 0 0 2px; white-space: pre-wrap; font: ${pre} '${font.notation}', ui-monospace, Consolas, monospace;
      font-variant-ligatures: none; color: ${ink['2']}; }
    html.linked #first-frame section { visibility: hidden; }
    @media (max-width: 979.98px) { #first-frame p { top: auto; bottom: 14px; transform: none; } }
    @media (min-width: 980px) {
      #first-frame section { left: calc(${margin} * 2 + (100vw - ${margin} * 3) * 0.7); }
    }
  </style>
  <script>${SCRIPT}</script>`;
  const body = `  <div id="first-frame">
    <p role="status">Loading the reader…</p>
    <section aria-label="ISN source"><h2>ISN source</h2><pre>${escape(source)}</pre></section>
  </div>`;
  const hash = `'sha256-${createHash('sha256').update(SCRIPT).digest('base64')}'`;
  return { head, body, hash };
}
