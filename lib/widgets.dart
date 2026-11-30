import 'package:flutter/material.dart';

import 'store.dart';

String _two(int n) => n.toString().padLeft(2, '0');

String formatShortTime(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) return '${_two(d.hour)}:${_two(d.minute)}';
  final yesterday = now.subtract(const Duration(days: 1));
  if (d.year == yesterday.year && d.month == yesterday.month && d.day == yesterday.day) return 'Hier';
  if (now.difference(d).inDays < 7) return const ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'][d.weekday - 1];
  return '${_two(d.day)}/${_two(d.month)}';
}

String formatTime(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

String formatDay(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) return "Aujourd'hui";
  final y = now.subtract(const Duration(days: 1));
  if (d.year == y.year && d.month == y.month && d.day == y.day) return 'Hier';
  const months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
  return '${d.day} ${months[d.month - 1]}${d.year != now.year ? ' ${d.year}' : ''}';
}

String initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts[0].characters.first.toUpperCase();
  return (parts[0].characters.first + parts[1].characters.first).toUpperCase();
}

/// Avatar avec initiales et une pastille de couleur par réseau disponible.
class ContactAvatar extends StatelessWidget {
  final String name;
  final Set<Network> networks;
  final double radius;
  const ContactAvatar({super.key, required this.name, required this.networks, this.radius = 24});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final nets = networks.toList()..sort((a, b) => a.index.compareTo(b.index));
    return SizedBox(
      width: radius * 2 + 4,
      height: radius * 2 + 4,
      child: Stack(clipBehavior: Clip.none, children: [
        CircleAvatar(
          radius: radius,
          backgroundColor: scheme.secondaryContainer,
          child: Text(initials(name), style: TextStyle(color: scheme.onSecondaryContainer, fontWeight: FontWeight.w600)),
        ),
        Positioned(
          right: -2,
          bottom: -2,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final n in nets)
                Container(
                  width: 14,
                  height: 14,
                  margin: const EdgeInsets.only(left: 1),
                  decoration: BoxDecoration(
                    color: n.color,
                    shape: BoxShape.circle,
                    border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
                  ),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

class NetworkDotsLogo extends StatelessWidget {
  const NetworkDotsLogo({super.key});
  @override
  Widget build(BuildContext context) {
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      for (final n in [Network.messenger, Network.whatsapp, Network.sms])
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: n.color, borderRadius: BorderRadius.circular(14)),
          child: Icon(n.icon, color: Colors.white),
        ),
    ]);
  }
}
