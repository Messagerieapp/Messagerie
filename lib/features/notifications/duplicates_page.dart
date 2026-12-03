import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models.dart';
import '../common/widgets.dart';
import '../snapchat/snap.dart';
import 'notifications.dart';
import '../common/scroll_memory.dart';

/// Applis d'origine qui notifient en double (le SMS arrive dans Google Messages ET dans Messagerie…).
const _apps = <(String, String, Network)>[
  ('com.google.android.apps.messaging', 'Messages (Google)', Network.sms),
  ('com.samsung.android.messaging', 'Messages (Samsung)', Network.sms),
  ('com.whatsapp', 'WhatsApp', Network.whatsapp),
  ('com.whatsapp.w4b', 'WhatsApp Business', Network.whatsapp),
  ('com.facebook.orca', 'Messenger', Network.messenger),
  ('com.facebook.katana', 'Facebook', Network.messenger),
  ('com.instagram.android', 'Instagram', Network.instagram),
  ('org.thoughtcrime.securesms', 'Signal', Network.signal),
  ('com.Slack', 'Slack', Network.slack),
  ('com.twitter.android', 'X', Network.twitter),
  ('xyz.blueskyweb.app', 'Bluesky', Network.bluesky),
  ('com.linkedin.android', 'LinkedIn', Network.linkedin),
  ('org.telegram.messenger', 'Telegram', Network.telegram),
];

const _ch = MethodChannel('fr.louis.messagerie/snap');

/// « Une seule notification » : couper les notifications des applis d'origine, en un geste chacune.
class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({super.key});
  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> with WidgetsBindingObserver {
  List<(String, String, Network)>? _installed;
  bool _bg = true;
  bool _autoClear = false;
  bool _listener = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    List<String> found = const [];
    try {
      found = List<String>.from(await _ch.invokeMethod('installed', {'packages': [for (final a in _apps) a.$1]}) ?? const []);
    } catch (_) {}
    final p = await SharedPreferences.getInstance();
    final bg = await Notifications.instance.backgroundEnabled();
    final listener = await SnapBridge.enabled();
    if (!mounted) return;
    setState(() {
      _installed = _apps.where((a) => found.contains(a.$1)).toList();
      _bg = bg;
      _listener = listener;
      _autoClear = (p.getBool('autoClearDup') ?? false) && listener;
    });
    // l'accès vient d'être donné après avoir demandé l'effacement : on l'active
    if (listener && p.getBool('autoClearWanted') == true && !_autoClear) await _setAutoClear(true);
  }

  Future<void> _setAutoClear(bool v) async {
    final p = await SharedPreferences.getInstance();
    if (v && !_listener) {
      await p.setBool('autoClearWanted', true);
      if (!mounted) return;
      final ok = await confirm(context, 'Effacer les doublons',
          'Pour effacer les notifications en double, Messagerie a besoin de l\'accès aux notifications. Sur l\'écran suivant, active « Messagerie ».',
          ok: 'Autoriser');
      if (ok) SnapBridge.openSettings();
      return;
    }
    await p.setBool('autoClearDup', v);
    await p.remove('autoClearWanted');
    try {
      await _ch.invokeMethod('setAutoClear', {'packages': v ? [for (final a in _installed ?? const []) a.$1] : <String>[]});
    } catch (_) {}
    if (mounted) setState(() => _autoClear = v);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final apps = _installed;
    return Scaffold(
      appBar: AppBar(title: const Text('Une seule notification')),
      body: RememberScroll(id: 'une-notif', builder: (sc) => ListView(controller: sc, padding: const EdgeInsets.symmetric(vertical: 8), children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
          child: Text(
              'Un SMS ou un message WhatsApp arrive à la fois dans son appli et dans Messagerie, donc deux notifications. '
              'Coupe celles des applis d\'origine : tu ne recevras plus que celle de Messagerie.\n\n'
              'Garde les applis installées. Messages (Google) doit rester ton appli SMS.',
              style: TextStyle(fontSize: 15)),
        ),
        if (!_bg)
          Card(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            color: scheme.errorContainer,
            child: ListTile(
              leading: Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer),
              title: Text('D\'abord : active « Messages appli fermée »', style: TextStyle(color: scheme.onErrorContainer)),
              subtitle: Text('Sinon tu raterais des messages quand Messagerie est fermée.', style: TextStyle(color: scheme.onErrorContainer)),
              trailing: FilledButton(
                onPressed: () async {
                  await Notifications.instance.enableBackground();
                  _load();
                },
                child: const Text('Activer'),
              ),
            ),
          ),
        if (apps == null)
          const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()))
        else if (apps.isEmpty)
          const ListTile(title: Text('Aucune appli de messagerie en double sur ce téléphone.'))
        else
          for (final (pkg, label, net) in apps)
            ListTile(
              leading: CircleAvatar(backgroundColor: net.color, child: Icon(net.icon, color: Colors.white)),
              title: Text(label),
              subtitle: const Text('Touche, puis désactive « Afficher les notifications »'),
              trailing: OutlinedButton(
                onPressed: () => _ch.invokeMethod('openAppNotifications', {'package': pkg}),
                child: const Text('Couper'),
              ),
              onTap: () => _ch.invokeMethod('openAppNotifications', {'package': pkg}),
            ),
        const Divider(height: 32),
        SwitchListTile.adaptive(
          secondary: const Icon(Icons.auto_delete_outlined),
          title: const Text('Effacer aussi les doublons qui restent'),
          subtitle: const Text('Si une appli notifie quand même, sa notification disparaît (jamais les appels).'),
          value: _autoClear,
          onChanged: apps == null || apps.isEmpty ? null : _setAutoClear,
        ),
      ])),
    );
  }
}
