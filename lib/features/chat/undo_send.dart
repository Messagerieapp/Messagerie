import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app.dart';

/// Durées proposées dans Réglages › Annuler un envoi.
const undoSendChoices = {
  '0': 'Jamais (envoi immédiat)',
  '3': '3 secondes',
  '5': '5 secondes',
  '10': '10 secondes',
  '20': '20 secondes',
};

/// « Envoi dans 4 s · Annuler », au-dessus de la zone d'écriture, sous le pouce.
class UndoSendBar extends StatefulWidget {
  final HeldMsg held;
  final Color color;
  final VoidCallback onUndo;
  const UndoSendBar({super.key, required this.held, required this.color, required this.onUndo});

  @override
  State<UndoSendBar> createState() => _UndoSendBarState();
}

class _UndoSendBarState extends State<UndoSendBar> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.held.due.difference(DateTime.now()).inMilliseconds;
    final secs = left <= 0 ? 0 : (left / 1000).ceil();
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.schedule_send_outlined, size: 18, color: widget.color),
          const SizedBox(width: 8),
          Expanded(child: Text(secs == 0 ? 'Envoi…' : 'Envoi dans $secs s')),
          TextButton.icon(
            onPressed: widget.onUndo,
            icon: const Icon(Icons.undo_rounded, size: 18),
            label: const Text('Annuler', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }
}
