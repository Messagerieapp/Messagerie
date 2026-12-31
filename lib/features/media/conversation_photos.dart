import 'package:flutter/foundation.dart';

import '../../core/app.dart';
import '../chat/link_preview.dart' show sharedUrlOf;

/// Deux photos envoyées d'affilée : même personne, même conversation, à moins de 3 minutes (une pile dans la conversation).
bool samePhotoBatch(Msg a, Msg b) => a.sender == b.sender && a.roomId == b.roomId && (b.ts - a.ts).abs() <= 180000;

/// Toutes les photos d'une conversation (tous réseaux de la personne), de la plus récente à la plus ancienne.
/// Celles déjà affichées sont là tout de suite ; les plus anciennes sont demandées au serveur au fur et à mesure,
/// sans passer par tous les messages de texte entre deux. La liste ne grandit que par la fin : rien ne bouge à l'écran.
class ConversationPhotos extends ChangeNotifier {
  final List<Msg> items = [];
  final List<_RoomPhotos> _rooms;
  bool loading = false;
  bool _disposed = false;

  ConversationPhotos._(this._rooms);

  /// Photos de la conversation où se trouve [opened] ; null si cette photo n'en fait pas partie (galerie simple).
  static ConversationPhotos? around(Msg opened) {
    final c = store.contacts(includeTrash: true).where((c) => c.rooms.any((r) => r.id == opened.roomId)).firstOrNull;
    final room = store.rooms[opened.roomId];
    final rooms = c?.rooms ?? [?room];
    final p = ConversationPhotos._([for (final r in rooms) _RoomPhotos(r)]);
    p._emit(until: opened.ts);
    if (p.indexOf(opened) < 0) {
      p.dispose();
      return null;
    }
    return p;
  }

  static bool _isPhoto(Msg m) => m.isImage && m.mxc != null && !m.deleted && sharedUrlOf(m) == null;

  int indexOf(Msg m) => items.indexWhere((x) => x.eventId == m.eventId);

  /// Reste-t-il peut-être des photos plus anciennes ?
  bool get hasMore => _rooms.any((r) => !r.done || r.queue.isNotEmpty);

  /// Place de la photo dans son envoi : (1, 4) = première de quatre.
  (int, int) placeInBatch(int i) {
    var older = i, newer = i;
    while (older + 1 < items.length && samePhotoBatch(items[older], items[older + 1])) {
      older++;
    }
    while (newer > 0 && samePhotoBatch(items[newer], items[newer - 1])) {
      newer--;
    }
    return (older - i + 1, older - newer + 1);
  }

  /// Sort les photos dans l'ordre. Une photo plus ancienne que [until] attend que chaque réseau ait donné la
  /// sienne, sinon une photo d'un autre réseau pourrait devoir s'intercaler ensuite.
  void _emit({int? until}) {
    while (true) {
      final ready = _rooms.where((r) => r.queue.isNotEmpty);
      if (ready.isEmpty) return;
      final best = ready.reduce((a, b) => b.queue.first.ts > a.queue.first.ts ? b : a);
      final forced = until != null && best.queue.first.ts >= until;
      if (!forced && _rooms.any((r) => r.queue.isEmpty && !r.done && !r.failed)) return;
      items.add(best.queue.removeAt(0));
    }
  }

  /// Va chercher des photos plus anciennes. Renvoie vrai si la liste a grandi.
  Future<bool> more() async {
    if (loading || _disposed || !hasMore) return false;
    loading = true;
    notifyListeners();
    final before = items.length;
    for (final r in _rooms) {
      r.failed = false;
    }
    for (var i = 0; i < 12 && !_disposed && items.length < before + 6 && hasMore; i++) {
      // hors ligne ou réseau en panne : les autres continuent, l'écran propose de réessayer
      final ask = _rooms.where((r) => r.queue.isEmpty && !r.done && !r.failed).toList();
      await Future.wait([for (final r in ask) r.fetch().catchError((_) => r.failed = true)]);
      _emit();
      if (ask.isEmpty) break;
    }
    loading = false;
    if (!_disposed) notifyListeners();
    return items.length > before;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _RoomPhotos {
  final RoomInfo room;
  final List<Msg> queue; // la plus récente d'abord
  final Set<String> _seen;
  String? _from;
  bool done;
  bool failed = false; // n'a pas répondu : ne bloque pas les autres réseaux

  _RoomPhotos(this.room)
    : queue = room.timeline.reversed.where(ConversationPhotos._isPhoto).toList(),
      _seen = {for (final m in room.timeline) m.eventId},
      _from = room.prevBatch,
      done = !room.hasMoreHistory;

  Future<bool> fetch() async {
    final (photos, end) = await store.mediaBefore(room, _from);
    for (final m in photos) {
      if (_seen.add(m.eventId) && ConversationPhotos._isPhoto(m)) queue.add(m);
    }
    if (end == null || end == _from) done = true;
    _from = end;
    return true;
  }
}
