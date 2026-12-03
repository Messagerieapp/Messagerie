import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'updater.dart';

/// Notes de version : l'historique des nouveautés (le même texte que le message du compte Messagerie),
/// la plus récente en haut.
class ReleaseNote {
  final String version;
  final List<String> lines;
  const ReleaseNote(this.version, this.lines);
}

/// Lit les sections « ## 2.9.44 » suivies de lignes « - … ».
List<ReleaseNote> parseReleaseNotes(String md) {
  final out = <ReleaseNote>[];
  ReleaseNote? cur;
  for (final raw in md.split('\n')) {
    final l = raw.trim();
    if (l.startsWith('## ')) {
      cur = ReleaseNote(l.substring(3).trim(), []);
      out.add(cur);
    } else if (cur != null && l.startsWith('- ')) {
      cur.lines.add(l.substring(2).trim());
    }
  }
  return out.where((n) => n.lines.isNotEmpty).toList();
}

class ReleaseNotesPage extends StatelessWidget {
  const ReleaseNotesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Notes de version')),
      body: FutureBuilder<String>(
        future: rootBundle.loadString('.controle/NOUVEAUTES.md'),
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          final notes = parseReleaseNotes(snap.data ?? '');
          if (notes.isEmpty) return const Center(child: Text('Pas de notes de version.'));
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              for (final n in notes)
                Card(
                  elevation: 0,
                  color: scheme.surfaceContainerLow,
                  margin: const EdgeInsets.only(bottom: 12),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Text('Version ${n.version}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                        if (n.version == Updater.current) ...[
                          const SizedBox(width: 8),
                          Text('installée', style: TextStyle(fontSize: 13, color: scheme.primary)),
                        ],
                      ]),
                      const SizedBox(height: 6),
                      for (final l in n.lines)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Text('•  ', style: TextStyle(fontSize: 15)),
                            Expanded(child: Text(l, style: const TextStyle(fontSize: 15))),
                          ]),
                        ),
                    ]),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
