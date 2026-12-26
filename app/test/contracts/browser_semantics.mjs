// These functions are serialized into the page by the CDP journey.
export function semanticRect(pattern, pointerReady = false) {
  const matches = [];
  const labels = [];
  const expression = pattern === null ? null : new RegExp(pattern);
  function traverse(root) {
    for (const element of root.querySelectorAll('*')) {
      if (element.shadowRoot) traverse(element.shadowRoot);
      // Flutter puts a text field's accessible name on its native input, not
      // necessarily on the enclosing FLT-SEMANTICS node.
      if (element.tagName === 'FLT-SEMANTICS' ||
          (element.matches('textarea, input') && element.hasAttribute('aria-label'))) {
        const label = (element.getAttribute('aria-label') ?? element.textContent)
          .trim().replace(/\s+/g, ' ');
        if (label) labels.push(label);
        const r = element.getBoundingClientRect();
        if (expression?.test(label) && r.width && r.height &&
            r.right > 0 && r.left < innerWidth && r.bottom > 0 && r.top < innerHeight) {
          if (pointerReady) {
            let hit = document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2);
            while (hit?.shadowRoot?.elementFromPoint) {
              const next = hit.shadowRoot.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2);
              if (!next || next === hit) break;
              hit = next;
            }
            if (hit !== element && !element.contains(hit)) continue;
          }
          matches.push({label, x: r.x + r.width / 2, y: r.y + r.height / 2,
            left: r.left, width: r.width,
            area: r.width * r.height});
        }
      }
    }
  }
  traverse(document);
  return expression === null ? labels : matches.sort((a, b) => a.area - b.area)[0] ?? null;
}

export function focusedInput() {
  let target = document.activeElement;
  while (target?.shadowRoot?.activeElement) target = target.shadowRoot.activeElement;
  return target?.matches('textarea, input') &&
      target.getAttribute('aria-label') === 'ISN source editor' ? {
    value: target.value,
    start: target.selectionStart,
    end: target.selectionEnd,
  } : null;
}
