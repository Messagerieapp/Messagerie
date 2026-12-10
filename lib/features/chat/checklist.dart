import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../notifications/notifications.dart' show appNavigatorKey;

/// Liste à cocher envoyée en message (courses, choses à faire…).
///
/// Elle part en texte simple, lisible partout (WhatsApp, Messenger, SMS…) :
///   📝 Courses
///   ☐ Lait
///   ☑ Pain
/// Dans Messagerie, elle s'affiche avec de vraies cases : on coche d'un doigt. Mes coches suivent sur tous mes
/// appareils ; sur ma propre liste, encore modifiable sur le réseau, la liste est corrigée chez tout le monde.
/// Sinon, « Envoyer la liste à jour » la renvoie en un geste. Une liste reçue (☐, [ ], ✅…) se coche aussi.
class ChecklistData {
  final String title;
  final List<(String, bool)> items;
  const ChecklistData(this.title, this.items);
}

const _listIcon = '📝';
final _itemRe = RegExp(r'^\s*(?:[-*•]\s*)?(☐|☑️|☑|✅|✔️|✔|☒|⬜|🔲|\[ \]|\[x\]|\[X\])\s*(.+)$');
const _checkedMarks = {'☑️', '☑', '✅', '✔️', '✔', '☒', '[x]', '[X]'};

/// Lit une liste à cocher dans le texte d'un message (null = message ordinaire).
ChecklistData? parseChecklist(String body) {
  final lines = body.split('\n').map((l) => l.trimRight()).where((l) => l.trim().isNotEmpty).toList();
  if (lines.length < 2) return null;
  final head = <String>[];
  final items = <(String, bool)>[];
  var others = 0;
  for (final l in lines) {
    final m = _itemRe.firstMatch(l);
    if (m != null) {
      items.add((m.group(2)!.trim(), _checkedMarks.contains(m.group(1))));
    } else if (items.isEmpty) {
      head.add(l.trim());
    } else {
      others++;
    }
  }
  if (items.length < 2 || others > 1 || head.length > 2) return null;
  var title = head.join(' ').trim();
  if (title.startsWith(_listIcon)) title = title.substring(_listIcon.length).trim();
  if (title.startsWith('Liste :')) title = title.substring(7).trim();
  return ChecklistData(title, items);
}

/// Dernière version d'une liste (même titre, plus bas dans la même conversation), sinon elle-même.
Msg latestListVersion(Msg m, ChecklistData d) {
  final room = store.rooms[m.roomId];
  if (room == null) return m;
  final key = AppStore.normalize(d.title);
  for (final x in room.timeline.reversed) {
    if (x.ts <= m.ts) break;
    if (x.deleted || x.msgtype != 'm.text') continue;
    final dx = parseChecklist(x.body);
    if (dx != null && AppStore.normalize(dx.title) == key) return x;
  }
  return m;
}

/// Liste faite avec Messagerie (« 📝 Titre ») : ses coches partent chez les autres toutes seules.
/// Un message ordinaire qui ressemble à une liste (« ✅ Commande confirmée… » d'une entreprise) se coche
/// seulement ici : jamais d'envoi automatique sur un simple toucher (« Modifier » reste possible).
bool isSharedList(Msg m) => m.body.trimLeft().startsWith(_listIcon);

/// Texte envoyé (lisible sur tous les réseaux).
String checklistText(String title, List<(String, bool)> items) {
  final t = title.trim().isEmpty ? 'Liste' : title.trim();
  return '$_listIcon $t\n${[for (final (s, on) in items) '${on ? '☑' : '☐'} ${s.trim()}'].join('\n')}';
}

/// « + » → Liste : un titre et autant de lignes qu'on veut (coller plusieurs lignes d'un coup marche aussi).
Future<void> createChecklist(BuildContext context, RoomInfo room, {String? replyTo}) async {
  final res = await Navigator.of(context).push<(String, List<(String, bool)>)>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const _ListEditor()),
  );
  if (res == null || !context.mounted) return;
  try {
    await store.sendText(room, checklistText(res.$1, res.$2), replyTo: replyTo);
  } catch (_) {
    if (context.mounted) toast(context, 'Liste non envoyée (connexion ?). Réessaie.');
  }
}

class _ListEditor extends StatefulWidget {
  final String title;
  final List<(String, bool)> items;
  const _ListEditor({this.title = '', this.items = const []});
  @override
  State<_ListEditor> createState() => _ListEditorState();
}

class _ListEditorState extends State<_ListEditor> {
  late final _title = TextEditingController(text: widget.title);
  late final _items = [for (final (t, _) in widget.items) TextEditingController(text: t), TextEditingController()];
  late final _focus = [for (var i = 0; i < _items.length; i++) FocusNode()];
  late final _done = [for (final (_, on) in widget.items) on, false];
  bool get _editing => widget.items.isNotEmpty;

