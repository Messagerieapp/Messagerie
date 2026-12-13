import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../../core/matrix_api.dart' show MatrixException;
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

  static String _newPassword() {
    const chars = 'abcdefghjkmnpqrstuvwxyz23456789';
    final r = Random.secure();
    return List.generate(10, (_) => chars[r.nextInt(chars.length)]).join();
  }

  /// « Ajouter quelqu'un » : créer son compte tout de suite, ou lui envoyer une invitation (QR).
  Future<void> _add() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.person_add_alt_1),
            title: const Text('Créer son compte moi-même'),
            subtitle: const Text('Tu choisis son nom, l\'appli donne l\'identifiant et le mot de passe'),
            onTap: () => Navigator.pop(ctx, 'create'),
          ),
          ListTile(
            leading: const Icon(Icons.qr_code_2),
            title: const Text('Lui envoyer une invitation'),
            subtitle: const Text('QR code ou code à 8 lettres, la personne crée son compte'),
            onTap: () => Navigator.pop(ctx, 'invite'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'invite') {
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InvitePage()));
    } else {
      await _create();
    }
    _load();
  }

  /// Identifiant proposé à partir du nom : « Marie Dupont » → « marie.dupont ».
  static String suggestLogin(String name) {
    final n = AppStore.normalize(name).replaceAll(' ', '.');
    return n.replaceAll(RegExp(r'[^a-z0-9._\-]'), '');
  }

  Future<void> _create() async {
    final nameC = TextEditingController();
    final loginC = TextEditingController();
    final passC = TextEditingController(text: _newPassword());
    var loginEdited = false;
    String? error;
    var busy = false;
    final created = await showDialog<(String, String)>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, set) {
        Future<void> go() async {
          final login = loginC.text.trim().toLowerCase();
          final pass = passC.text;
          if (!RegExp(r'^[a-z0-9._\-]{2,32}$').hasMatch(login)) {
            set(() => error = 'Identifiant : 2 à 32 lettres sans accent, chiffres, point ou tiret');
            return;
          }
          if (pass.length < 6) {
            set(() => error = 'Mot de passe : 6 caractères minimum');
            return;
          }
          set(() {
            busy = true;
            error = null;
          });
          try {
            await store.api!.createUser(login, pass, displayName: nameC.text);
            if (ctx.mounted) Navigator.pop(ctx, (login, pass));
          } on MatrixException catch (e) {
            set(() {
              busy = false;
              error = e.status == 409 ? 'Cet identifiant est déjà pris, choisis-en un autre' : 'Création impossible (${e.status})';
            });
          } catch (_) {
            set(() {
              busy = false;
              error = 'Serveur injoignable, réessaie dans un instant';
            });
          }
        }

        return AlertDialog(
          title: const Text('Créer un compte'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: nameC,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Son prénom et nom'),
                onChanged: (v) {
                  if (!loginEdited) set(() => loginC.text = suggestLogin(v));
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: loginC,
                decoration: const InputDecoration(labelText: 'Identifiant'),
                onChanged: (_) => loginEdited = true,
              ),
              const SizedBox(height: 8),
              TextField(
                controller: passC,
                decoration: InputDecoration(
                  labelText: 'Mot de passe',
                  suffixIcon: IconButton(
                    tooltip: 'Nouveau',
                    icon: const Icon(Icons.refresh),
                    onPressed: () => set(() => passC.text = _newPassword()),
                  ),
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.pop(ctx), child: const Text('Annuler')),
            FilledButton(
              onPressed: busy ? null : go,
              child: busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Créer'),
            ),
          ],
        );
      }),
    );
    if (created == null || !mounted) return;
    await _showLogin('Compte créé', created.$1, created.$2);
  }

  /// Identifiant + mot de passe à donner à la personne (copier ou partager en un geste).
  Future<void> _showLogin(String title, String login, String pass) async {
    final server = store.api?.homeserver ?? '';
    final text = 'Ton compte Messagerie\nAdresse : $server\nIdentifiant : $login\nMot de passe : $pass';
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Identifiant : $login'),
          const SizedBox(height: 12),
          SelectableText(pass, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: 2)),
          const SizedBox(height: 12),
          const Text('À donner à la personne : elle s\'en sert pour se connecter, puis relie ses messageries.'),
        ]),
        actions: [
          TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: text));
                toast(ctx, 'Copié');
              },
              child: const Text('Copier')),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
        ],
      ),
    );
  }

  Future<void> _reset(String userId) async {
    final pass = _newPassword();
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
        onPressed: _add,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Ajouter quelqu\'un'),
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
