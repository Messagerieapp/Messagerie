import 'package:flutter/material.dart';

import '../../core/app.dart';

/// Couleurs des participants d'un groupe : chacun a la sienne, toujours la même,
/// jamais celle de mes propres bulles. On peut en choisir une autre (appui sur le nom).
const senderPalette = <int>[
  0xFFFF9F0A,
  0xFF30D158,
  0xFFBF5AF2,
  0xFFFF375F,
  0xFF64D2FF,
  0xFFFFD60A,
  0xFF5E5CE6,
  0xFFFF453A,
  0xFF0A84FF,
  0xFFAC8E68,
  0xFF32ADE6,
  0xFFFF6482,
];

double _dist(Color a, Color b) => ((a.r - b.r).abs() + (a.g - b.g).abs() + (a.b - b.b).abs());

int _hash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

/// Couleur d'un participant dans un salon de groupe.
Color senderColor(RoomInfo room, String userId, Color mine) {
  final chosen = store.data.senderColors[userId];
  if (chosen != null) return Color(chosen);
  // couleurs libres : ni la mienne, ni celles choisies à la main pour les autres membres
  final members = {...room.displayNames.keys, ...room.knownMembers}
    ..remove(store.myUserId)
    ..removeWhere((u) => store.data.senderColors.containsKey(u));
  final taken = {
    for (final u in {...room.displayNames.keys, ...room.knownMembers}) store.data.senderColors[u],
  }..remove(null);
  final free = [
    for (final c in senderPalette)
      if (_dist(Color(c), mine) > 0.35 && !taken.contains(c)) c,
  ];
  final pool = free.isEmpty ? senderPalette : free;
  final sorted = members.toList()..sort();
  var i = sorted.indexOf(userId);
  if (i < 0) i = _hash(userId) % pool.length;
  return Color(pool[(i + _hash(room.id)) % pool.length]);
}

/// Petit choix de couleur pour une personne (appui sur son nom dans une bulle).
Future<void> pickSenderColor(BuildContext context, RoomInfo room, String userId, Color mine) async {
  final name = store.senderName(room, userId);
  final current = senderColor(room, userId, mine);
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Couleur des bulles de $name', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 16),
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final c in senderPalette)
                  GestureDetector(
                    onTap: () {
                      store.setSenderColor(userId, c);
                      Navigator.pop(ctx);
                    },
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: current.toARGB32() == c ? Border.all(color: Theme.of(ctx).colorScheme.onSurface, width: 3) : null,
                      ),
                    ),
                  ),
              ],
            ),
            if (store.data.senderColors.containsKey(userId)) ...[
              const SizedBox(height: 12),
              TextButton(
                onPressed: () {
                  store.setSenderColor(userId, null);
                  Navigator.pop(ctx);
                },
                child: const Text('Couleur automatique'),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
