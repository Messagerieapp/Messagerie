import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'blocked_page.dart';
import 'merge.dart';

/// Fiche d'un contact : photo, nom, identités (réseaux), favori, corbeille.
class ContactPage extends StatelessWidget {
  final String contactKey;
  final ValueChanged<String> onKeyChanged;
  const ContactPage({super.key, required this.contactKey, required this.onKeyChanged});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final c = store.contactByKey(contactKey);
        if (c == null) return Scaffold(appBar: AppBar());
        final fav = store.isFavorite(c.key);
        return Scaffold(
          appBar: AppBar(title: const Text('Contact')),
          body: ListView(padding: const EdgeInsets.symmetric(vertical: 16), children: [
            Center(
              child: Stack(children: [
                ContactAvatar(contact: c, radius: 52, showNetworks: false),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: IconButton.filled(
                    tooltip: 'Changer la photo',
                    icon: const Icon(Icons.photo_camera_outlined, size: 18),
                    onPressed: () => _chooseAvatar(context, c),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 12),
            Center(
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _rename(context, c),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(c.name, style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(width: 6),
                    const Icon(Icons.edit_outlined, size: 18),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              _Action(
                icon: fav ? Icons.star_rounded : Icons.star_outline_rounded,
                color: fav ? Colors.amber : null,
                label: fav ? 'Favori' : 'Ajouter aux favoris',
                onTap: () => store.toggleFavorite(c.key),
              ),
              _Action(
                icon: Icons.add_link_rounded,
                label: 'Ajouter une identité',
                onTap: () => _addIdentity(context, c),
              ),
              _Action(
                icon: Icons.delete_outline,
                label: 'Corbeille',
                onTap: () async {
                  final ok = await confirm(context, 'Mettre à la corbeille ?',
                      'La conversation avec ${c.name} sera cachée. Tu pourras la restaurer à tout moment depuis la Corbeille.',
                      ok: 'Mettre à la corbeille');
                  if (!ok) return;
                  await store.moveToTrash(c.key);
                  if (context.mounted) {
                    Navigator.of(context).popUntil((r) => r.isFirst);
                    toast(context, '${c.name} est dans la corbeille');
                  }
                },
              ),
            ]),
            Center(
              child: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                icon: const Icon(Icons.block, size: 18),
                label: const Text('Bloquer (pubs, indésirable)'),
                onPressed: () => blockContact(context, c),
              ),
            ),
            const Divider(height: 24),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('Identités (${c.rooms.length})', style: Theme.of(context).textTheme.titleMedium),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('Toutes ces conversations s\'affichent ensemble sous « ${c.name} ».',
                  style: Theme.of(context).textTheme.bodySmall),
            ),
            for (final r in c.rooms)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: IdentityRow(
                  room: r,
                  trailing: c.rooms.length > 1
                      ? TextButton(
                          onPressed: () async {
                            await store.unlinkRoom(r.id);
                            if (store.contactByKey(c.key) == null) {
                              final other = c.rooms.firstWhere((x) => x.id != r.id);
                              onKeyChanged(store.contactKeyOf(other));
                            }
                            if (context.mounted) toast(context, 'Identité séparée');
                          },
                          child: const Text('Séparer'),
                        )
                      : null,
                ),
              ),
          ]),
        );
      },
    );
  }

  Future<void> _rename(BuildContext context, Contact c) async {
    final ctrl = TextEditingController(text: c.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Renommer'),
        content: TextField(controller: ctrl, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('OK')),
        ],
      ),
    );
    if (name != null) await store.renameContact(c.key, name);
  }

  Future<void> _addIdentity(BuildContext context, Contact c) async {
    final room = await showDialog<RoomInfo>(context: context, builder: (_) => PickRoomDialog(exclude: c));
    if (room != null) await store.linkRoom(c.key, room.id);
  }

  Future<void> _chooseAvatar(BuildContext context, Contact c) async {
    final choices = store.avatarChoices(c);
    final current = store.data.avatars[c.key];
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Photo de profil', style: Theme.of(ctx).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(spacing: 14, runSpacing: 14, children: [
              for (final (net, mxc) in choices)
                _AvatarChoice(
                  selected: current == mxc || (current == null && choices.first.$2 == mxc),
                  label: net.label,
                  color: net.color,
                  child: PlainAvatar(name: c.name, mxc: mxc, radius: 32),
                  onTap: () {
                    store.setAvatar(c.key, mxc);
                    Navigator.pop(ctx);
                  },
                ),
              _AvatarChoice(
                selected: current == 'none',
                label: 'Initiales',
                child: PlainAvatar(name: c.name, radius: 32),
                onTap: () {
                  store.setAvatar(c.key, 'none');
                  Navigator.pop(ctx);
                },
              ),
              _AvatarChoice(
                selected: false,
                label: 'Ma photo',
                child: CircleAvatar(radius: 32, child: Icon(Icons.add_photo_alternate_outlined)),
                onTap: () async {
                  Navigator.pop(ctx);
                  final img = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 512, maxHeight: 512);
                  if (img == null) return;
                  final bytes = await img.readAsBytes();
                  await store.uploadCustomAvatar(c.key, bytes, img.mimeType ?? 'image/jpeg');
                },
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _AvatarChoice extends StatelessWidget {
  final bool selected;
  final String label;
  final Color? color;
  final Widget child;
  final VoidCallback onTap;
  const _AvatarChoice({required this.selected, required this.label, required this.child, required this.onTap, this.color});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: selected ? Theme.of(context).colorScheme.primary : Colors.transparent, width: 3),
          ),
          child: child,
        ),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class _Action extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  const _Action({required this.icon, required this.label, required this.onTap, this.color});
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 110,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Column(children: [
            Icon(icon, color: color ?? Theme.of(context).colorScheme.primary),
            const SizedBox(height: 4),
            Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelMedium),
          ]),
        ),
      ),
    );
  }
}
