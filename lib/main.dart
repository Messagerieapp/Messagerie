import 'package:flutter/material.dart';

import 'conversation.dart';
import 'store.dart';
import 'widgets.dart';

final store = AppStore();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  store.restore();
  runApp(const MessagerieApp());
}

class MessagerieApp extends StatelessWidget {
  const MessagerieApp({super.key});

  @override
  Widget build(BuildContext context) {
    ThemeData theme(Brightness b) => ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0A7CFF), brightness: b),
          useMaterial3: true,
        );
    return MaterialApp(
      title: 'Messagerie',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      home: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          if (store.restoring) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          return store.loggedIn ? const HomePage() : const LoginPage();
        },
      ),
    );
  }
}

// ---------------- Connexion ----------------

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _server = TextEditingController(text: kDefaultHomeserver);
  final _user = TextEditingController(text: 'louis');
  final _pass = TextEditingController();
  bool _busy = false;
  String? _error;
  bool _showServer = false;

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await store.login(_server.text, _user.text, _pass.text);
    } catch (e) {
      setState(() => _error = e.toString().contains('M_FORBIDDEN')
          ? 'Identifiant ou mot de passe incorrect'
          : e.toString().contains('Invalid')
              ? 'Identifiant ou mot de passe incorrect'
              : 'Connexion impossible : $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const NetworkDotsLogo(),
                const SizedBox(height: 16),
                Text('Messagerie', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
                const SizedBox(height: 4),
                Text('WhatsApp, Messenger et SMS au même endroit',
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 32),
                TextField(
                    controller: _user,
                    decoration: const InputDecoration(labelText: 'Identifiant', border: OutlineInputBorder())),
                const SizedBox(height: 12),
                TextField(
                  controller: _pass,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Mot de passe', border: OutlineInputBorder()),
                  onSubmitted: (_) => _login(),
                ),
                if (_showServer) ...[
                  const SizedBox(height: 12),
                  TextField(
                      controller: _server,
                      decoration: const InputDecoration(labelText: 'Serveur', border: OutlineInputBorder())),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _login,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: _busy
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Se connecter'),
                  ),
                ),
                if (!_showServer)
                  TextButton(
                      onPressed: () => setState(() => _showServer = true), child: const Text('Changer de serveur')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------- Liste des conversations ----------------

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String? _selected;
  String _query = '';
  Network? _filter;
  final Set<String> _picked = {}; // contacts cochés pour un regroupement
  bool _picking = false;

  void _togglePick(String key) => setState(() {
        if (!_picked.remove(key)) _picked.add(key);
        if (_picked.isEmpty) _picking = false;
      });

  void _stopPicking() => setState(() {
        _picking = false;
        _picked.clear();
      });

  Future<void> _merge() async {
    final contacts = _picked.map(store.contactByKey).whereType<Contact>().toList();
    if (contacts.length < 2) return;
    final key = await showDialog<String>(context: context, builder: (_) => MergeDialog(contacts: contacts));
    if (key == null || !mounted) return;
    _stopPicking();
    final c = store.contactByKey(key);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${c?.name ?? 'Contact'} regroupe maintenant ${c?.rooms.length ?? ''} identités')));
    if (MediaQuery.of(context).size.width >= 820) setState(() => _selected = key);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final wide = MediaQuery.of(context).size.width >= 820;
        var contacts = store.contacts;
        if (_filter != null) {
          contacts = contacts.where((c) => c.rooms.any((r) => store.networkOf(r) == _filter)).toList();
        }
        if (_query.isNotEmpty) {
          final q = _query.toLowerCase();
          contacts = contacts.where((c) => c.name.toLowerCase().contains(q)).toList();
        }
        final list = _buildList(context, contacts, wide);
        if (!wide) return list;
        final sel = _selected == null ? null : store.contactByKey(_selected!);
        return Scaffold(
          body: Row(children: [
            SizedBox(width: 360, child: list),
            const VerticalDivider(width: 1),
            Expanded(
              child: sel == null
                  ? const Center(child: Text('Choisis une conversation'))
                  : ConversationView(
                      key: ValueKey(sel.key),
                      contactKey: sel.key,
                      onKeyChanged: (k) => setState(() => _selected = k),
                    ),
            ),
          ]),
        );
      },
    );
  }

  Widget _buildList(BuildContext context, List<Contact> contacts, bool wide) {
    return Scaffold(
      appBar: _picking
          ? AppBar(
              leading: IconButton(icon: const Icon(Icons.close), onPressed: _stopPicking),
              title: Text(_picked.length < 2
                  ? 'Choisis au moins 2 contacts'
                  : '${_picked.length} contacts sélectionnés'),
              actions: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilledButton.icon(
                    onPressed: _picked.length >= 2 ? _merge : null,
                    icon: const Icon(Icons.merge_type),
                    label: const Text('Regrouper'),
                  ),
                ),
              ],
            )
          : AppBar(
        title: const Text('Messages'),
        actions: [
          IconButton(
            tooltip: 'Regrouper des identités en un seul contact',
            icon: const Icon(Icons.group_add_outlined),
            onPressed: () => setState(() => _picking = true),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'logout') store.logout();
            },
            itemBuilder: (_) => const [PopupMenuItem(value: 'logout', child: Text('Se déconnecter'))],
          ),
        ],
      ),
      body: Column(children: [
        if (store.syncError != null)
          MaterialBanner(
            content: Text('Hors ligne : ${store.syncError}. Nouvel essai automatique…'),
            actions: const [SizedBox.shrink()],
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: TextField(
            decoration: const InputDecoration(
              hintText: 'Rechercher',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(24))),
              isDense: true,
            ),
            onChanged: (v) => setState(() => _query = v),
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            children: [
              Padding(
                padding: const EdgeInsets.all(4),
                child: ChoiceChip(
                  label: const Text('Tout'),
                  selected: _filter == null,
                  onSelected: (_) => setState(() => _filter = null),
                ),
              ),
              for (final n in [Network.whatsapp, Network.messenger, Network.sms, Network.instagram])
                Padding(
                  padding: const EdgeInsets.all(4),
                  child: ChoiceChip(
                    avatar: CircleAvatar(backgroundColor: n.color, radius: 6),
                    label: Text(n.label),
                    selected: _filter == n,
                    onSelected: (_) => setState(() => _filter = _filter == n ? null : n),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: !store.initialSyncDone
              ? const Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 12),
                  Text('Chargement des conversations…'),
                ]))
              : contacts.isEmpty
                  ? const Center(child: Text('Aucune conversation'))
                  : ListView.builder(
                      itemCount: contacts.length,
                      itemBuilder: (context, i) {
                        final c = contacts[i];
                        return ContactTile(
                          contact: c,
                          selected: wide && c.key == _selected,
                          picking: _picking,
                          picked: _picked.contains(c.key),
                          onLongPress: () => setState(() {
                            _picking = true;
                            _picked.add(c.key);
                          }),
                          onTap: () {
                            if (_picking) {
                              _togglePick(c.key);
                            } else if (wide) {
                              setState(() => _selected = c.key);
                            } else {
                              Navigator.of(context).push(MaterialPageRoute(
                                  builder: (_) => ConversationPage(contactKey: c.key)));
                            }
                          },
                        );
                      },
                    ),
        ),
      ]),
    );
  }
}

