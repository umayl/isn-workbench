void configureHistory() {}

Future<String> fetchSnapshot(Uri url) =>
    Future.error(UnsupportedError('Site examples open in the browser.'));

void returnToExample(Uri url) => throw UnsupportedError(
  'Return to example is only available in the browser.',
);
