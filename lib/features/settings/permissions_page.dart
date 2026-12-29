import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../agenda/agenda.dart';
import '../contacts/device_contacts.dart';
import '../notifications/duplicates_page.dart';
import '../notifications/notifications.dart';
import '../snapchat/snap.dart';
import '../sms/google_messages.dart';
import '../common/scroll_memory.dart';

const _ch = MethodChannel('fr.louis.messagerie/snap');

/// « Autorisations requises pour votre messagerie unifiée » : chaque autorisation, son état, et le bon réglage en un geste.
class PermissionsPage extends StatefulWidget {
  const PermissionsPage({super.key});
  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<PermissionsPage> with WidgetsBindingObserver {
  Map<String, dynamic>? _s;
  bool _bg = false;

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

  // retour des réglages Android : l'état se met à jour tout seul
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    Map<String, dynamic> s = {};
    try {
      s = Map<String, dynamic>.from(await _ch.invokeMethod('permStatus') as Map);
    } catch (_) {}
    final bg = await Notifications.instance.backgroundEnabled();
    s['gmessages'] = await GoogleMessages.state();
    if (mounted) {
      if (mounted) setState(() {
        _s = s;
        _bg = bg;
      });
    }
  }

  Future<void> _call(String m, [Map<String, dynamic>? a]) async {
    try {
      await _ch.invokeMethod(m, a);
    } catch (_) {}
  }

  Future<void> _appDetails() => _call('openAppDetails');

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (!SnapBridge.available) {
      return Scaffold(
        appBar: AppBar(title: const Text('Autorisations')),
        body: const Padding(
          padding: EdgeInsets.all(24),
          child: Text('Sur PC et dans le navigateur, Messagerie n\'a besoin d\'aucune autorisation particulière.'),
        ),
      );
    }
    final ok = s == null
        ? 0
        : [s['notifications'], _bg, s['battery'], s['contacts'], s['mic'], s['camera'], s['listener'], s['restricted'] != true]
            .where((x) => x == true)
            .length;
    return Scaffold(
      appBar: AppBar(title: const Text('Autorisations')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : RememberScroll(id: 'autorisations', builder: (sc) => ListView(controller: sc, padding: const EdgeInsets.only(bottom: 32), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Text(
                  ok == 8
                      ? 'Tout est en ordre ✓'
                      : 'Autorisations requises pour ta messagerie unifiée. Touche une ligne orange : le bon réglage s\'ouvre, active-le, puis reviens ici.',
                  style: const TextStyle(fontSize: 15),
                ),
              ),
              _head('Indispensables'),
              _row(
                ok: s['notifications'] == true,
                icon: Icons.notifications_active_outlined,
                title: 'Notifications',
                why: 'Pour être prévenu quand un message arrive.',
                onTap: () => _call('openAppNotifications', {'package': 'fr.louis.messagerie'}),
              ),
              _row(
                ok: _bg,
                icon: Icons.sync,
                title: 'Messages appli fermée',
                why: 'Messagerie reste connectée en arrière-plan pour ne rien rater.',
                onTap: () async {
                  await Notifications.instance.enableBackground();
                  _load();
                },
              ),
              _row(
                ok: s['battery'] == true,
                icon: Icons.battery_charging_full,
                title: 'Batterie sans restriction',
                why: 'Sinon Android coupe Messagerie pour économiser la batterie, et les messages arrivent en retard.',
                onTap: () => _call('openBattery'),
              ),
              _head('Selon ce que tu utilises'),
              _row(
                ok: s['contacts'] == true,
                icon: Icons.contacts_outlined,
                title: 'Contacts',
                why: 'Noms, numéros et anniversaires de ton carnet sur les fiches.',
                onTap: () async {
                  if (!await DeviceContacts.requestPermission()) await _appDetails();
                  _load();
                },
              ),
              _row(
                ok: s['calendar'] == true,
                icon: Icons.event_outlined,
                title: 'Agenda',
                why: 'Tes rendez-vous du jour dans le bandeau de l\'accueil, et les anniversaires que tu saisis ajoutés à ton agenda.',
                onTap: () async {
                  if (!await Agenda.instance.ask()) await _appDetails();
                  _load();
                },
              ),
              _row(
                ok: s['mic'] == true,
                icon: Icons.mic_none_rounded,
                title: 'Micro',
                why: 'Pour enregistrer des messages vocaux.',
                hint: 'Autorisations → Micro → Autoriser',
                onTap: _appDetails,
              ),
              _row(
                ok: s['camera'] == true,
                icon: Icons.photo_camera_outlined,
                title: 'Appareil photo',
                why: 'Pour scanner un QR code (invitation, connexion WhatsApp…).',
                hint: 'Autorisations → Appareil photo → Autoriser',
                onTap: _appDetails,
              ),
              _row(
                ok: s['gmessages'] == 'ok',
                icon: Icons.sms_outlined,
                title: 'Google Messages pour les SMS',
                why: 'Tes SMS arrivent ici via Google Messages. Si tu utilises une autre appli SMS (ex. Samsung), installe-la et mets-la par défaut : tes SMS sont conservés.',
                hint: s['gmessages'] == 'install' ? 'Installer depuis le Play Store' : 'Ouvrir Google Messages et accepter « par défaut »',
                onTap: () => s['gmessages'] == 'install' ? GoogleMessages.openStore(context) : GoogleMessages.makeDefault(),
              ),
              _row(
                ok: s['restricted'] != true,
                icon: Icons.admin_panel_settings_outlined,
                title: 'Paramètres restreints',
                why: 'Android les bloque pour les applis hors Play Store. Nécessaire pour l\'accès aux notifications.',
                hint: '⋮ en haut à droite → Autoriser les paramètres restreints',
                onTap: _appDetails,
              ),
              _row(
                ok: s['listener'] == true,
                icon: Icons.mark_chat_unread_outlined,
                title: 'Accès aux notifications',
                why: 'Pour effacer les notifications en double.',
                hint: 'Active « Messagerie » dans la liste',
                onTap: SnapBridge.openSettings,
              ),
              _head('Confort'),
              ListTile(
                leading: const Icon(Icons.vertical_align_top),
                title: const Text('Notifications en haut de l\'écran'),
                subtitle: const Text('Si les messages ne s\'affichent pas en haut de l\'écran : catégorie « Messages » → active « Afficher en pop-up » (ou « Contextuel »).'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _call('openAppNotifications', {'package': 'fr.louis.messagerie'}),
              ),
              ListTile(
                leading: const Icon(Icons.notifications_off_outlined),
                title: const Text('Une seule notification'),
                subtitle: const Text('Couper les notifications en double de Messages (Google), WhatsApp…'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DuplicatesPage())),
              ),
              const ListTile(
                leading: Icon(Icons.system_update_outlined),
                title: Text('Installer les mises à jour'),
                subtitle: Text(
                    'La première fois, Android demande d\'autoriser ton navigateur à installer des applis : accepte, c\'est demandé une seule fois.'),
              ),
            ])),
    );
  }

  Widget _head(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
        child: Text(t.toUpperCase(),
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );

  Widget _row({required bool ok, required IconData icon, required String title, required String why, String? hint, required VoidCallback onTap}) {
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(ok || hint == null ? why : '$why\n$hint'),
      isThreeLine: !ok && hint != null,
      trailing: ok
          ? const Icon(Icons.check_circle, color: Colors.green)
          : FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.orange),
              onPressed: onTap,
              child: const Text('Autoriser'),
            ),
      onTap: ok ? null : onTap,
    );
  }
}
