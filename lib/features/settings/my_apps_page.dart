import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app.dart';
import '../../core/startup.dart';
import '../common/widgets.dart';
import '../snapchat/snap.dart';
import '../update/updater.dart';
import '../common/scroll_memory.dart';

const _ch = MethodChannel('fr.louis.messagerie/snap');

/// « Mes applis » : le lien de la version web et de l'appli Android, à ouvrir, copier, partager ou scanner.
class MyAppsPage extends StatelessWidget {
  const MyAppsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final hs = (store.api?.homeserver ?? '').replaceAll(RegExp(r'/+$'), '');
    final links = <(IconData, String, String, String)>[
      (Icons.language, 'Version web (PC, tablette, Mac…)', 'Ouvre ce lien dans n\'importe quel navigateur.', '$hs/app/'),
      (Icons.android, 'Appli Android', 'À envoyer à quelqu\'un pour qu\'il installe Messagerie.', '$hs/app/Messagerie.apk'),
      (Icons.desktop_windows_outlined, 'Appli PC Windows', 'Télécharge l\'installateur et lance-le (pas besoin d\'être administrateur).',
          '$hs/app/Messagerie-Installation.exe'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Mes applis')),
      body: hs.isEmpty
          ? const Center(child: Text('Connecte-toi d\'abord.'))
          : RememberScroll(id: 'mes-applis', builder: (sc) => ListView(controller: sc, padding: const EdgeInsets.all(16), children: [
              if (Updater.current.isNotEmpty)
                FutureBuilder<String?>(
                  future: Updater.serverVersion(),
                  builder: (context, snap) {
                    final latest = snap.data;
                    final newer = latest != null && Updater.newer(latest, Updater.current);
                    return Card(
                      margin: const EdgeInsets.only(bottom: 16),
                      color: newer ? Colors.orange.withValues(alpha: 0.18) : null,
                      child: ListTile(
                        leading: Icon(newer ? Icons.system_update : Icons.verified_outlined, color: newer ? Colors.orange : Colors.green),
                        title: Text('Version installée : ${Updater.current}'),
                        subtitle: Text(snap.connectionState != ConnectionState.done
                            ? 'Vérification…'
                            : newer
                                ? 'Nouvelle version disponible : $latest'
                                : 'C\'est la dernière version'),
                        trailing: newer && SnapBridge.available
                            ? FilledButton(
                                onPressed: () => Updater.install('$hs/app/Messagerie.apk'), child: const Text('Mettre à jour'))
                            : null,
                      ),
                    );
                  },
                ),
              FutureBuilder<String?>(
                future: Startup.lastText(),
                builder: (context, snap) => snap.data == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Text(snap.data!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                      ),
              ),
              for (final (icon, title, why, url) in links)
                Card(
                  margin: const EdgeInsets.only(bottom: 16),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(icon),
                        const SizedBox(width: 10),
                        Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
                      ]),
                      const SizedBox(height: 4),
                      Text(why, style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 12),
                      Center(
                        child: Container(
                          color: Colors.white,
                          padding: const EdgeInsets.all(8),
                          child: QrImageView(data: url, size: 160),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SelectableText(url, textAlign: TextAlign.center, style: const TextStyle(fontSize: 15)),
                      const SizedBox(height: 8),
                      Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
                        OutlinedButton.icon(
                          icon: const Icon(Icons.copy, size: 18),
                          label: const Text('Copier'),
                          onPressed: () async {
                            await Clipboard.setData(ClipboardData(text: url));
                            if (context.mounted) toast(context, 'Lien copié');
                          },
                        ),
                        if (SnapBridge.available)
                          OutlinedButton.icon(
                            icon: const Icon(Icons.share_outlined, size: 18),
                            label: const Text('Partager'),
                            onPressed: () => _ch.invokeMethod('shareText', {'text': url}).catchError((_) => null),
                          ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: const Text('Ouvrir'),
                          onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
                        ),
                      ]),
                    ]),
                  ),
                ),
            ])),
    );
  }
}
