import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'invite.dart';

/// « Inviter quelqu'un » : affiche un QR code à scanner avec l'appli de la personne invitée.
class InvitePage extends StatefulWidget {
  const InvitePage({super.key});
  @override
  State<InvitePage> createState() => _InvitePageState();
}

class _InvitePageState extends State<InvitePage> {
  Invite? _invite;
  String? _error;
  bool _shareGif = true;

  @override
  void initState() {
    super.initState();
    _create();
  }

  Future<void> _create() async {
    setState(() {
      _invite = null;
      _error = null;
    });
    try {
      final t = await store.api!.createInvite();
      if (mounted) setState(() => _invite = Invite(store.api!.homeserver, t, gifKey: store.settings.gifApiKey));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().contains('M_FORBIDDEN')
          ? 'Seul le compte administrateur peut inviter quelqu\'un.'
          : 'Impossible de créer l\'invitation. Vérifie ta connexion.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final inv = _invite;
    final payload = inv == null ? null : (_shareGif ? inv : Invite(inv.homeserver, inv.token)).encode();
    final hasGif = (store.settings.gifApiKey ?? '').isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Inviter quelqu\'un')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: ListView(padding: const EdgeInsets.all(20), children: [
            const Text('Sur son téléphone :', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            const _Step(n: 1, text: 'Installe l\'appli Messagerie et ouvre-la.'),
            const _Step(n: 2, text: 'Touche « J\'ai une invitation », puis « Scanner le QR code ».'),
            const _Step(n: 3, text: 'Scanne ce QR code, choisis un prénom et un mot de passe. C\'est tout !'),
            const SizedBox(height: 20),
            if (_error != null)
              Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))
            else if (payload == null)
              const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))
            else ...[
              Center(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
                  child: QrImageView(data: payload, size: 240, backgroundColor: Colors.white),
                ),
              ),
              const SizedBox(height: 16),
              const Text('Ou tape ce code :', textAlign: TextAlign.center),
              const SizedBox(height: 4),
              SelectableText(inv!.token,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 4)),
              TextButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: inv.token));
                  toast(context, 'Code copié');
                },
                icon: const Icon(Icons.copy, size: 18),
                label: const Text('Copier le code'),
              ),
              const SizedBox(height: 4),
              Text('Serveur : ${inv.homeserver}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
              Text('Valable 7 jours, pour une seule personne.',
                  textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
              if (hasGif)
                SwitchListTile(
                  value: _shareGif,
                  onChanged: (v) => setState(() => _shareGif = v),
                  title: const Text('Partager ma bibliothèque de GIF'),
                  subtitle: const Text('Avec le QR code, les GIF marchent tout de suite chez elle/lui'),
                ),
            ],
            const SizedBox(height: 12),
            OutlinedButton.icon(onPressed: _create, icon: const Icon(Icons.refresh), label: const Text('Nouvelle invitation')),
          ]),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final int n;
  final String text;
  const _Step({required this.n, required this.text});
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(radius: 12, backgroundColor: c, child: Text('$n', style: const TextStyle(color: Colors.white, fontSize: 13))),
        const SizedBox(width: 10),
        Expanded(child: Text(text)),
      ]),
    );
  }
}
