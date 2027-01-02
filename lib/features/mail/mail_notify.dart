import 'dart:convert';

import 'package:bandeau/bandeau.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../../core/diag.dart';
import '../notifications/notifications.dart';
import 'mail_service.dart';

/// Faut-il annoncer un e-mail de [fromEmail] ? 'off' : jamais ; 'important' : expéditeurs importants ; 'all' : tous.
bool mailWorthNotify(String mode, List<String> important, String fromEmail) => switch (mode) {
      'all' => true,
      'important' => important.contains(fromEmail.trim().toLowerCase()),
      _ => false,
    };

/// Appli fermée (réveil par push ou vérification toutes les 15 min) : nouveaux e-mails → notifications,
/// selon le réglage « E-mails » des notifications. Au plus une vérification toutes les 4 min.
/// Les boîtes viennent du compte (comme dans l'appli) : rien de plus n'est gardé sur le téléphone.
Future<void> checkMailInBackground(
    FlutterLocalNotificationsPlugin plugin, http.Client client, SharedPreferences p, String hs, String token, String? me) async {
  final mode = p.getString('mailNotify') ?? 'off';
  if (mode == 'off' || me == null || !MailService.supported) return;
  final now = DateTime.now().millisecondsSinceEpoch;
  if (now - (p.getInt('mailCheckAt') ?? 0) < 4 * 60 * 1000) return;
  await p.setInt('mailCheckAt', now);
  final res = await client
      .get(Uri.parse('$hs/_matrix/client/v3/user/${Uri.encodeComponent(me)}/account_data/${AppStore.mailType}'),
          headers: {'Authorization': 'Bearer $token'})
      .timeout(const Duration(seconds: 20));
  if (res.statusCode != 200) return;
  final cfg = jsonDecode(utf8.decode(res.bodyBytes));
  final accounts = [
    for (final a in (cfg is Map ? (cfg['accounts'] as List? ?? const []) : const [])) if (a is Map) MailAccount.fromJson(a),
    if (cfg is Map && cfg['email'] is String) MailAccount.fromJson(cfg),
  ];
  final important = p.getStringList('importantSenders') ?? const <String>[];
  for (final a in accounts) {
    try {
      final key = 'mailUid.${a.email.toLowerCase()}';
      final (top, fresh) = await MailService.newSince(a, p.getInt(key));
      await p.setInt(key, top);
      final keep = fresh
          .where((m) => now - m.date.millisecondsSinceEpoch < const Duration(hours: 12).inMilliseconds)
          .where((m) => mailWorthNotify(mode, important, m.fromEmail))
          .take(5);
      for (final m in keep) {
        await showMailNotification(plugin, m);
        Diag.count('mail_notifie');
      }
    } catch (e, st) {
      Diag.error('mail_fond', e, st);
    }
  }
}

Future<void> showMailNotification(FlutterLocalNotificationsPlugin plugin, MailItem m) async {
  final id = 'mail|${m.account}|${m.uid}'.hashCode;
  final stay = await bannerStaySeconds();
  await plugin.show(
      id: id,
      title: '✉️ ${m.fromName.isEmpty ? m.fromEmail : m.fromName}',
      body: m.subject,
      payload: jsonEncode({'mail': m.account}),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          messagesChannelId,
          'Messages',
          importance: Importance.max,
          priority: Priority.max,
          category: AndroidNotificationCategory.email,
          styleInformation: BigTextStyleInformation(m.subject, summaryText: m.account),
          when: m.date.millisecondsSinceEpoch,
          fullScreenIntent: stay > 0,
        ),
        windows: const WindowsNotificationDetails(),
      ),
    );
  if (stay > 0) await endBannerAfter(id, stay);
}

/// Ajoute ou retire un expéditeur important (synchronisé sur tous les appareils).
Future<void> setImportantSender(String email, bool on) async {
  final e = email.trim().toLowerCase();
  final list = store.settings.importantSenders;
  list.remove(e);
  if (on) list.add(e);
  await store.saveSettings();
}

/// Réglages → Notifications → E-mails : Aucune / Importants uniquement / Tous, et les expéditeurs importants.
class MailNotifyPage extends StatefulWidget {
  const MailNotifyPage({super.key});
  @override
  State<MailNotifyPage> createState() => _MailNotifyPageState();
}

class _MailNotifyPageState extends State<MailNotifyPage> {
  List<(String, String, int)>? _suggest;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadSuggestions();
  }

  Future<void> _loadSuggestions() async {
    if (!MailService.supported) return;
    setState(() => _loading = true);
    await store.loadMailConfig();
    final out = <(String, String, int)>[];
    for (final a in store.mailAccounts) {
      try {
        out.addAll(await MailService.frequentRecipients(MailAccount.fromJson(a)));
      } catch (_) {}
    }
    out.sort((x, y) => y.$3.compareTo(x.$3));
    if (mounted) {
      setState(() {
        _suggest = out;
        _loading = false;
      });
    }
  }

  Future<void> _mode(String v) async {
    setState(() => store.settings.mailNotify = v);
    await store.saveSettings();
  }

  @override
  Widget build(BuildContext context) {
    final s = store.settings;
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final noMail = store.mailAccounts.isEmpty;
    final suggestions = (_suggest ?? const []).where((x) => !s.isImportantSender(x.$1)).take(6).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Notifications des e-mails')),
      body: ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
        if (noMail)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
            child: Text('Ajoute d\'abord une boîte e-mail (accueil → E-mails).', style: TextStyle(color: muted)),
          ),
        RadioGroup<String>(
          groupValue: s.mailNotify,
          onChanged: (v) => v == null ? null : _mode(v),
          child: const Column(children: [
            RadioListTile<String>(value: 'off', title: Text('Aucune')),
            RadioListTile<String>(
                value: 'important', title: Text('Importants uniquement'), subtitle: Text('Seulement les expéditeurs marqués ⭐')),
            RadioListTile<String>(value: 'all', title: Text('Tous les e-mails')),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: Text('Vérifiés toutes les 15 minutes environ, même appli fermée.', style: TextStyle(fontSize: 12, color: muted)),
        ),
        const Divider(height: 32),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text('EXPÉDITEURS IMPORTANTS', style: TextStyle(fontSize: 12, color: muted, letterSpacing: 0.5)),
        ),
        if (s.importantSenders.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            child: Text('Aucun pour l\'instant. Dans un e-mail : ⋮ → « Expéditeur important ».', style: TextStyle(color: muted)),
          ),
        for (final e in s.importantSenders)
          ListTile(
            leading: const Icon(Icons.star_rounded, color: Color(0xFFFFB300)),
            title: Text(e),
            trailing: IconButton(
              tooltip: 'Retirer',
              icon: const Icon(Icons.close),
              onPressed: () async {
                await setImportantSender(e, false);
                if (mounted) setState(() {});
              },
            ),
          ),
        if (_loading)
          const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
        else if (suggestions.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text('SUGGESTIONS : TU LEUR ÉCRIS SOUVENT', style: TextStyle(fontSize: 12, color: muted, letterSpacing: 0.5)),
          ),
          for (final x in suggestions)
            ListTile(
              leading: const Icon(Icons.star_border_rounded),
              title: Text(x.$2),
              subtitle: x.$2 == x.$1 ? null : Text(x.$1),
              trailing: TextButton(
                onPressed: () async {
                  await setImportantSender(x.$1, true);
                  if (mounted) setState(() {});
                },
                child: const Text('Ajouter'),
              ),
            ),
        ],
      ]),
    );
  }
}
