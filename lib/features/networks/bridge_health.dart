import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import 'networks_page.dart';

/// Un réseau déconnecté (ex. Messenger « Logged out, please relogin ») : bandeau en haut de l'accueil,
/// avec un bouton pour se reconnecter en un geste. Vérifié à l'ouverture et au retour dans l'appli.
class BridgeHealth {
  static final broken = ValueNotifier<List<BridgeDef>>(const []);
  static DateTime _last = DateTime(2000);

  static bool _ok(Map l) {
    final state = l['state'] as Map?;
    final st = state?['state_event']?.toString() ?? '';
    // « connecté » mais avec une erreur (ex. Messenger après une révocation de Meta : plus rien n'arrive)
    final err = state?['error']?.toString() ?? '';
    if (st == 'CONNECTED' && err.isNotEmpty) return false;
    return st.isEmpty || st == 'CONNECTED' || st == 'CONNECTING' || st == 'BACKFILLING' || st == 'TRANSIENT_DISCONNECT';
  }

  static Future<void> check({bool force = false}) async {
    if (store.api == null) return;
    if (!force && DateTime.now().difference(_last) < const Duration(minutes: 10)) return;
    _last = DateTime.now();
    final out = <BridgeDef>[];
    await Future.wait(bridges.map((b) async {
      // réseau jamais utilisé : rien à signaler
      final used = store.rooms.values.any((r) => store.networkOf(r) == b.network);
      if (!used) return;
      try {
        final r = await store.api!.bridge(b.id, 'GET', '/v3/whoami').timeout(const Duration(seconds: 20));
        final logins = List<Map>.from(r['logins'] ?? const []);
        // plus aucun compte connecté (déconnecté par le réseau), ou compte en erreur
        if (logins.isEmpty || !logins.any(_ok)) out.add(b);
      } catch (_) {
        // passerelle injoignable : pas de fausse alerte
      }
    }));
    out.sort((a, b) => bridges.indexOf(a).compareTo(bridges.indexOf(b)));
    broken.value = out;
  }
}

class BridgeHealthBanner extends StatefulWidget {
  const BridgeHealthBanner({super.key});
  @override
  State<BridgeHealthBanner> createState() => _BridgeHealthBannerState();
}

class _BridgeHealthBannerState extends State<BridgeHealthBanner> with WidgetsBindingObserver {
  Set<String> _hidden = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SharedPreferences.getInstance().then((p) {
      final until = p.getInt('bridgeBannerHiddenUntil') ?? 0;
      if (DateTime.now().millisecondsSinceEpoch < until && mounted) {
        if (mounted) setState(() => _hidden = (p.getStringList('bridgeBannerHidden') ?? const []).toSet());
      }
    });
    Future.delayed(const Duration(seconds: 5), BridgeHealth.check);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) BridgeHealth.check();
  }

  Future<void> _hide(List<BridgeDef> list) async {
    setState(() => _hidden = {..._hidden, for (final b in list) b.id});
    final p = await SharedPreferences.getInstance();
    await p.setStringList('bridgeBannerHidden', _hidden.toList());
    await p.setInt('bridgeBannerHiddenUntil', DateTime.now().add(const Duration(hours: 12)).millisecondsSinceEpoch);
  }

  Future<void> _reconnect(BridgeDef b) async {
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ConnectFlowPage(bridge: b)));
    if (ok == true && mounted) toast(context, '${b.label} reconnecté ! Tes messages arrivent de nouveau.');
    await BridgeHealth.check(force: true);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<BridgeDef>>(
      valueListenable: BridgeHealth.broken,
      builder: (context, list, _) {
        final shown = list.where((b) => !_hidden.contains(b.id)).toList();
        if (shown.isEmpty) return const SizedBox.shrink();
        final b = shown.first;
        final names = shown.map((x) => x.label).join(', ');
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Material(
            color: Colors.orange.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(14),
            child: ListTile(
              leading: Icon(b.network.icon, color: b.network.color),
              title: Text('$names déconnecté', style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(shown.length > 1
                  ? 'Ces messages n\'arrivent plus et les tiens ne partent plus. Touche pour reconnecter ${b.label}.'
                  : 'Tes messages ${b.label} n\'arrivent plus et les tiens ne partent plus. Touche pour te reconnecter.'),
              trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => _hide(shown)),
              onTap: () => _reconnect(b),
            ),
          ),
        );
      },
    );
  }
}
