// Where the tests find the core and the fixtures: on disk for the desktop, through the test
// server for the web. tool/build_bridge.dart puts the core in build/.
export 'locations_none.dart'
    if (dart.library.js_interop) 'locations_web.dart'
    if (dart.library.io) 'locations_io.dart';
