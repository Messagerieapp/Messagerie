import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app.dart';
import '../../core/models.dart';
import '../common/widgets.dart';

/// Joindre quelqu'un : appel (par numéro en priorité), profils sur chaque réseau.

/// Lien vers le profil d'une identité (Facebook, WhatsApp…), quand on peut le deviner.
Uri? profileUrl(RoomInfo room) {
  final net = store.networkOf(room);
  final people = store.otherPeople(room);
  if (people.isEmpty || store.isGroup(room)) return null;
  final local = people.first.split(':').first.substring(1); // ex. meta_1000123, whatsapp_33612345678
  final id = local.contains('_') ? local.substring(local.indexOf('_') + 1) : local;
  switch (net) {
    case Network.messenger:
      return RegExp(r'^\d+$').hasMatch(id) ? Uri.parse('https://www.facebook.com/profile.php?id=$id') : null;
    case Network.whatsapp:
      return RegExp(r'^\d+$').hasMatch(id) ? Uri.parse('https://wa.me/$id') : null;
    case Network.instagram:
      return Uri.parse('https://www.instagram.com/direct/inbox/');
    default:
      return null;
  }
}

String telUri(String number) => 'tel:${number.replaceAll(RegExp(r'[^0-9+]'), '')}';

Future<void> openUrl(BuildContext context, Uri uri) async {
  try {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) toast(context, 'Impossible d\'ouvrir ce lien sur cet appareil');
  } catch (_) {
    if (context.mounted) toast(context, 'Impossible d\'ouvrir ce lien sur cet appareil');
  }
}

/// Bouton « Appeler » : un seul numéro → appel direct ; sinon un menu (numéros puis réseaux).
Future<void> callContact(BuildContext context, Contact c) async {
  final phones = store.phonesOf(c);
  final nets = <(String, Network, Uri)>[];
  for (final r in c.rooms) {
    final u = profileUrl(r);
    final n = store.networkOf(r);
    if (u != null && n != null && n != Network.sms) nets.add(('Appeler sur ${n.label}', n, u));
  }
  if (phones.length == 1 && nets.isEmpty) {
    return openUrl(context, Uri.parse(telUri(phones.first)));
  }
  await showModalBottomSheet(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('Appeler ${c.name}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        for (final p in phones)
          ListTile(
            leading: const CircleAvatar(backgroundColor: Color(0xFF34C759), child: Icon(Icons.call, color: Colors.white)),
            title: Text(p),
            subtitle: const Text('Appel téléphonique'),
            onTap: () {
              Navigator.pop(ctx);
              openUrl(context, Uri.parse(telUri(p)));
            },
          ),
        for (final (label, n, u) in nets)
          ListTile(
            leading: CircleAvatar(backgroundColor: n.color, child: Icon(n.icon, color: Colors.white)),
            title: Text(label),
            subtitle: Text('Ouvre ${n.label} : touche ensuite 📞'),
            onTap: () {
              Navigator.pop(ctx);
              openUrl(context, u);
            },
          ),
        if (phones.isEmpty && nets.isEmpty)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Aucun numéro connu. Ajoute-en un dans la fiche (Modifier).', textAlign: TextAlign.center),
          ),
        TextButton.icon(
          onPressed: () {
            Navigator.pop(ctx);
            showCallHelp(context);
          },
          icon: const Icon(Icons.help_outline, size: 18),
          label: const Text('Comment ça marche ?'),
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
}

/// Petit tutoriel, proposé depuis le menu d'appel (jamais au premier lancement).
void showCallHelp(BuildContext context) {
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Appeler depuis Messagerie'),
      content: const Text(
          '• Si la fiche a un numéro, l\'appel part directement par le téléphone.\n\n'
          '• Sinon, choisis un réseau : l\'appli correspondante s\'ouvre sur la bonne personne, il ne reste qu\'à toucher le combiné.\n\n'
          '• Ajoute ou corrige un numéro dans la fiche du contact : bouton « Modifier » en haut à droite.'),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Compris'))],
    ),
  );
}
