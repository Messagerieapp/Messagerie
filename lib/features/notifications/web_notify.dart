// Notifications du navigateur (version web) : un module à part, qui ne fait rien hors du web.
export 'web_notify_stub.dart' if (dart.library.js_interop) 'web_notify_web.dart';
