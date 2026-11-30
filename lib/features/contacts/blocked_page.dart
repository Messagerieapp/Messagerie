import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'home_page.dart';

/// Conversations bloquées : elles ne reviennent jamais dans la liste et ne notifient jamais.
class BlockedPage extends StatelessWidget {
  const BlockedPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final items = store.blocked;
        return Scaffold(
          appBar: AppBar(title: const Text('Conversations bloquées')),
          body: items.isEmpty
              ? const Center(child: Text('Aucune conversation bloquée'))
              : ListView(children: [
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Ces conversations restent cachées, même si elles t\'écrivent, et ne te notifient jamais.'),
                  ),
                  for (final c in items)
                    ContactTile(
                      contact: c,
                      onTap: () {},
                      trailing: TextButton(
                        onPressed: () async {
                          final ok = await confirm(context, 'Débloquer ${c.name} ?',
                              'La conversation reviendra dans ta liste et pourra de nouveau te notifier.',
                              ok: 'Débloquer');
                          if (ok) await store.unblock(c.key);
                        },
                        child: const Text('Débloquer'),
                      ),
                    ),
                ]),
        );
      },
    );
  }
}

Future<void> blockContact(BuildContext context, Contact c) async {
  final ok = await confirm(
    context,
    'Bloquer ${c.name} ?',
    'Cette conversation disparaît de ta liste et ne te notifiera plus jamais, même si elle t\'écrit. '
        'Tu la retrouveras dans Réglages → Conversations bloquées.',
    ok: 'Bloquer',
    danger: true,
  );
  if (!ok) return;
  await store.block(c.key);
  if (context.mounted) {
    Navigator.of(context).popUntil((r) => r.isFirst);
    toast(context, '${c.name} est bloqué');
  }
}
