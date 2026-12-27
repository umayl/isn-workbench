import 'share_system_none.dart'
    if (dart.library.js_interop) 'share_system_web.dart'
    as platform;

bool get canSystemShare => platform.available;
Future<bool> systemShare(Uri url) => platform.share(url);
