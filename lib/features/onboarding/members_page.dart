import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../../core/matrix_api.dart' show MatrixException;
import '../common/widgets.dart';
import 'invite_page.dart';

/// Les personnes qui utilisent ton serveur (administrateur seulement) :
/// la liste complète, inviter quelqu'un, et tout gérer en touchant une personne
/// (nom, mot de passe, appareils, blocage, suppression). Ne donne jamais accès à ses conversations.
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
      final people = await store.api!.listUsers();
      // moi d'abord, puis par nom, le compte technique en dernier
      int rank(Map<String, dynamic> u) => u['name'] == store.myUserId ? 0 : (_technical(u) ? 2 : 1);
      people.sort((a, b) {
        final r = rank(a).compareTo(rank(b));
        return r != 0 ? r : _name(a).toLowerCase().compareTo(_name(b).toLowerCase());
      });
      if (mounted) setState(() {
        _users = people;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      final denied = e is MatrixException && e.status == 403;
      // la liste déjà affichée reste, même si le serveur ne répond plus
      if (_users != null) {
        toast(context, 'Liste pas à jour : serveur injoignable');
      } else {
        setState(() => _error = denied ? 'Réservé au compte administrateur.' : 'Serveur injoignable pour l\'instant.');
      }
    }
  }

  static String _login(Map<String, dynamic> u) => (u['name'] as String).split(':').first.substring(1);
  static String _name(Map<String, dynamic> u) {
    final n = (u['displayname'] as String?)?.trim() ?? '';
    return n.isEmpty ? _login(u) : n;
  }

  /// Le compte qui envoie les messages « Nouvelle version » : pas une personne, on n'y touche pas.
  static bool _technical(Map<String, dynamic> u) => _login(u) == 'messagerie';
  static bool _yes(Object? v) => v == true || v == 1;

  static String _date(Object? ms) {
    if (ms is! num || ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year}';
  }

  /// « Vu aujourd'hui », « Vu hier », « Vu le 03/12/2026 », « Jamais connecté ».
  static String _seen(Map<String, dynamic> u) {
    final ms = u['last_seen_ts'];
    if (ms is! num || ms <= 0) return 'Jamais connecté';
    final d = DateTime.fromMillisecondsSinceEpoch(ms.toInt()), now = DateTime.now();
    final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
    return days <= 0 ? 'Vu aujourd\'hui' : days == 1 ? 'Vu hier' : 'Vu le ${_date(ms)}';
  }

  /// Toutes les actions sur une personne, au même endroit.
  Future<void> _manage(Map<String, dynamic> u) async {
    final id = u['name'] as String, name = _name(u), locked = _yes(u['locked']);
    final red = Theme.of(context).colorScheme.error;
    final created = _date(u['creation_ts']);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        Widget row(String key, IconData icon, String title, String sub, {Color? color}) => ListTile(
              leading: Icon(icon, color: color),
              title: Text(title, style: TextStyle(color: color)),
              subtitle: Text(sub),
              onTap: () => Navigator.pop(ctx, key),
            );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                leading: PlainAvatar(name: name, radius: 20),
                title: Text(name, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(['Identifiant : ${_login(u)}', if (created.isNotEmpty) 'créé le $created'].join(', ')),
              ),
              const Divider(height: 8),
              row('rename', Icons.edit_outlined, 'Changer son nom', 'Le nom que les autres voient'),
              row('password', Icons.key_outlined, 'Nouveau mot de passe', 'Si la personne l\'a oublié'),
              row('devices', Icons.phonelink_erase, 'Déconnecter ses appareils', 'Téléphone perdu ou volé'),
              locked
                  ? row('unlock', Icons.lock_open, 'Débloquer le compte', 'La personne retrouve tout comme avant')
                  : row('lock', Icons.lock_outline, 'Bloquer le compte', 'Rien n\'est effacé, tu peux débloquer quand tu veux'),
              row('delete', Icons.delete_outline, 'Supprimer le compte', 'Définitif', color: red),
              const SizedBox(height: 8),
            ]),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    final api = store.api!;
    switch (action) {
      case 'rename':
        final n = await _askName(name);
        if (n != null && n != name) await _run(() => api.renameUser(id, n), 'Nom changé');
      case 'password':
        await _reset(id);
      case 'devices':
        if (await confirm(context, 'Déconnecter $name ?',
            'Tous ses appareils seront déconnectés. Il faudra remettre le mot de passe pour revenir.', ok: 'Déconnecter')) {
          await _run(() => api.disconnectUser(id), 'Appareils déconnectés');
        }
      case 'lock':
        if (await confirm(context, 'Bloquer $name ?',
            'La personne ne pourra plus se servir de l\'appli tant que tu ne l\'as pas débloquée. Rien n\'est effacé.', ok: 'Bloquer')) {
          await _run(() => api.lockUser(id, true), 'Compte bloqué');
        }
      case 'unlock':
        await _run(() => api.lockUser(id, false), 'Compte débloqué');
      case 'delete':
        if (await _confirmDelete(name, _login(u))) await _run(() => api.deleteUser(id), 'Compte supprimé');
    }
  }

  /// Lance une action, dit si elle a marché, et recharge la liste.
  Future<void> _run(Future<void> Function() action, String done) async {
    String msg;
    try {
      await action();
      msg = done;
    } on MatrixException catch (e) {
      msg = 'Le serveur a refusé (${e.status})';
    } catch (_) {
      msg = 'Serveur injoignable, réessaie dans un instant';
    }
    if (!mounted) return;
    toast(context, msg);
    await _load();
  }

  Future<String?> _askName(String current) async {
    final c = TextEditingController(text: current);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Changer son nom'),
        content: TextField(
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Enregistrer')),
        ],
      ),
    );
    return r == null || r.isEmpty ? null : r;
  }

  /// Suppression : il faut retaper l'identifiant, pour ne jamais supprimer quelqu'un par erreur.
  Future<bool> _confirmDelete(String name, String login) async {
    final c = TextEditingController();
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Supprimer $name ?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('C\'est définitif : le compte est fermé et l\'identifiant « $login » ne pourra plus servir. '
                'Pour une simple pause, choisis plutôt « Bloquer ».'),
            const SizedBox(height: 14),
            TextField(controller: c, autocorrect: false, decoration: InputDecoration(labelText: 'Tape $login pour confirmer')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: c,
            builder: (_, v, __) => FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error),
              onPressed: v.text.trim().toLowerCase() == login ? () => Navigator.pop(ctx, true) : null,
              child: const Text('Supprimer'),
            ),
          ),
        ],
      ),
    );
    return r == true;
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

  static String _count(int n) => '$n compte${n > 1 ? 's' : ''}. Touche une personne pour gérer le sien.';

  Widget _tile(Map<String, dynamic> u) {
    final me = u['name'] == store.myUserId, tech = _technical(u), locked = _yes(u['locked']);
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      leading: PlainAvatar(name: _name(u), radius: 20),
      title: Text(_name(u)),
      subtitle: Text(tech
          ? 'Compte technique (annonce les nouvelles versions)'
          : [
              _login(u),
              if (_yes(u['admin'])) 'Administrateur',
              if (locked) 'Bloqué' else if (!me) _seen(u),
            ].join(' · ')),
      trailing: me
          ? const Text('Toi')
          : tech
              ? null
              : Icon(locked ? Icons.lock_outline : Icons.chevron_right, color: locked ? scheme.error : scheme.onSurfaceVariant),
      onTap: me || tech ? null : () => _manage(u),
    );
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
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(padding: const EdgeInsets.all(16), child: Text(_error!, textAlign: TextAlign.center)),
                TextButton(
                    onPressed: () {
                      setState(() => _error = null);
                      _load();
                    },
                    child: const Text('Réessayer')),
              ]),
            )
          : users == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Text(_count(users.where((u) => !_technical(u)).length),
                        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  ),
                  for (final u in users) _tile(u),
                  const SizedBox(height: 90),
                ]),
    );
  }
}
