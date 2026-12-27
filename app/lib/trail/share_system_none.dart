bool get available => false;

Future<bool> share(Uri url) =>
    Future.error(UnsupportedError('System sharing is unavailable.'));
