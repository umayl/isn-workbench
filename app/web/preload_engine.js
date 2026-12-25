// Starts the download of the CanvasKit build that flutter_bootstrap.js will choose, while the
// page is still parsing, instead of after the bootstrap script has run. Mirrors the loader's
// choice: the Chromium build where the browser has its break iterators and image codecs.
(() => {
  const chromium = typeof ImageDecoder !== 'undefined' &&
    typeof Intl.v8BreakIterator !== 'undefined' && typeof Intl.Segmenter !== 'undefined';
  const dir = chromium ? 'canvaskit/chromium/' : 'canvaskit/';
  for (const [href, rel, as] of [[`${dir}canvaskit.js`, 'modulepreload'], [`${dir}canvaskit.wasm`, 'preload', 'fetch']]) {
    const link = document.createElement('link');
    link.rel = rel;
    link.href = href;
    if (as) {
      link.as = as;
      link.crossOrigin = 'anonymous';
    }
    document.head.append(link);
  }
})();
