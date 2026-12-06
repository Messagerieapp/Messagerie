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
                  if (i == _a.length - 1 && v.trim().isNotEmpty && _a.length < 12) _a.add(TextEditingController());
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
                  : '${widget.network.label} n\'a pas de sondages : il part en message numéroté, on répond par le numéro.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Choix d'un sondage reçu : toucher = voter (WhatsApp, Matrix).
class PollChoices extends StatelessWidget {
  final Msg msg;
  final Color fg;
  const PollChoices({super.key, required this.msg, required this.fg});

  static List<(String, String)> choicesOf(Msg m) {
    final raw = m.preview?['pollA'];
    if (raw == null) return const [];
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
    final q = msg.preview?['pollQ'] ?? '';
    final mine = store.myPollVotes[msg.eventId];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.poll_outlined, color: fg, size: 20),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                q.isEmpty ? 'Sondage' : q,
                style: TextStyle(color: fg, fontSize: 15.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final (id, text) in choicesOf(msg))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: fg,
                side: BorderSide(color: fg.withValues(alpha: mine == id ? 0.9 : 0.4)),
                alignment: Alignment.centerLeft,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: msg.eventId.startsWith('local-')
                  ? null
                  : () async {
                      final ok = await store.votePoll(msg, id);
                      if (context.mounted) toast(context, ok ? 'Vote envoyé : $text' : 'Vote non envoyé (connexion ?)');
                    },
              icon: Icon(mine == id ? Icons.check_circle_rounded : Icons.radio_button_unchecked, size: 18),
              label: Text(text, textAlign: TextAlign.left),
            ),
          ),
      ],
    );
  }
}
