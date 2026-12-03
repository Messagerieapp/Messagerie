import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../common/widgets.dart';
import 'duplicates_page.dart';
import 'notifications.dart';
import 'quiet_tile.dart';

// ---------------------------------------------------------------------------
// Montres connectées : historique court par conversation, réponses rapides, essai.
// Tout est facultatif : en cas d'échec, la notification simple d'avant s'affiche.
// ---------------------------------------------------------------------------

/// Une ligne de conversation affichée dans la notification (et sur la montre).
class NotifLine {
  final String who;
  final String key;
  final String text;
  final int ts;
  const NotifLine({required this.who, required this.key, required this.text, required this.ts});
}

/// Derniers messages non lus par notification (mémoire du processus seulement, rien n'est stocké).
final Map<int, List<NotifLine>> _history = {};
const _maxLines = 6;

/// Ajoute les nouveaux messages à l'historique d'une notification et renvoie ce qu'il faut afficher.
/// [unread] : nombre de messages non lus connu du serveur ; on n'en garde pas plus (les plus anciens
/// ont été lus entre-temps, ailleurs).
List<NotifLine> rememberNotifLines(int id, List<NotifLine> lines, {int? unread}) {
  final list = _history.putIfAbsent(id, () => []);
  for (final l in lines) {
    if (list.any((o) => o.ts == l.ts && o.key == l.key && o.text == l.text)) continue;
    list.add(l);
  }
  list.sort((a, b) => a.ts.compareTo(b.ts));
  var keep = _maxLines;
  if (unread != null && unread > 0) keep = keep < unread ? keep : unread;
  if (keep < lines.length) keep = lines.length > _maxLines ? _maxLines : lines.length;
  if (list.length > keep) list.removeRange(0, list.length - keep);
  return List.of(list);
}

/// Notification retirée (conversation lue) : on oublie son historique. null = toutes.
void forgetNotifHistory(int? id) {
  if (id == null) {
    _history.clear();
  } else {
    _history.remove(id);
  }
}

/// Salon fictif de la notification d'essai.
const kWatchTestRoom = '!essai-montre';
const _testNotifId = 7410;

class WatchSupport {
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  static const prefKey = 'watchReplies';
  static const defaults = ['OK 👍', 'J\'arrive', 'Je te rappelle', 'Merci !', 'Je te réponds dès que possible'];

  /// Réponses toutes prêtes proposées sous « Répondre » (montre et téléphone).
  static Future<List<String>> quickReplies({bool all = false}) async {
    try {
      final p = await SharedPreferences.getInstance();
      final l = (p.getStringList(prefKey) ?? defaults).where((s) => s.trim().isNotEmpty);
      return (all ? l : l.take(8)).toList();
    } catch (_) {
      return defaults;
    }
  }

  static Future<void> saveQuickReplies(List<String> l) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(prefKey, l);
  }

  /// « Messagerie connectée » reste sur le téléphone (jamais envoyée à la montre).
  static Future<void> keepServiceOnPhone() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _ch.invokeMethod('watchQuiet');
    } catch (_) {}
  }

  /// Notification d'essai, avec Répondre et Marquer comme lu, pour vérifier la montre.
  static Future<void> sendTest() async {
    final plugin = FlutterLocalNotificationsPlugin();
    await initLocalNotifications(plugin);
    await showMessageNotification(
      plugin,
      id: _testNotifId,
      title: 'Messagerie · Essai',
      body: 'Ceci est un essai. Réponds depuis ta montre pour vérifier !',
      roomId: kWatchTestRoom,
      eventId: null,
      lines: [
        NotifLine(
          who: 'Messagerie',
          key: 'essai',
          text: 'Ceci est un essai. Réponds depuis ta montre pour vérifier !',
          ts: DateTime.now().millisecondsSinceEpoch,
        ),
      ],
      network: 'Essai',
    );
  }

  /// Réponse à la notification d'essai : rien n'est envoyé, on confirme juste que ça marche.
  static Future<void> answerTest(FlutterLocalNotificationsPlugin plugin, NotificationResponse r) async {
    forgetNotifHistory(_testNotifId);
    await plugin.cancel(id: _testNotifId);
    if (r.actionId != 'reply') return;
    await showMessageNotification(
      plugin,
      id: _testNotifId + 1,
      title: 'Montre OK ✓',
      body: 'Réponse bien reçue : « ${(r.input ?? '').trim()} ». Rien n\'a été envoyé.',
    );
  }
}

