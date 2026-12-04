import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'invite_page.dart';

/// Les personnes qui utilisent ton serveur (administrateur seulement) :
/// inviter quelqu'un, ou remettre un mot de passe oublié.
class MembersPage extends StatefulWidget {
  const MembersPage({super.key});
  @override
  State<MembersPage> createState() => _MembersPageState();
}

class _MembersPageState extends State<MembersPage> {
  List<Map<String, dynamic>>? _users;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await store.api!.listUsers();
      // les comptes techniques des passerelles (whatsapp_…, meta_…) ne sont pas des personnes
      final people = all.where((u) {
        final local = (u['name'] as String).split(':').first.substring(1);
        return !RegExp(r'^(whatsapp|gmessages|meta|facebook|instagram|signal|telegram)').hasMatch(local) &&
            !local.endsWith('bot');
      }).toList();
      if (mounted) setState(() => _users = people);
    } catch (e) {
      if (mounted) setState(() => _error = 'Liste indisponible (réservé au compte administrateur).');
    }
  }

  Future<void> _reset(String userId) async {
    const chars = 'abcdefghjkmnpqrstuvwxyz23456789';
    final r = Random.secure();
    final pass = List.generate(10, (_) => chars[r.nextInt(chars.length)]).join();
    final ok = await confirm(context, 'Nouveau mot de passe ?',
        'Un nouveau mot de passe va être créé pour $userId. L\'ancien ne marchera plus.', ok: 'Créer');
    if (!ok) return;
    try {
      await store.api!.resetPassword(userId, pass);
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Nouveau mot de passe'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Identifiant : ${userId.split(':').first.substring(1)}'),
            const SizedBox(height: 12),
            SelectableText(pass, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: 2)),
          ]),
          actions: [
            TextButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: pass));
                  toast(ctx, 'Copié');
                },
                child: const Text('Copier')),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
    } catch (_) {
      if (mounted) toast(context, 'Impossible de changer le mot de passe');
    }
  }

  @override
  Widget build(BuildContext context) {
    final users = _users;
    return Scaffold(
      appBar: AppBar(title: const Text('Personnes')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InvitePage())).then((_) => _load()),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Inviter quelqu\'un'),
      ),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
          : users == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(children: [
                  for (final u in users)
                    ListTile(
                      leading: PlainAvatar(name: (u['displayname'] as String?) ?? u['name'] as String, radius: 20),
                      title: Text((u['displayname'] as String?) ?? (u['name'] as String)),
                      subtitle: Text(u['name'] as String),
                      trailing: u['name'] == store.myUserId
                          ? const Text('Toi')
                          : TextButton(onPressed: () => _reset(u['name'] as String), child: const Text('Mot de passe oublié')),
                    ),
                  const SizedBox(height: 90),
                ]),
    );
  }
}
