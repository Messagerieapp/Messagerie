import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../ai/ai_access_page.dart';
import '../common/widgets.dart';
import '../contacts/blocked_page.dart';
import '../desktop/desktop.dart';
import '../networks/networks_page.dart';
import '../notifications/notifications.dart';
import '../onboarding/members_page.dart';

/// Réglages. Ils sont enregistrés sur ton serveur : identiques sur le téléphone et le PC.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final _gif = TextEditingController(text: store.settings.gifApiKey ?? '');
  bool? _bg;
  bool _admin = false;

  @override
  void initState() {
    super.initState();
    store.api?.isAdmin().then((v) {
      if (mounted) setState(() => _admin = v);
    });
    if (Notifications.isAndroid) {
      Notifications.instance.backgroundEnabled().then((v) => setState(() => _bg = v));
    }
  }

  Future<void> _save() async {
    try {
      await store.saveSettings();
    } catch (_) {
      if (mounted) toast(context, 'Enregistrement impossible, réessaie quand tu seras connecté');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = store.settings;
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => Scaffold(
        appBar: AppBar(title: const Text('Réglages')),
        body: ListView(children: [
          const _Section('Couleurs'),
          RadioGroup<String>(
            groupValue: s.colorMode,
            onChanged: (v) {
              s.colorMode = v!;
              _save();
            },
            child: const Column(children: [
              RadioListTile(value: 'network', title: Text('Suivre le réseau'), subtitle: Text('Vert WhatsApp, bleu Messenger, gris SMS…')),
              RadioListTile(value: 'custom', title: Text('Ma couleur'), subtitle: Text('Pour mes messages et le bouton Envoyer')),
            ]),
          ),
          if (s.colorMode == 'custom')
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Wrap(spacing: 10, runSpacing: 10, children: [
                for (final c in AppSettings.palette)
                  InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      s.customColor = c;
                      _save();
                    },
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Color(c),
                        shape: BoxShape.circle,
                        border: Border.all(color: s.customColor == c ? scheme.onSurface : Colors.transparent, width: 3),
                      ),
                    ),
                  ),
              ]),
            ),
          const _Section('Favoris'),
          RadioGroup<String>(
            groupValue: s.favoritesMode,
            onChanged: (v) {
              s.favoritesMode = v!;
              _save();
            },
            child: const Column(children: [
              RadioListTile(value: 'bubbles', title: Text('En ronds en haut de la liste')),
              RadioListTile(value: 'tab', title: Text('Dans un onglet « Favoris »')),
              RadioListTile(value: 'off', title: Text('Ne pas afficher')),
            ]),
          ),
          const _Section('Contacts'),
          SwitchListTile(
            title: const Text('Proposer des regroupements'),
            subtitle: const Text('« Loïc (WhatsApp) et Loïc M. (Messenger) : même personne ? »'),
            value: s.suggestions,
            onChanged: (v) {
              s.suggestions = v;
              if (v) store.data.dismissed.clear();
              _save();
            },
          ),
          ListTile(
            leading: const Icon(Icons.block),
            title: Text('Conversations bloquées (${store.blocked.length})'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BlockedPage())),
          ),
          if (Notifications.isAndroid) ...[
            const _Section('Notifications'),
            SwitchListTile(
              title: const Text('Recevoir les messages appli fermée'),
              subtitle: const Text('Garde une connexion légère avec ton serveur, comme WhatsApp'),
              value: _bg ?? false,
              onChanged: (v) async {
                setState(() => _bg = v);
                if (v) {
                  await Notifications.instance.enableBackground();
                } else {
                  await Notifications.instance.disableBackground();
                }
              },
            ),
          ],
          const _Section('GIF'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _gif,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: 'Clé GIPHY', border: OutlineInputBorder(), isDense: true),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () async {
                  s.gifApiKey = _gif.text.trim();
                  await _save();
                  if (context.mounted) toast(context, 'Clé GIF enregistrée');
                },
                child: const Text('Enregistrer'),
              ),
            ]),
          ),
          const _Section('Messageries et personnes'),
          ListTile(
            leading: const Icon(Icons.link),
            title: const Text('Mes réseaux'),
            subtitle: const Text('Connecter WhatsApp, Messenger, Instagram, SMS'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NetworksPage())),
          ),
          if (_admin)
            ListTile(
              leading: const Icon(Icons.group_add_outlined),
              title: const Text('Inviter quelqu\'un / Personnes'),
              subtitle: const Text('Un QR code à scanner, sans compte à créer · mot de passe oublié'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MembersPage())),
            ),
          const _Section('Intelligence artificielle'),
          ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('Connexion IA (MCP)'),
            subtitle: const Text('Laisser une IA lire tes messages, et envoyer avec ton accord'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AiAccessPage())),
          ),
          const _Section('Compte'),
          ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: Text(store.myUserId ?? ''),
            subtitle: Text(store.api?.homeserver ?? ''),
          ),
          if (Desktop.isWindows)
            ListTile(
              leading: const Icon(Icons.power_settings_new),
              title: const Text('Quitter complètement'),
              subtitle: const Text('Fermer la fenêtre garde Messagerie dans la barre des tâches pour tes notifications'),
              onTap: () => Desktop.instance.quit(),
            ),
          ListTile(
            leading: Icon(Icons.logout, color: scheme.error),
            title: Text('Se déconnecter', style: TextStyle(color: scheme.error)),
            onTap: () async {
              final ok = await confirm(context, 'Se déconnecter ?',
                  'Tes messages restent sur ton serveur. Il faudra juste te reconnecter.', ok: 'Se déconnecter');
              if (!ok) return;
              await Notifications.instance.disableBackground();
              await store.logout();
              if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
            },
          ),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  const _Section(this.title);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(title.toUpperCase(),
            style: Theme.of(context)
                .textTheme
                .labelMedium
                ?.copyWith(color: Theme.of(context).colorScheme.primary, letterSpacing: 1.1)),
      );
}
