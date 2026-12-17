import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app.dart';
import '../../core/diag.dart';
import '../chat/conversation.dart';

/// Mises à jour : au lancement, l'appli regarde s'il existe une version plus récente sur GitHub
/// et propose de l'installer en un toucher. Silencieux s'il n'y a rien (ou pas d'Internet).
class Updater {
  static const current = String.fromEnvironment('APP_VERSION');
  static const _latest = 'https://api.github.com/repos/Messagerieapp/Messagerie/releases/latest';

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
      // serveur à jour ou en retard : GitHub sert de filet si une version y attend depuis plus d'une heure
      // (dépôt sur le serveur raté, ex. porte d'entrée injoignable ce jour-là)
      return _fromGitHub(minAge: v != null ? const Duration(hours: 1) : Duration.zero);
    }
    // PC Windows : l'installateur est publié sur le serveur à côté de l'APK
    if (Platform.isWindows) {
      final v = await serverVersion();
      final hs = (store.api?.homeserver ?? '').replaceAll(RegExp(r'/+$'), '');
      if (v != null && _newer(v, current)) return (version: v, url: '$hs/app/Messagerie-Installation.exe');
      return _fromGitHub(minAge: v != null ? const Duration(hours: 1) : Duration.zero);
    }
    return _fromGitHub();
  }

  /// Dernière version publiée sur GitHub (dépôt public), si elle est plus récente que celle installée.
  static Future<({String version, String url})?> _fromGitHub({Duration minAge = Duration.zero}) async {
    try {
      final r = await http.get(Uri.parse(_latest), headers: {'Accept': 'application/vnd.github+json'}).timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return null;
      final j = jsonDecode(r.body) as Map<String, dynamic>;
      final v = (j['tag_name'] as String? ?? '').replaceFirst('v', '');
      if (!_newer(v, current)) return null;
      final at = DateTime.tryParse('${j['published_at'] ?? ''}');
      if (minAge > Duration.zero && (at == null || DateTime.now().difference(at) < minAge)) return null;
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
    // « v2.9.35+71 » → 2, 9, 35 (préfixe v et numéro de compilation ignorés)
    List<int> p(String s) => s.trim().replaceFirst(RegExp(r'^v'), '').split('+').first.split('.').map((x) => int.tryParse(x.trim()) ?? 0).toList();
    final x = p(a), y = p(b);
    for (var i = 0; i < 3; i++) {
      final xi = i < x.length ? x[i] : 0, yi = i < y.length ? y[i] : 0;
      if (xi != yi) return xi > yi;
    }
    return false;
  }

  /// Web : si le serveur a une version web plus récente que celle chargée, on recharge la page.
  static Future<void> reloadWebIfNewer() async {
    if (!kIsWeb || current.isEmpty) return;
    try {
      final r = await http.get(Uri.base.resolve('version.json').replace(queryParameters: {'t': '${DateTime.now().millisecondsSinceEpoch}'}))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode != 200) return;
      final m = jsonDecode(r.body) as Map;
      final v = (m['web'] ?? m['version']) as String?;
      // déjà rechargée pour cette version (cache tenace) : on n'insiste pas, pas de boucle
      if (v != null && _newer(v, current) && Uri.base.queryParameters['v'] != v) {
        // nouvelle adresse (?v=…) : le navigateur recharge vraiment la page, sans cache
        await launchUrl(Uri.base.replace(queryParameters: {'v': v}), webOnlyWindowName: '_self');
      }
    } catch (_) {}
  }

  static Future<void> install(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

/// Bandeau discret en haut de la liste quand une nouvelle version existe.
/// Android : la mise à jour s'installe toute seule (une seule autorisation à donner, une fois).
/// Web : la page se recharge d'elle-même sur la nouvelle version.
class UpdateBanner extends StatefulWidget {
  const UpdateBanner({super.key});
  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner> with WidgetsBindingObserver {
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  ({String version, String url})? _u;
  bool _hidden = false;
  bool? _auto; // Android : mises à jour automatiques autorisées ?
  /// 0 = rien, 1 = installation en cours, 2 = rien ne s'est passé : repli sur l'installateur Android classique
  int _stage = 0;
  /// mise à jour automatique en retard (plus de 12 h) : le bandeau réapparaît, en secours
  bool _late = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
    if (!kIsWeb) _restoreAfterUpdate();
  }

  /// Juste après une mise à jour automatique (l'appli a redémarré) : on rouvre la conversation qui était
  /// à l'écran, pour que la mise à jour passe inaperçue.
  Future<void> _restoreAfterUpdate() async {
    try {
      final p = await SharedPreferences.getInstance();
      final last = p.getString('lastRunVersion');
      await p.setString('lastRunVersion', Updater.current);
      if (last == null || Updater.current.isEmpty || last == Updater.current) return;
      final parts = (p.getString('resumeConv') ?? '').split('|');
      if (parts.length != 2 || parts[0].isEmpty) return;
      final at = int.tryParse(parts[1]) ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - at > 12 * 3600 * 1000) return;
      final key = parts[0];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || store.contactByKey(key) == null || ConversationView.openKey != null) return;
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: key)));
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _check();
    if (s == AppLifecycleState.paused && !kIsWeb) {
      // ce qui est à l'écran, au cas où une mise à jour s'installe pendant l'absence
      unawaited(SharedPreferences.getInstance().then((p) =>
          p.setString('resumeConv', '${ConversationView.openKey ?? ''}|${DateTime.now().millisecondsSinceEpoch}')));
    }
  }

  Future<void> _check() async {
    if (kIsWeb) {
      await Updater.reloadWebIfNewer();
      return;
    }
    final u = await Updater.check();
    if (!mounted) return;
    bool? auto;
    if (u != null && Platform.isAndroid) {
      try {
        final st = Map<String, dynamic>.from(await _ch.invokeMethod('autoUpdateStatus') as Map);
        auto = st['allowed'] == true;
        if (auto) await _ch.invokeMethod('autoUpdateNow');
        // pas de bandeau : la mise à jour s'installe seule (appli quittée, ou la nuit vers 4 h).
        // Il ne revient qu'en secours, si elle n'est toujours pas installée 12 h plus tard.
        final p = await SharedPreferences.getInstance();
        final k = 'updSeen_${u.version}';
        final seen = p.getInt(k) ?? DateTime.now().millisecondsSinceEpoch;
        await p.setInt(k, seen);
        _late = DateTime.now().millisecondsSinceEpoch - seen > 12 * 3600 * 1000;
      } catch (_) {}
      unawaited(_journal());
    }
    if (mounted) {
      if (mounted) setState(() {
        _u = u;
        _auto = auto;
      });
    }
  }

  /// Étapes de la mise à jour automatique, copiées dans le journal technique (sans contenu personnel).
  Future<void> _journal() async {
    try {
      final lines = List<String>.from(await _ch.invokeMethod('autoUpdateLog') as List? ?? const []);
      if (lines.isEmpty) return;
      final p = await SharedPreferences.getInstance();
      final last = lines.last;
      if (p.getString('diagUpdLast') == last) return;
      await p.setString('diagUpdLast', last);
      Diag.anomaly('mise_a_jour', {'etapes': lines.skip(lines.length > 10 ? lines.length - 10 : 0).join(' | ')});
    } catch (_) {}
  }

  Future<void> _tap(({String version, String url}) u) async {
    if (_auto == false) {
      try {
        await _ch.invokeMethod('autoUpdateAllow');
        return; // au retour dans l'appli, la vérification relance l'installation
      } catch (_) {}
    }
    if (_auto == true && _stage == 0) {
      // « Installer maintenant » : téléchargement puis installation sans attendre ; l'appli se ferme un instant
      if (mounted) setState(() => _stage = 1);
      try {
        await _ch.invokeMethod('autoUpdateInstallNow');
      } catch (_) {}
      // toujours là au bout de 2 minutes : on passe par l'installateur Android habituel
      Future.delayed(const Duration(minutes: 2), () {
        if (mounted && _stage == 1) setState(() => _stage = 2);
        unawaited(_journal());
      });
      return;
    }
    if (_stage == 1) return;
    await Updater.install(u.url);
  }

  @override
  Widget build(BuildContext context) {
    final u = _u;
    if (u == null || _hidden) return const SizedBox.shrink();
    if (_auto == true && _stage == 0 && !_late) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final (title, sub) = switch (_auto) {
      true when _stage == 1 => ('Installation de la ${u.version}…', 'L\'appli va se fermer quelques secondes, rouvre-la ensuite'),
      true when _stage == 2 => ('Nouvelle version ${u.version}', 'Touche pour l\'installer avec Android'),
      true => ('Nouvelle version ${u.version}', 'Touche pour installer maintenant (sinon, elle s\'installe toute seule plus tard)'),
      false => ('Nouvelle version ${u.version}', 'Touche pour activer les mises à jour automatiques (une seule fois)'),
      null => ('Nouvelle version ${u.version}', 'Touche pour mettre à jour'),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Material(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(14),
        child: ListTile(
          leading: Icon(_auto == true ? Icons.downloading_rounded : Icons.system_update_rounded, color: scheme.onPrimaryContainer),
          title: Text(title, style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600)),
          subtitle: Text(sub, style: TextStyle(color: scheme.onPrimaryContainer)),
          trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _hidden = true)),
          onTap: () => _tap(u),
        ),
      ),
    );
  }
}

/// Réglage : mises à jour automatiques aussi en données mobiles (sinon Wi-Fi seulement).
class AutoUpdateMobileTile extends StatefulWidget {
  final Widget leading;
  const AutoUpdateMobileTile({super.key, required this.leading});
  @override
  State<AutoUpdateMobileTile> createState() => _AutoUpdateMobileTileState();
}

class _AutoUpdateMobileTileState extends State<AutoUpdateMobileTile> {
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  bool _on = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _on = p.getBool('updateMobile') ?? false);
    });
  }

  @override
  Widget build(BuildContext context) => SwitchListTile.adaptive(
        secondary: widget.leading,
        title: const Text('Mises à jour en données mobiles'),
        subtitle: Text(_on ? 'Wi-Fi et données mobiles' : 'Wi-Fi uniquement'),
        value: _on,
        onChanged: (v) async {
          setState(() => _on = v);
          final p = await SharedPreferences.getInstance();
          await p.setBool('updateMobile', v);
          try {
            await _ch.invokeMethod('autoUpdateNetwork');
          } catch (_) {}
        },
      );
}