  @override
  void dispose() {
    _title.dispose();
    for (final c in _items) {
      c.dispose();
    }
    for (final f in _focus) {
      f.dispose();
    }
    super.dispose();
  }

  List<(String, bool)> get _filled => [
        for (var i = 0; i < _items.length; i++)
          if (_items[i].text.trim().isNotEmpty) (_items[i].text.trim(), _done[i])
      ];

  void _addLine({String text = '', bool focus = true}) {
    final c = TextEditingController(text: text);
    final f = FocusNode();
    _items.add(c);
    _focus.add(f);
    _done.add(false);
    if (focus) WidgetsBinding.instance.addPostFrameCallback((_) => f.requestFocus());
  }

  void _changed(int i, String v) {
    // plusieurs lignes collées d'un coup : une ligne de liste chacune
    if (v.contains('\n')) {
      final parts = v.split('\n').map((s) => s.replaceFirst(RegExp(r'^\s*([-*•]|☐|☑|\d+[.)])\s*'), '').trim()).toList();
      _items[i].text = parts.first;
      for (final p in parts.skip(1)) {
        if (p.isNotEmpty) _addLine(text: p, focus: false);
      }
    }
    if (i == _items.length - 1 && _items[i].text.trim().isNotEmpty) _addLine(focus: false);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_editing ? 'Modifier la liste' : 'Liste'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _filled.length >= 2 ? () => Navigator.pop(context, (_title.text, _filled)) : null,
              child: Text(_editing ? 'Enregistrer' : 'Envoyer'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _title,
            autofocus: !_editing,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Titre', hintText: 'Courses, À faire, Valise…', border: OutlineInputBorder()),
            onSubmitted: (_) => _focus.first.requestFocus(),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < _items.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                IconButton(
                  tooltip: _done[i] ? 'Décocher' : 'Cocher',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _done[i] = !_done[i]),
                  icon: Icon(_done[i] ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      color: _done[i] ? Theme.of(context).colorScheme.primary : Colors.grey),
                ),
                Expanded(
                  child: TextField(
                    controller: _items[i],
                    focusNode: _focus[i],
                    textCapitalization: TextCapitalization.sentences,
                    keyboardType: TextInputType.multiline,
                    maxLines: null,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(hintText: i == 0 ? 'Première chose' : 'Ajouter', isDense: true),
                    onChanged: (v) => _changed(i, v),
                    onSubmitted: (_) {
                      if (i + 1 < _focus.length) _focus[i + 1].requestFocus();
                    },
                  ),
                ),
                if (_items.length > 1 && _items[i].text.isNotEmpty)
                  IconButton(
                    tooltip: 'Retirer',
                    icon: const Icon(Icons.close, size: 20),
                    onPressed: () => setState(() {
                      _items.removeAt(i).dispose();
                      _focus.removeAt(i).dispose();
                      _done.removeAt(i);
                    }),
                  ),
              ]),
            ),
          const SizedBox(height: 8),
          Text(
            _editing
                ? 'Ajoute, retire, renomme ou coche. Tout le monde voit la liste à jour.'
                : 'Elle part en message que tout le monde peut lire. Dans Messagerie, chacun coche et modifie la liste ; '
                    'astuce : colle une liste copiée ailleurs, chaque ligne devient une case.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// La liste dans la conversation : cases à cocher, avancement « 2 / 5 ».
/// Coches d'une liste : celles gardées sur l'appareil, sinon celles écrites dans le message.
Set<int> listChecksOf(Msg msg, ChecklistData data) {
  final local = store.data.checks[msg.eventId];
  if (local != null) return local.toSet();
  return {for (var i = 0; i < data.items.length; i++) if (data.items[i].$2) i};
}

/// Publie la liste à jour : corrigée sur place si c'est la mienne et que le réseau le permet encore,
/// sinon envoyée en nouvelle version (l'ancienne se replie dans la conversation). false = pas envoyée.
Future<bool> pushListUpdate(Msg msg, String title, List<(String, bool)> list) async {
  final text = checklistText(title, list);
  if (text == msg.body) return true;
  final sent = {for (var k = 0; k < list.length; k++) if (list[k].$2) k};
  if (store.canEdit(msg)) {
    if (await store.editMessage(msg, text)) {
      // le message porte maintenant les coches : plus besoin de les garder à part
      await store.setListChecks(msg.eventId, sent, asSent: sent);
      return true;
    }
  }
  final room = store.rooms[msg.roomId];
  if (room == null) return false;
  try {
    await store.sendText(room, text, replyTo: msg.eventId);
    return true;
  } catch (_) {
    return false;
  }
}

class ChecklistCard extends StatefulWidget {
  final Msg msg;
  final ChecklistData data;
  final Color fg;
  const ChecklistCard({super.key, required this.msg, required this.data, required this.fg});
  @override
  State<ChecklistCard> createState() => _ChecklistCardState();
}

class _ChecklistCardState extends State<ChecklistCard> {
  Timer? _sync;

  @override
  void dispose() {
    // coche faite juste avant de quitter : la liste est quand même corrigée chez les autres
    if (_sync?.isActive ?? false) {
      _sync!.cancel();
      unawaited(_pushEdit());
    }
    super.dispose();
  }

  Set<int> get _checked => listChecksOf(widget.msg, widget.data);

  List<(String, bool)> _current() {
    final on = _checked;
    return [for (var i = 0; i < widget.data.items.length; i++) (widget.data.items[i].$1, on.contains(i))];
  }

  Future<void> _toggle(int i) async {
    final on = _checked;
    on.contains(i) ? on.remove(i) : on.add(i);
    await store.setListChecks(widget.msg.eventId, on,
        asSent: {for (var k = 0; k < widget.data.items.length; k++) if (widget.data.items[k].$2) k});
    // chacun coche : la liste à jour part chez tout le monde après une courte pause
    // (plusieurs coches d'affilée = un seul envoi)
    _sync?.cancel();
    if (isSharedList(widget.msg)) {
      _sync = Timer(Duration(seconds: store.canEdit(widget.msg) ? 2 : 5), () => unawaited(_pushEdit()));
    }
    if (mounted) setState(() {});
  }

  /// Publie la liste à jour : corrigée sur place si c'est la mienne et que le réseau le permet encore,
  /// sinon envoyée en nouvelle version (l'ancienne se replie dans la conversation).
  Future<void> _pushEdit({String? title, List<(String, bool)>? items}) async {
    final ok = await pushListUpdate(widget.msg, title ?? widget.data.title, items ?? _current());
    if (!ok && mounted) toast(context, 'Liste non envoyée (connexion ?)');
  }

  /// « Modifier » : ajouter, retirer, renommer, cocher — ouvert à tout le monde.
  Future<void> _edit() async {
    _sync?.cancel();
    // aussi depuis la mini-fenêtre flottante (posée au-dessus du navigateur de l'appli)
    final nav = Navigator.maybeOf(context) ?? appNavigatorKey.currentState;
    if (nav == null) return;
    final res = await nav.push<(String, List<(String, bool)>)>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _ListEditor(title: widget.data.title, items: _current())),
    );
    if (res == null) return;
    await _pushEdit(title: res.$1, items: res.$2);
  }

  /// Une version plus récente de cette liste (même titre) plus bas dans la conversation ?
  bool get _replaced {
    final room = store.rooms[widget.msg.roomId];
    if (room == null) return false;
    final key = AppStore.normalize(widget.data.title);
    for (final m in room.timeline.reversed) {
      if (m.ts <= widget.msg.ts) break;
      if (m.deleted || m.msgtype != 'm.text' || m.eventId == widget.msg.eventId) continue;
      final d = parseChecklist(m.body);
      if (d != null && AppStore.normalize(d.title) == key) return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.fg;
    final on = _checked;
    final n = widget.data.items.length;
    final local = !widget.msg.eventId.startsWith('local-');
    if (_replaced) {
      // ancienne version : repliée, la liste à jour est plus bas
      return Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.checklist_rounded, color: fg.withValues(alpha: 0.6), size: 18),
        const SizedBox(width: 6),
        Flexible(
          child: Text('${widget.data.title.isEmpty ? 'Liste' : widget.data.title} · mise à jour plus bas',
              style: TextStyle(color: fg.withValues(alpha: 0.65), fontSize: 14, fontStyle: FontStyle.italic)),
        ),
      ]);
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 200, maxWidth: 320),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Icon(Icons.checklist_rounded, color: fg, size: 20),
          const SizedBox(width: 6),
          Expanded(
            child: Text(widget.data.title.isEmpty ? 'Liste' : widget.data.title,
                style: TextStyle(color: fg, fontSize: 15.5, fontWeight: FontWeight.w600)),
          ),
          Text('${on.length} / $n', style: TextStyle(color: fg.withValues(alpha: 0.75), fontSize: 12.5)),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 2),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: n == 0 ? 0 : on.length / n,
              minHeight: 4,
              color: fg,
              backgroundColor: fg.withValues(alpha: 0.18),
            ),
          ),
        ),
        for (var i = 0; i < n; i++)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: local ? () => _toggle(i) : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(on.contains(i) ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded, size: 22, color: fg),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.data.items[i].$1,
                    style: TextStyle(
                      color: on.contains(i) ? fg.withValues(alpha: 0.55) : fg,
                      fontSize: 15,
                      decoration: on.contains(i) ? TextDecoration.lineThrough : null,
                      decorationColor: fg.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        if (local)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: fg, visualDensity: VisualDensity.compact),
              onPressed: _edit,
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: const Text('Modifier'),
            ),
          ),
      ]),
    );
  }
}
