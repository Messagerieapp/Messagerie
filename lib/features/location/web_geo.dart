// Position dans le navigateur (version web) : un module à part, qui ne fait rien hors du web.
export 'web_geo_stub.dart' if (dart.library.js_interop) 'web_geo_web.dart';
