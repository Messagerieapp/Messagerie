import 'package:flutter/material.dart';
import '../../core/app.dart';

/// Rappel « Anniversaire de X aujourd'hui » : toucher ouvre la conversation,
/// glisser (vers la droite ou la gauche) ou toucher ✕ l'efface pour la journée, sur tous les appareils.
class BirthdayBanner extends StatelessWidget {
  final Contact contact;
  final VoidCallback onOpen;
  final double emojiSize;
  const BirthdayBanner({super.key, required this.contact, required this.onOpen, this.emojiSize = 26});

  void _dismiss(BuildContext context) {
    final key = contact.key;
    store.dismissBirthday(key);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text('Rappel effacé pour aujourd\'hui (${contact.name})'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(label: 'Annuler', onPressed: () => store.undoBirthday(key)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget bg(Alignment a) => Container(
      color: scheme.primary.withValues(alpha: 0.12),
      alignment: a,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_rounded, color: scheme.primary),
          const SizedBox(width: 6),
          Text('C\'est fait', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600)),
        ],
      ),
    );
    return Dismissible(
      key: ValueKey('bday-${contact.key}'),
      background: bg(Alignment.centerLeft),
      secondaryBackground: bg(Alignment.centerRight),
      onDismissed: (_) => _dismiss(context),
      child: ListTile(
        leading: Text('🎉', style: TextStyle(fontSize: emojiSize)),
        title: Text('Anniversaire de ${contact.name} aujourd\'hui'),
        subtitle: const Text('Touche pour lui écrire · glisse pour effacer'),
        onTap: onOpen,
        trailing: IconButton(
          tooltip: 'Effacer le rappel',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
          onPressed: () => _dismiss(context),
        ),
      ),
    );
  }
}
