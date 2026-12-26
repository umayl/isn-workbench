// Serialized into each page so capture includes trusted events and shadow DOM.
export function recordInputEvents() {
  window.workbenchInputEvents = [];
  const describe = element => element ? {
    tag: element.tagName,
    id: element.id,
    role: element.getAttribute?.('role'),
    label: element.getAttribute?.('aria-label'),
    text: element.textContent?.trim().replace(/\s+/g, ' ').slice(0, 160),
  } : null;
  const ancestors = element => {
    const result = [];
    for (let parent = element?.parentElement ?? element?.getRootNode?.().host;
      parent && result.length < 12;
      parent = parent.parentElement ?? parent.getRootNode?.().host) {
      result.push(describe(parent));
    }
    return result;
  };
  for (const type of ['pointerdown', 'pointerup', 'mousedown', 'mouseup', 'click',
    'touchstart', 'touchend', 'focus', 'blur', 'keydown', 'input']) {
    document.addEventListener(type, event => {
      const target = event.composedPath()[0];
      const entry = {
        at: performance.now(), type, trusted: event.isTrusted,
        x: event.clientX, y: event.clientY, button: event.button, buttons: event.buttons,
        pointerType: event.pointerType, key: event.key,
        target: describe(target),
      };
      if (type === 'pointerdown' || type === 'focus') entry.ancestors = ancestors(target);
      window.workbenchInputEvents.push(entry);
      if (window.workbenchInputEvents.length > 64) window.workbenchInputEvents.shift();
      // Include default prevention by Flutter's handlers, not just capture listeners.
      setTimeout(() => { entry.defaultPrevented = event.defaultPrevented; }, 0);
    }, true);
  }
}

export function editorDiagnostics() {
  const describe = element => {
    if (!element) return null;
    const rect = element.getBoundingClientRect();
    const style = getComputedStyle(element);
    return {
      tag: element.tagName, id: element.id,
      role: element.getAttribute('role'), label: element.getAttribute('aria-label'),
      semanticsRole: element.getAttribute('data-semantics-role'),
      ariaHidden: element.getAttribute('aria-hidden'), tabIndex: element.getAttribute('tabindex'),
      text: element.textContent.trim().replace(/\s+/g, ' ').slice(0, 160),
      rect: {x: rect.x, y: rect.y, width: rect.width, height: rect.height},
      pointerEvents: style.pointerEvents, zIndex: style.zIndex,
      display: style.display, visibility: style.visibility,
      disabled: element.disabled, readOnly: element.readOnly,
      value: element.value?.slice(0, 1000),
      selection: [element.selectionStart, element.selectionEnd],
    };
  };
  const ancestors = element => {
    const result = [];
    for (let parent = element?.parentElement ?? element?.getRootNode?.().host;
      parent && result.length < 12;
      parent = parent.parentElement ?? parent.getRootNode?.().host) {
      result.push(describe(parent));
    }
    return result;
  };
  function hitAt(x, y) {
    const hits = [];
    let root = document;
    while (root?.elementFromPoint) {
      const hit = root.elementFromPoint(x, y);
      if (!hit) break;
      hits.push({...describe(hit), ancestors: ancestors(hit)});
      root = hit.shadowRoot;
    }
    return hits;
  }
  const activeChain = [];
  let active = document.activeElement;
  while (active) {
    activeChain.push(describe(active));
    active = active.shadowRoot?.activeElement;
  }
  const editors = [];
  const currentSteps = [];
  function visit(root) {
    for (const element of root.querySelectorAll('*')) {
      if (element.shadowRoot) visit(element.shadowRoot);
      if (element.getAttribute('aria-label') === 'ISN source editor') {
        const rect = element.getBoundingClientRect();
        const ancestors = [];
        let parent = element.parentElement;
        for (let i = 0; parent && i < 6; i++, parent = parent.parentElement) {
          ancestors.push(describe(parent));
        }
        editors.push({
          element: describe(element), ancestors,
          centerHits: hitAt(rect.x + rect.width / 2, rect.y + rect.height / 2),
          textStartHits: hitAt(rect.x + 12, rect.y + 12),
        });
      }
      if (element.tagName === 'FLT-SEMANTICS' &&
          /^Step \d+,.*current step$/.test(element.textContent)) {
        currentSteps.push(element.textContent);
      }
    }
  }
  visit(document);
  return {
    hasFocus: document.hasFocus(),
    clock: {timeOrigin: performance.timeOrigin, now: performance.now()},
    device: {userAgent: navigator.userAgent, platform: navigator.platform,
      maxTouchPoints: navigator.maxTouchPoints, width: innerWidth, height: innerHeight,
      devicePixelRatio},
    activeChain, editors, currentSteps, events: window.workbenchInputEvents ?? [],
  };
}
