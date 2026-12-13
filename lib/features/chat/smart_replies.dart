import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../core/app.dart';
import '../../core/models.dart';

/// Réponses proposées par Claude d'après les derniers messages de la conversation.
/// Le serveur détient la clé (route /_suggest) ; s'il ne l'a pas, l'appli garde ses réponses rapides habituelles.
class SmartReplies {
  static final Map<String, List<String>> _cache = {}; // dernier message reçu -> réponses
  static final Map<String, Future<List<String>>> _inFlight = {};
  static DateTime? _offUntil; // service absent : on ne redemande pas tout de suite
  /// Louis ne veut pas de clé API payante : pas d'appel au serveur, seulement « Demander à Claude ».
  /// Passer à true si une clé est un jour posée sur le serveur (route /_suggest).
  static const serverEnabled = false;

  /// Réponses prêtes pour ce contact ; null = à demander (dernier message reçu pas encore traité).
  static List<String>? ready(Contact c) {
    final k = _key(c);
    if (!serverEnabled || k == null || store.api?.accessToken == null) return const [];
    return _cache[k];
  }

  /// Le dernier message vient de l'autre personne : une réponse est attendue.
  static bool awaitsReply(Contact c) => _key(c) != null;

  /// Sans clé sur le serveur : la conversation part dans l'appli Claude (ton abonnement, aucun coût en plus).
  /// Claude propose 3 réponses et peut envoyer celle que tu choisis avec le connecteur Messagerie, après ton « oui ».
  static Future<bool> askClaude(Contact c) async {
    final msgs = store.mergedTimeline(c).where((m) => !m.deleted && m.body.trim().isNotEmpty && !m.pending).toList();
    final last = msgs.length > 20 ? msgs.sublist(msgs.length - 20) : msgs;
    String line(Msg m) {
      final t = m.isAudio ? '(message vocal)' : m.isImage ? '(photo)' : m.body.replaceAll('\n', ' ');
      return '${m.mine ? 'Moi' : c.name} : ${t.length > 300 ? '${t.substring(0, 300)}…' : t}';
    }

    final lines = last.map(line).toList();
    // l'adresse claude.ai a une longueur limitée : on garde les messages les plus récents
    while (lines.length > 3 && lines.join('\n').length > 4000) {
      lines.removeAt(0);
    }
    final text = 'Propose-moi 3 réponses courtes et différentes au dernier message de ${c.name}, '
        'écrites comme moi (même ton, même tutoiement, mêmes emojis que mes messages « Moi »). '
        'Quand j\'en choisis une, envoie-la à ${c.name} avec le connecteur Messagerie, après mon accord.\n\n'
        '${lines.join('\n')}';
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        return await const MethodChannel('fr.louis.messagerie/snap').invokeMethod<bool>('shareToClaude', {'text': text}) ??
            false;
      } catch (_) {}
    }
    // PC et web : nouvelle conversation claude.ai déjà remplie (copie aussi dans le presse-papiers par sécurité)
    await Clipboard.setData(ClipboardData(text: text));
    return launchUrl(Uri.https('claude.ai', '/new', {'q': text}), mode: LaunchMode.externalApplication);
  }

  static String? _key(Contact c) {
    final msgs = store.mergedTimeline(c);
    if (msgs.isEmpty) return null;
    final last = msgs.last;
    // seulement quand le dernier message vient de l'autre personne et contient du texte
    if (last.mine || last.deleted || last.msgtype != 'm.text' || last.body.trim().isEmpty) return null;
    return '${c.key}|${last.eventId}';
  }

  static Future<List<String>> fetch(Contact c) async {
    final k = _key(c);
    final api = store.api;
    if (k == null || api?.accessToken == null) return const [];
    if (_cache[k] != null) return _cache[k]!;
    if (_offUntil != null && DateTime.now().isBefore(_offUntil!)) return _cache[k] = const [];
    return _inFlight[k] ??= _ask(c, k).whenComplete(() => _inFlight.remove(k));
  }

  static Future<List<String>> _ask(Contact c, String k) async {
    final api = store.api!;
    final msgs = store
        .mergedTimeline(c)
        .where((m) => !m.deleted && m.body.trim().isNotEmpty && !m.pending)
        .toList();
    final last = msgs.length > 30 ? msgs.sublist(msgs.length - 30) : msgs;
    final body = {
      'name': c.name,
      'messages': [
        for (final m in last)
          {
            'me': m.mine,
            'text': m.isAudio
                ? '(message vocal)'
                : m.isImage
                    ? '(photo)'
                    : m.body,
          }
      ],
    };
    final base = api.homeserver.endsWith('/') ? api.homeserver.substring(0, api.homeserver.length - 1) : api.homeserver;
    try {
      final r = await http
          .post(Uri.parse('$base/_suggest'),
              headers: {'Authorization': 'Bearer ${api.accessToken}', 'Content-Type': 'application/json'},
              body: jsonEncode(body))
          .timeout(const Duration(seconds: 25));
      if (r.statusCode == 200) {
        final l = [
          for (final x in (jsonDecode(utf8.decode(r.bodyBytes))['replies'] as List? ?? const []))
            if ('$x'.trim().isNotEmpty) '$x'.trim()
        ];
        _cache[k] = l;
        return l;
      }
      if (r.statusCode == 503 || r.statusCode == 404 || r.statusCode == 405) {
        _offUntil = DateTime.now().add(const Duration(hours: 1));
      }
    } catch (_) {}
    return _cache[k] = const []; // pas de nouvel essai pour ce message : les réponses rapides restent là
  }
}