/// Réglages → Montre connectée : guide simple + réponses rapides + essai.
class WatchPage extends StatefulWidget {
  const WatchPage({super.key});
  @override
  State<WatchPage> createState() => _WatchPageState();
}

class _WatchPageState extends State<WatchPage> {
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  static const _samsung = 'com.samsung.android.app.watchmanager';
  static const _garmin = 'com.garmin.android.apps.connectmobile';
  static const _wear = 'com.google.android.apps.wear.companion';

  List<String> _replies = [];
  Set<String> _installed = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await WatchSupport.quickReplies();
    var inst = <String>{};
    try {
      final l = await _ch.invokeMethod('installed', {
        'packages': [_samsung, _garmin, _wear],
      }) as List?;
      inst = {for (final e in l ?? const []) '$e'};
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _replies = r;
      _installed = inst;
    });
  }

  Future<void> _open(String pkg) async {
    try {
      final ok = await _ch.invokeMethod('openApp', {'package': pkg}) == true;
      if (!ok && mounted) toast(context, 'Appli introuvable sur ce téléphone.');
    } catch (_) {}
  }

  Future<void> _saveReplies() async {
    await WatchSupport.saveQuickReplies(_replies);
    if (mounted) setState(() {});
  }

  Future<void> _editReply([int? index]) async {
    final c = TextEditingController(text: index == null ? '' : _replies[index]);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(index == null ? 'Nouvelle réponse' : 'Modifier la réponse'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(hintText: 'Ex. : J\'arrive dans 5 min'),
          onSubmitted: (t) => Navigator.pop(ctx, t),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('OK')),
        ],
      ),
    );
    final t = v?.trim() ?? '';
    if (t.isEmpty) return;
    if (index == null) {
      _replies.add(t);
    } else {
      _replies[index] = t;
    }
    await _saveReplies();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = scheme.onSurfaceVariant;
    Widget card(List<Widget> children) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
    Widget header(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 6),
      child: Text(t.toUpperCase(), style: TextStyle(fontSize: 12.5, letterSpacing: 0.4, color: muted)),
    );
    Widget step(String n, String t) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 22, child: Text(n, style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600))),
        Expanded(child: Text(t)),
      ]),
    );
    Widget watch({
      required IconData icon,
      required Color color,
      required String name,
      required List<String> steps,
      required String can,
      String? pkg,
      String? appName,
    }) =>
        ExpansionTile(
          leading: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
            child: Icon(icon, color: Colors.white, size: 19),
          ),
          title: Text(name),
          shape: const Border(),
          childrenPadding: const EdgeInsets.only(bottom: 12),
          children: [
            for (var i = 0; i < steps.length; i++) step('${i + 1}.', steps[i]),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(can, style: TextStyle(color: muted, fontSize: 13.5)),
            ),
            if (pkg != null && _installed.contains(pkg))
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    onPressed: () => _open(pkg),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: Text('Ouvrir $appName'),
                  ),
                ),
              ),
          ],
        );

    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      appBar: AppBar(title: const Text('Montre connectée'), backgroundColor: scheme.surfaceContainerLowest),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
            child: Text(
              'Tes messages arrivent sur ta montre avec le nom de la personne et le réseau. '
              'Ils disparaissent de la montre dès que tu les lis ailleurs.',
              style: TextStyle(color: muted),
            ),
          ),
          const SizedBox(height: 12),
          card([
            ListTile(
              leading: const Icon(Icons.watch_outlined),
              title: const Text('Envoyer une notification d\'essai'),
              subtitle: const Text('Regarde ta montre, puis essaie « Répondre ». Rien n\'est envoyé à personne.'),
              onTap: () async {
                await WatchSupport.sendTest();
                if (context.mounted) toast(context, 'Essai envoyé : regarde ta montre ⌚');
              },
            ),
          ]),
          header('Ma montre'),
          card([
            watch(
              icon: Icons.watch,
              color: const Color(0xFF1428A0),
              name: 'Samsung Galaxy Watch',
              pkg: _samsung,
              appName: 'Galaxy Wearable',
              steps: const [
                'Ouvre Galaxy Wearable sur le téléphone.',
                'Paramètres de la montre → Notifications → Paramètres des notifications de l\'application (ou « Plus »).',
                'Active « Messagerie ». C\'est tout.',
              ],
              can: 'Sur la montre : lire, Répondre (réponses rapides, dictée, clavier, emoji) et Marquer comme lu.',
            ),
            Divider(height: 1, indent: 60, color: scheme.outlineVariant.withValues(alpha: 0.5)),
            watch(
              icon: Icons.directions_run,
              color: const Color(0xFF007CC3),
              name: 'Garmin (Forerunner…)',
              pkg: _garmin,
              appName: 'Garmin Connect',
              steps: const [
                'Ouvre Garmin Connect → Appareils Garmin → ta montre → Notifications et alertes → Notifications des applications.',
                'Vérifie que « Messagerie » est activée (si une liste d\'applis est proposée).',
                'Plus bas sur cette page, masque « Messagerie connectée » : la montre ne vibrera que pour les vrais messages.',
              ],
              can: 'Sur une Forerunner 55 : lire et effacer. « Répondre » avec un texte tout prêt n\'existe chez Garmin '
                  'que pour certains modèles et surtout pour les SMS ; si ta montre le propose sous un message, '
                  'utilise-le, sinon réponds depuis le téléphone.',
            ),
            Divider(height: 1, indent: 60, color: scheme.outlineVariant.withValues(alpha: 0.5)),
            watch(
              icon: Icons.watch_later_outlined,
              color: const Color(0xFF34A853),
              name: 'Autre montre Wear OS (Pixel Watch…)',
              pkg: _wear,
              appName: 'l\'appli de la montre',
              steps: const [
                'Ouvre l\'appli de ta montre sur le téléphone → Notifications.',
                'Vérifie que « Messagerie » est activée.',
              ],
              can: 'Comme sur Samsung : lire, Répondre et Marquer comme lu.',
            ),
          ]),
          header('Réponses rapides'),
          card([
            for (var i = 0; i < _replies.length; i++) ...[
              if (i > 0) Divider(height: 1, indent: 16, color: scheme.outlineVariant.withValues(alpha: 0.5)),
              ListTile(
                title: Text(_replies[i]),
                onTap: () => _editReply(i),
                trailing: IconButton(
                  tooltip: 'Retirer',
                  icon: Icon(Icons.remove_circle_outline, color: muted),
                  onPressed: () {
                    _replies.removeAt(i);
                    _saveReplies();
                  },
                ),
              ),
            ],
            if (_replies.isNotEmpty) Divider(height: 1, indent: 16, color: scheme.outlineVariant.withValues(alpha: 0.5)),
            if (_replies.length < 8)
              ListTile(
                leading: Icon(Icons.add, color: scheme.primary),
                title: Text('Ajouter une réponse', style: TextStyle(color: scheme.primary)),
                onTap: () => _editReply(),
              ),
            if (!listEquals(_replies, WatchSupport.defaults))
              ListTile(
                leading: Icon(Icons.restart_alt, color: muted),
                title: const Text('Revenir aux réponses de départ'),
                onTap: () {
                  _replies = List.of(WatchSupport.defaults);
                  _saveReplies();
                },
              ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 6, 32, 0),
            child: Text('Proposées sous « Répondre », sur la montre comme sur le téléphone.',
                style: TextStyle(color: muted, fontSize: 13)),
          ),
          header('Pour une montre plus calme'),
          card([
            const QuietNotifTile(leading: Icon(Icons.visibility_off_outlined)),
            ListTile(
              leading: const Icon(Icons.notifications_off_outlined),
              title: const Text('Une seule notification par message'),
              subtitle: const Text('Coupe celles de WhatsApp, Messages… pour que la montre ne vibre pas deux fois.'),
              trailing: Icon(Icons.chevron_right, color: muted.withValues(alpha: 0.6)),
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DuplicatesPage())),
            ),
          ]),
        ],
      ),
    );
  }
}
