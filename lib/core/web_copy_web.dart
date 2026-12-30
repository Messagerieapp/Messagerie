import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Rangement dans IndexedDB : la mémoire simple du navigateur (localStorage) est limitée à 5 Mo.
/// Tout est borné dans le temps : un navigateur qui refuse ou ne répond pas ne bloque jamais l'appli.
class WebCopy {
  static const _base = 'messagerie-copie', _table = 'copie';
  static const _max = Duration(seconds: 10);

  static Future<web.IDBDatabase> _open() {
    final c = Completer<web.IDBDatabase>();
    final r = web.window.indexedDB.open(_base, 1);
    r.onupgradeneeded = ((web.Event _) {
      (r.result as web.IDBDatabase).createObjectStore(_table);
    }).toJS;
    r.onsuccess = ((web.Event _) {
      final db = r.result as web.IDBDatabase;
      c.isCompleted ? db.close() : c.complete(db);
    }).toJS;
    r.onerror = ((web.Event _) {
      if (!c.isCompleted) c.completeError(StateError('indexeddb'));
    }).toJS;
    return c.future.timeout(_max, onTimeout: () {
      final e = TimeoutException('indexeddb');
      c.completeError(e);
      throw e;
    });
  }

  static Future<T> _run<T>(String mode, T Function(web.IDBObjectStore) work) async {
    final db = await _open();
    try {
      final c = Completer<void>();
      final t = db.transaction(_table.toJS, mode);
      t.oncomplete = ((web.Event _) {
        if (!c.isCompleted) c.complete();
      }).toJS;
      void fail(web.Event _) {
        if (!c.isCompleted) c.completeError(StateError('indexeddb'));
      }

      t.onerror = fail.toJS;
      t.onabort = fail.toJS;
      final out = work(t.objectStore(_table));
      await c.future.timeout(_max);
      return out;
    } finally {
      db.close();
    }
  }

  static Future<String?> read(String key) async {
    final r = await _run('readonly', (s) => s.get(key.toJS));
    return (r.result as JSString?)?.toDart;
  }

  /// Tout ou rien : les valeurs sont écrites ensemble. null = effacer.
  static Future<void> write(Map<String, String?> values) => _run('readwrite', (s) {
        for (final e in values.entries) {
          final v = e.value;
          v == null ? s.delete(e.key.toJS) : s.put(v.toJS, e.key.toJS);
        }
      });

  static Future<void> clear() => _run('readwrite', (s) {
        s.clear();
      });
}
