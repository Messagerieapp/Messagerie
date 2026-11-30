import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'blocked_page.dart';
import 'home_page.dart';

/// La corbeille : les conversations mises de côté. Rien n'est perdu tant qu'on ne vide pas.
/// Une conversation en ressort toute seule si la personne écrit à nouveau.
class TrashPage extends StatelessWidget {
  final ValueChanged<String> onOpen;
  const TrashPage({super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final items = store.trashed;
        final blocked = store.blocked.length;
        return Scaffold(
          appBar: AppBar(title: const Text('Corbeille')),
          bottomNavigationBar: SafeArea(
            child: ListTile(
              leading: const Icon(Icons.block),
              title: Text('Conversations bloquées ($blocked)'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BlockedPage())),
            ),
          ),
          body: items.isEmpty
              ? const Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.delete_outline, size: 48),
                  SizedBox(height: 8),
                  Text('La corbeille est vide'),
                ]))
              : ListView(children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                        'Ces conversations sont cachées, pas effacées. Elles reviennent toutes seules dans ta liste si la personne t\'écrit.',
                        style: Theme.of(context).textTheme.bodyMedium),
                  ),
                  for (final c in items)
                    ContactTile(
                      contact: c,
                      onTap: () {
                        Navigator.pop(context);
                        onOpen(c.key);
                      },
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        TextButton.icon(
                          icon: const Icon(Icons.restore),
                          label: const Text('Restaurer'),
                          onPressed: () async {
                            await store.restoreFromTrash(c.key);
                            if (context.mounted) toast(context, '${c.name} est de retour dans ta liste');
                          },
                        ),
                        PopupMenuButton<String>(
                          onSelected: (v) async {
                            if (v == 'block') return blockContact(context, c);
                            final ok = await confirm(
                              context,
                              'Supprimer définitivement ?',
                              'La conversation avec ${c.name} sera retirée de ton serveur. Elle reste sur ton téléphone dans les applis WhatsApp, Messenger ou SMS d\'origine.',
                              ok: 'Supprimer',
                              danger: true,
                            );
                            if (ok) await store.deleteForever(c);
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(value: 'block', child: Text('Bloquer')),
                            PopupMenuItem(value: 'del', child: Text('Supprimer définitivement')),
                          ],
                        ),
                      ]),
                    ),
                ]),
        );
      },
    );
  }
}
