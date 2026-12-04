import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../../core/matrix_api.dart';
import '../common/widgets.dart';

const _aiDeviceName = 'Accès IA (MCP)';

/// Connexion IA : crée un accès dédié (révocable) pour le serveur MCP installé sur ton VPS.
/// L'IA (Claude, ChatGPT…) reçoit une adresse personnelle et peut alors lister tes conversations,
/// les lire, chercher dedans, et préparer des messages que tu confirmes.
class AiAccessPage extends StatefulWidget {
  const AiAccessPage({super.key});
  @override
  State<AiAccessPage> createState() => _AiAccessPageState();
}

class _AiAccessPageState extends State<AiAccessPage> {
  List<Map<String, dynamic>>? _devices;
  String? _newUrl;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final d = await store.api!.devices();
      if (mounted) setState(() => _devices = d.where((x) => (x['display_name'] ?? '').toString().startsWith('Accès IA')).toList());
    } catch (_) {
      if (mounted) setState(() => _devices = []);
    }
  }

  Future<String?> _askPassword(String title) => showDialog<String>(
        context: context,
        builder: (ctx) {
          final c = TextEditingController();
          return AlertDialog(
            title: Text(title),
            content: TextField(
              controller: c,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Ton mot de passe'),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
              FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Valider')),
            ],
          );
        },
      );

  Future<void> _create() async {
    final pass = await _askPassword('Créer un accès pour l\'IA');
    if (pass == null || pass.isEmpty) return;
    if (mounted) setState(() => _busy = true);
    try {
      final a = MatrixApi(store.api!.homeserver);
      await a.login(store.myUserId!.split(':').first.substring(1), pass, deviceName: _aiDeviceName);
      if (mounted) setState(() => _newUrl = '${store.api!.homeserver}/mcp/${a.accessToken}');
      await _refresh();
    } catch (e) {
      if (mounted) toast(context, 'Mot de passe incorrect ou serveur injoignable');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke(Map<String, dynamic> d) async {
    final pass = await _askPassword('Couper cet accès IA');
    if (pass == null || pass.isEmpty) return;
    try {
      await store.api!.deleteDevice(d['device_id'], pass);
      if (mounted) setState(() => _newUrl = null);
      await _refresh();
      if (mounted) toast(context, 'Accès coupé : l\'IA ne peut plus rien lire');
    } catch (_) {
      if (mounted) toast(context, 'Impossible de couper l\'accès (mot de passe ?)');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Connexion IA')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text('Branche une IA sur ta messagerie', style: t.titleLarge),
        const SizedBox(height: 8),
        const Text(
            'Ton serveur propose une connexion MCP, le standard utilisé par Claude, ChatGPT et d\'autres. '
            'Avec l\'adresse personnelle ci-dessous, ton IA peut lister tes conversations, les lire, '
            'chercher dedans, te faire des résumés et préparer des réponses. '
            'Elle ne peut envoyer un message qu\'après ta confirmation dans la conversation avec l\'IA.'),
        const SizedBox(height: 16),
        if (_newUrl != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Ton adresse (garde-la secrète)', style: t.titleSmall),
                const SizedBox(height: 6),
                SelectableText(_newUrl!, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                const SizedBox(height: 8),
                FilledButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copier'),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _newUrl!));
                    toast(context, 'Adresse copiée');
                  },
                ),
                const SizedBox(height: 8),
                const Text('Dans Claude : Réglages → Connecteurs → Ajouter un connecteur personnalisé → colle l\'adresse.'),
              ]),
            ),
          )
        else
          FilledButton.icon(
            onPressed: _busy ? null : _create,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Créer un accès pour mon IA'),
          ),
        const SizedBox(height: 24),
        Text('Accès actifs', style: t.titleMedium),
        if (_devices == null)
          const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
        else if (_devices!.isEmpty)
          const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('Aucun accès IA pour l\'instant.'))
        else
          for (final d in _devices!)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.key_outlined),
              title: Text(d['display_name'] ?? 'Accès IA'),
              subtitle: Text(d['last_seen_ts'] is int
                  ? 'Dernière utilisation : ${formatDay(d['last_seen_ts'])} ${formatTime(d['last_seen_ts'])}'
                  : 'Jamais utilisé'),
              trailing: TextButton(onPressed: () => _revoke(d), child: const Text('Couper')),
            ),
      ]),
    );
  }
}
