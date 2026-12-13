import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Le navigateur enregistre le fichier (dossier Téléchargements).
bool downloadBytes(Uint8List bytes, String name, String mime) {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mime));
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = name;
  web.document.body?.append(a);
  a.click();
  a.remove();
  web.URL.revokeObjectURL(url);
  return true;
}
