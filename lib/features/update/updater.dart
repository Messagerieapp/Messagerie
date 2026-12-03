import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../core/app.dart';

/// Mises à jour : au lancement, l'appli regarde s'il existe une version plus récente sur GitHub
/// et propose de l'installer en un toucher. Silencieux s'il n'y a rien (ou pas d'Internet).
class Updater {
  static const current = String.fromEnvironment('APP_VERSION');
  static const _latest = 'https://api.github.com/repos/louisleurs2-cpu/Messagerie/releases/latest';

  /// Dernière version déposée sur mon serveur (version.json de la version web, à côté de l'APK).
  static Future<String?> serverVersion() async {
    final hs = (store.api?.homeserver ?? '').replaceAll(RegExp(r'/+$'), '');
    if (hs.isEmpty) return null;
    try {
      final r = await http.get(Uri.parse('$hs/app/version.json')).timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final m = jsonDecode(r.body) as Map;
      return (m['apk'] ?? m['version']) as String?;
    } catch (_) {
      return null;
    }
  }

  static Future<({String version, String url})?> check() async {
    if (kIsWeb || current.isEmpty) return null; // la version web est mise à jour sur le serveur
    // Android : l'APK est sur mon serveur (le dépôt GitHub est privé)
    if (Platform.isAndroid) {
      final v = await serverVersion();
      final hs = (store.api?.homeserver ?? '').replaceAll(RegExp(r'/+$'), '');
      if (v != null && _newer(v, current)) return (version: v, url: '$hs/app/Messagerie.apk');
      if (v != null) return null;
    }
    try {
      final r = await http.get(Uri.parse(_latest), headers: {'Accept': 'application/vnd.github+json'}).timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      final v = (j['tag_name'] as String? ?? '').replaceFirst('v', '');
      if (!_newer(v, current)) return null;
      final wanted = Platform.isAndroid ? 'Messagerie.apk' : 'Messagerie-Installation.exe';
      final asset = (j['assets'] as List).cast<Map>().where((a) => a['name'] == wanted).firstOrNull;
      if (asset == null) return null;
      return (version: v, url: asset['browser_download_url'] as String);
    } catch (_) {
      return null;
    }
  }

  static bool newer(String a, String b) => _newer(a, b);

  static bool _newer(String a, String b) {
    List<int> p(String s) => s.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final x = p(a), y = p(b);
    for (var i = 0; i < 3; i++) {
      final xi = i < x.length ? x[i] : 0, yi = i < y.length ? y[i] : 0;
      if (xi != yi) return xi > yi;
    }
    return false;
  }

  static Future<void> install(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

/// Bandeau discret en haut de la liste quand une nouvelle version existe.
class UpdateBanner extends StatefulWidget {
  const UpdateBanner({super.key});
  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner> {
  ({String version, String url})? _u;
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    Updater.check().then((u) {
      if (mounted) setState(() => _u = u);
    });
  }

  @override
  Widget build(BuildContext context) {
    final u = _u;
    if (u == null || _hidden) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Material(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(14),
        child: ListTile(
          leading: Icon(Icons.system_update_rounded, color: scheme.onPrimaryContainer),
          title: Text('Nouvelle version ${u.version}', style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600)),
          subtitle: Text('Touche pour mettre à jour', style: TextStyle(color: scheme.onPrimaryContainer)),
          trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _hidden = true)),
          onTap: () => Updater.install(u.url),
        ),
      ),
    );
  }
}
