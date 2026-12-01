import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../contacts/reach.dart';

/// Les SMS passent par Google Messages (seule appli SMS reliable). Si la personne utilise une autre appli
/// (ex. Samsung Messages), on la guide : installer Google Messages, la mettre par défaut, puis connecter.
class GoogleMessages {
  static const pkg = 'com.google.android.apps.messaging';
  static const storeUrl = 'https://play.google.com/store/apps/details?id=$pkg';
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  static bool get android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<bool> installed() async {
    try {
      final l = await _ch.invokeListMethod<String>('installed', {'packages': [pkg]}) ?? const [];
      return l.contains(pkg);
    } catch (_) {
      return true; // inconnu : on ne bloque pas
    }
  }

  static Future<bool> isDefault() async {
    try {
      final d = await _ch.invokeMethod<String>('smsDefault');
      return d == null || d == pkg; // inconnu (tablette sans SIM…) : on ne bloque pas
    } catch (_) {
      return true;
    }
  }

  /// 'ok' | 'install' | 'default'
  static Future<String> state() async {
    if (!android) return 'ok';
    if (!await installed()) return 'install';
    if (!await isDefault()) return 'default';
    return 'ok';
  }

  static Future<void> openStore(BuildContext context) async {
    if (!android) return openUrl(context, Uri.parse(storeUrl));
    try {
      await _ch.invokeMethod('openStore', {'package': pkg});
    } catch (_) {
      if (context.mounted) await openUrl(context, Uri.parse(storeUrl));
    }
  }

  /// Google Messages propose lui-même de devenir l'appli SMS par défaut à l'ouverture ; sinon réglages Android.
  static Future<void> makeDefault() async {
    try {
      final ok = await _ch.invokeMethod<bool>('openApp', {'package': pkg}) ?? false;
      if (!ok) await _ch.invokeMethod('openDefaultApps');
    } catch (_) {}
  }

  static Future<void> openDefaultApps() async {
    try {
      await _ch.invokeMethod('openDefaultApps');
    } catch (_) {}
  }
}

/// Étapes guidées avant de connecter les SMS. Renvoie vrai quand on peut lancer la connexion.
Future<bool> googleMessagesGuide(BuildContext context) async {
  if (!GoogleMessages.android) {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('SMS'),
        content: const Text('Tes SMS passent par l\'appli Google Messages de ton téléphone Android.\n\n'
            'Si tu utilises une autre appli SMS (ex. Samsung Messages), installe d\'abord Google Messages sur le téléphone '
            'et mets-la par défaut : tes SMS sont conservés.'),
        actions: [
          TextButton(onPressed: () => GoogleMessages.openStore(ctx), child: const Text('Lien Google Messages')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continuer')),
        ],
      ),
    );
    return r == true;
  }
  final st = await GoogleMessages.state();
  if (st == 'ok') return true;
  if (!context.mounted) return false;
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const _GuideSheet(),
  );
  return r == true;
}

class _GuideSheet extends StatefulWidget {
  const _GuideSheet();
  @override
  State<_GuideSheet> createState() => _GuideSheetState();
}

class _GuideSheetState extends State<_GuideSheet> with WidgetsBindingObserver {
  String? _st;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final st = await GoogleMessages.state();
    if (mounted) setState(() => _st = st);
  }

  Widget _step(int n, String title, String sub, bool done, bool active, Widget? action) => ListTile(
        leading: CircleAvatar(
          radius: 15,
          backgroundColor: done ? Colors.green : (active ? Theme.of(context).colorScheme.primary : Colors.grey.shade400),
          child: done ? const Icon(Icons.check, size: 18, color: Colors.white) : Text('$n', style: const TextStyle(color: Colors.white)),
        ),
        title: Text(title, style: TextStyle(fontWeight: active ? FontWeight.w600 : null)),
        subtitle: Text(sub),
        trailing: active ? action : null,
      );

  @override
  Widget build(BuildContext context) {
    final st = _st;
    final installed = st != null && st != 'install';
    final isDefault = st == 'ok';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Pour relier tes SMS, installe Google Messages (tes SMS sont conservés)',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          if (st == null)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
          else ...[
            _step(1, 'Installer Google Messages', 'Appli officielle de Google, gratuite', installed, !installed,
                FilledButton(onPressed: () => GoogleMessages.openStore(context), child: const Text('Installer'))),
            _step(2, 'La mettre par défaut', 'Ouvre-la et accepte « appli SMS par défaut »', isDefault, installed && !isDefault,
                FilledButton(onPressed: GoogleMessages.makeDefault, child: const Text('Ouvrir'))),
            _step(3, 'Connecter', 'Relie tes SMS à la messagerie', false, isDefault,
                FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Connecter'))),
            if (installed && !isDefault)
              TextButton(onPressed: GoogleMessages.openDefaultApps, child: const Text('Ou choisir dans les réglages Android')),
          ],
        ]),
      ),
    );
  }
}