class ContactTile extends StatelessWidget {
  final Contact contact;
  final bool selected;
  final bool picking;
  final bool picked;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  const ContactTile(
      {super.key,
      required this.contact,
      required this.onTap,
      this.onLongPress,
      this.selected = false,
      this.picking = false,
      this.picked = false});

  @override
  Widget build(BuildContext context) {
    final last = contact.lastMsg;
    final lastRoom = last == null ? null : store.rooms[last.roomId];
    final lastNet = lastRoom == null ? null : store.networkOf(lastRoom);
    final networks = contact.rooms.map(store.networkOf).whereType<Network>().toSet();
    final unread = contact.unread;
    return ListTile(
      selected: selected || picked,
      onTap: onTap,
      onLongPress: onLongPress,
      leading: picking
          ? SizedBox(
              width: 52,
              child: Checkbox(value: picked, onChanged: (_) => onTap()),
            )
          : ContactAvatar(name: contact.name, networks: networks),
      title: Text(contact.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: unread > 0 ? FontWeight.bold : FontWeight.normal)),
      subtitle: last == null
          ? null
          : Row(children: [
              if (lastNet != null) ...[
                Icon(Icons.circle, size: 8, color: lastNet.color),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text('${last.mine ? 'Toi : ' : ''}${last.body}', maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ]),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (last != null) Text(formatShortTime(last.ts), style: Theme.of(context).textTheme.bodySmall),
          if (unread > 0) ...[
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                  color: lastNet?.color ?? Theme.of(context).colorScheme.primary,
                  borderRadius: BorderRadius.circular(10)),
              child: Text('$unread', style: const TextStyle(color: Colors.white, fontSize: 12)),
            ),
          ],
        ],
      ),
    );
  }
}

/// Fenêtre de regroupement : nom du contact + aperçu des identités réunies.
class MergeDialog extends StatefulWidget {
  final List<Contact> contacts;
  const MergeDialog({super.key, required this.contacts});
  @override
  State<MergeDialog> createState() => _MergeDialogState();
}

class _MergeDialogState extends State<MergeDialog> {
  late final TextEditingController _name = TextEditingController(text: _suggestName());
  bool _busy = false;

  String _suggestName() {
    final names = widget.contacts.map((c) => c.name).toList();
    final real = names.where((n) => !RegExp(r'^[+\d\s().-]+$').hasMatch(n)).toList();
    if (real.isEmpty) return names.first;
    return real.firstWhere((n) => n.runes.any((r) => r > 127), orElse: () => real.first);
  }

  @override
  Widget build(BuildContext context) {
    final rooms = [for (final c in widget.contacts) ...c.rooms];
    return AlertDialog(
      title: const Text('Regrouper en un seul contact'),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nom du contact', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          Text('Identités réunies (${rooms.length})', style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260),
            child: ListView(shrinkWrap: true, children: [
              for (final r in rooms) IdentityRow(room: r),
            ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  final nav = Navigator.of(context);
                  try {
                    final key = await store.mergeContacts(widget.contacts.map((c) => c.key).toList(), _name.text);
                    nav.pop(key);
                  } catch (e) {
                    if (mounted) setState(() => _busy = false);
                  }
                },
          child: const Text('Regrouper'),
        ),
      ],
    );
  }
}

/// Une ligne « identité » : réseau en couleur + nom sur ce réseau.
class IdentityRow extends StatelessWidget {
  final RoomInfo room;
  final Widget? trailing;
  const IdentityRow({super.key, required this.room, this.trailing});
  @override
  Widget build(BuildContext context) {
    final net = store.networkOf(room) ?? Network.matrix;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(radius: 16, backgroundColor: net.color, child: Icon(net.icon, color: Colors.white, size: 16)),
      title: Text(store.roomName(room), maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(net.label, style: TextStyle(color: net.color, fontWeight: FontWeight.w600)),
      trailing: trailing,
    );
  }
}
