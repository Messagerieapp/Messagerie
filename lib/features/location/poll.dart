import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';

/// « + » → Sondage : une question et 2 à 12 choix.
Future<void> createPoll(BuildContext context, RoomInfo room) async {
  final net = store.networkOf(room) ?? Network.matrix;
  final res = await Navigator.of(context).push<(String, List<String>, bool)>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => _PollEditor(network: net)),
  );
  if (res == null || !context.mounted) return;
  try {
    await store.sendPoll(room, res.$1, res.$2, multiple: res.$3);
  } catch (_) {
    if (context.mounted) toast(context, 'Sondage non envoyé (connexion ?). Réessaie.');
  }
}

class _PollEditor extends StatefulWidget {
  final Network network;
  const _PollEditor({required this.network});
  @override
  State<_PollEditor> createState() => _PollEditorState();
}

class _PollEditorState extends State<_PollEditor> {
  final _q = TextEditingController();
  final _a = [TextEditingController(), TextEditingController()];
  bool _multiple = false;

  @override
  void dispose() {
    _q.dispose();
    for (final c in _a) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _ready => _q.text.trim().isNotEmpty && _a.where((c) => c.text.trim().isNotEmpty).length >= 2;

  @override
  Widget build(BuildContext context) {
    final native = AppStore.nativePoll(widget.network);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sondage'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _ready
                  ? () => Navigator.pop(context, (_q.text, [for (final c in _a) c.text], _multiple))
                  : null,
              child: const Text('Envoyer'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _q,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Question', border: OutlineInputBorder()),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < _a.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TextField(
                controller: _a[i],
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Choix ${i + 1}',
                  border: const OutlineInputBorder(),
                  suffixIcon: _a.length > 2
                      ? IconButton(
                          tooltip: 'Retirer',
                          icon: const Icon(Icons.close),
                          onPressed: () => setState(() => _a.removeAt(i).dispose()),
                        )
                      : null,
                ),
                onChanged: (v) {
                  // le dernier choix rempli : une ligne de plus apparaît (comme WhatsApp)
                  if (i == _a.length - 1 && v.trim().isNotEmpty && _a.length < (native ? 12 : 10))
                    _a.add(TextEditingController());
                  setState(() {});
                },
              ),
            ),
          if (native)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Plusieurs réponses possibles'),
              value: _multiple,
              onChanged: (v) => setState(() => _multiple = v),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              native
                  ? 'Envoyé comme un vrai sondage ${widget.network.label}.'
                  : '${widget.network.label} n\'a pas de sondages : il part en message numéroté ; dans Messagerie on coche, ailleurs on réagit 1️⃣ 2️⃣…',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Sondage dans la conversation, façon WhatsApp : on coche un choix (pas de message envoyé),
/// le nombre de votes et une barre s'affichent ; recocher retire le vote.
/// Vrai sondage (WhatsApp, Matrix) : vote du réseau. Sondage en texte (Messenger…) : réaction 1️⃣ 2️⃣….
class PollChoices extends StatelessWidget {
  final Msg msg;
  final Color fg;
  const PollChoices({super.key, required this.msg, required this.fg});

  static bool isPoll(Msg m) => m.preview?['pollA'] != null || (!m.deleted && AppStore.textPoll(m.body) != null);

  /// (identifiant, texte) de chaque choix.
  static List<(String, String)> choicesOf(Msg m) {
    final raw = m.preview?['pollA'];
    if (raw == null) {
      final t = AppStore.textPoll(m.body);
      return t == null ? const [] : [for (var i = 0; i < t.$2.length; i++) ('${i + 1}', t.$2[i])];
    }
    try {
      return [
        for (final c in jsonDecode(raw) as List)
          if (c is List && c.length == 2) ('${c[0]}', '${c[1]}'),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    final native = msg.preview?['pollA'] != null;
    final q = native ? (msg.preview?['pollQ'] ?? '') : (AppStore.textPoll(msg.body)?.$1 ?? '');
    final multiple = native && int.tryParse(msg.preview?['pollMax'] ?? '') != null;
    final room = store.rooms[msg.roomId];
    final choices = choicesOf(msg);
    // qui a coché quoi
    final votes = <String, Set<String>>{};
    if (room != null) {
      if (native) {
        votes.addAll(room.pollVotes(msg.eventId));
      } else {
        final r = room.reactionsFor(msg.eventId);
        for (var i = 0; i < choices.length; i++) {
          votes['${i + 1}'] = (r[AppStore.keycaps[i]]?.keys ?? const <String>[]).toSet();
        }
      }
    }
    final mine = store.myPollChoices(msg);
    final voters = votes.values.expand((v) => v).toSet().length;
    final top = votes.values.fold<int>(0, (m, v) => v.length > m ? v.length : m);
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(Icons.poll_outlined, color: fg, size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  q.isEmpty ? 'Sondage' : q,
                  style: TextStyle(color: fg, fontSize: 15.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              multiple ? 'Plusieurs choix possibles' : 'Un seul choix',
              style: TextStyle(color: fg.withValues(alpha: 0.7), fontSize: 12),
            ),
          ),
          for (final (id, text) in choices)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: msg.eventId.startsWith('local-')
                  ? null
                  : () async {
                      final ok = await store.votePoll(msg, id, multiple: multiple);
                      if (!ok && context.mounted) toast(context, 'Vote non envoyé (connexion ?)');
                    },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      mine.contains(id)
                          ? (multiple ? Icons.check_box_rounded : Icons.check_circle_rounded)
                          : (multiple ? Icons.check_box_outline_blank_rounded : Icons.radio_button_unchecked),
                      size: 22,
                      color: fg,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(text, style: TextStyle(color: fg, fontSize: 15)),
                              ),
                              if ((votes[id]?.length ?? 0) > 0)
                                Text(
                                  '${votes[id]!.length}',
                                  style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w600),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: top == 0 ? 0 : (votes[id]?.length ?? 0) / top,
                              minHeight: 5,
                              color: fg,
                              backgroundColor: fg.withValues(alpha: 0.18),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (voters > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '$voters vote${voters > 1 ? 's' : ''}',
                style: TextStyle(color: fg.withValues(alpha: 0.7), fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}
