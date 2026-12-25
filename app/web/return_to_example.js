// Called from Dart (shell/site_example_web.dart). An external file, so the page's CSP needs no
// inline-script allowance.
function workbenchReturnToExample(address) {
  const destination = new URL(address);
  if (destination.origin !== location.origin) return;
  const pageKey = (url) => {
    url.hash = '';
    url.searchParams.delete('t');
    url.searchParams.sort();
    return url.href;
  };
  const index = window.navigation?.currentEntry?.index;
  const previous = index > 0 ? window.navigation.entries()[index - 1]?.url : null;
  if (previous && pageKey(new URL(previous)) === pageKey(new URL(address))) {
    history.back();
  } else {
    location.assign(destination.href);
  }
}
