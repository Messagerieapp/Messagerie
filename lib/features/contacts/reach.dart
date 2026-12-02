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

/// Numéro appelé par défaut : celui de l'identité SMS, sinon celui de WhatsApp, sinon celui de la fiche s'il est seul.
String? defaultCallNumber(Contact c) {
  String? num(String? s) {
    if (s == null) return null;
    final t = s.replaceAll(RegExp(r'[\s.\-()\u200e\u200f\u202a-\u202e\u2066-\u2069]'), '');
    return RegExp(r'^\+?\d{8,15}$').hasMatch(t) ? t : null;
  }

  final single = c.rooms.where((r) => !store.isGroup(r)).toList();
  final sms = single.where((r) => store.networkOf(r) == Network.sms);
  for (final r in sms) {
    final n = num(store.roomName(r)) ?? num(r.bridgeChannelName) ?? num(r.bridgeChannel);
    if (n != null) return n;
  }
  final cardPhones = store.cardList(c.key, 'phones').map((p) => num('${p['v']}')).whereType<String>().toList();
  // identité SMS sans numéro lisible : le numéro de la fiche
  if (sms.isNotEmpty && cardPhones.isNotEmpty) return cardPhones.first;
  final whatsapp = single.where((r) => store.networkOf(r) == Network.whatsapp).toList();
  for (final r in whatsapp) {
    final n = num(store.roomName(r)) ?? num(r.bridgeChannelName);
    if (n != null) return n;
  }
  // le numéro WhatsApp est tiré de l'identifiant de la personne : il arrive en dernier dans la liste
  final all = store.phonesOf(c);
  if (whatsapp.isNotEmpty && all.isNotEmpty) return num(all.last) ?? all.last;
  if (cardPhones.isNotEmpty) return cardPhones.first;
  return all.length == 1 ? num(all.first) : null;
}

/// Bouton téléphone : appelle directement le numéro SMS (ou WhatsApp) ; appui long ou aucun numéro : tous les choix.
Future<void> callContact(BuildContext context, Contact c, {bool choose = false}) async {
  if (!choose) {
    final n = defaultCallNumber(c);
    if (n != null) return openUrl(context, Uri.parse(telUri(n)));
  }
  final phones = store.phonesOf(c);
  final nets = <(String, Network, Uri)>[];
  for (final r in c.rooms) {
    final u = profileUrl(r);
    final n = store.networkOf(r);
    if (u != null && n != null && n != Network.sms) nets.add(('Appeler sur ${n.label}', n, u));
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
