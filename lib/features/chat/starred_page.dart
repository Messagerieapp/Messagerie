import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'conversation.dart';
import 'floating_note.dart';

/// Messages importants (⭐) de toutes les conversations : les retrouver en un geste.
/// Toucher = ouvrir la conversation sur le message. Sur tous tes appareils.
class StarredPage extends StatelessWidget {
  const StarredPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Messages importants')),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final stars = store.starredIn();
          if (stars.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Aucun message important.\nAppui long sur un message → Important ⭐ pour le retrouver ici.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView.separated(
            itemCount: stars.length,
            separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
            itemBuilder: (context, i) {
              final (id, st) = stars[i];
              final room = store.rooms['${st['r']}'];
              final c = room == null ? null : store.contactByKey(store.contactKeyOf(room));
              return ListTile(
                leading: c != null ? ContactAvatar(contact: c, radius: 22) : const Icon(Icons.star_rounded),
                title: Text(c?.name ?? 'Conversation', maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text('${st['b'] ?? ''}', maxLines: 3, overflow: TextOverflow.ellipsis),
                trailing: Text(formatDay(((st['t'] as num?) ?? 0).toInt()), style: Theme.of(context).textTheme.bodySmall),
                onTap: c == null
                    ? null
                    : () => Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: c.key, jumpTo: id))),
                onLongPress: () async {
                  final m = room?.findMsg(id);
                  final v = await showModalBottomSheet<String>(
                    context: context,
                    showDragHandle: true,
                    builder: (ctx) => SafeArea(
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        if (m != null)
                          ListTile(
                            leading: const Icon(Icons.picture_in_picture_alt_rounded),
                            title: const Text('Garder en mini-fenêtre'),
                            onTap: () => Navigator.pop(ctx, 'float'),
                          ),
                        ListTile(
                          leading: const Icon(Icons.star_outline_rounded),
                          title: const Text('Retirer des importants'),
                          onTap: () => Navigator.pop(ctx, 'unstar'),
                        ),
                      ]),
                    ),
                  );
                  if (v == 'float' && m != null) FloatingNote.show(m);
                  if (v == 'unstar') await store.unstar(id);
                },
              );
            },
          );
        },
      ),
    );
  }
}
