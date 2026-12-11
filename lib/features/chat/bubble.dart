import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../notifications/notifications.dart';
import 'floating_note.dart';

/// Android 11 et plus : une conversation entière en mini-fenêtre (« bulle ») par-dessus toutes les
/// applis. On y lit, répond, réagit comme dans l'appli. Si Android a coupé les bulles pour Messagerie,
/// un appui ouvre le bon réglage puis la bulle s'ouvre toute seule au retour. Sans bulles (vieil
/// Android, ou refus), repli : dernier message en « image dans l'image ».
class Bubble {
  Bubble._();
  static const _ch = MethodChannel('fr.louis.messagerie/bulle');

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Vrai dans la mini-fenêtre elle-même (point d'entrée bubbleMain).
  static bool inBubble = false;

  /// Dans la bulle : la conversation affichée.
  static final key = ValueNotifier<String?>(null);

  static AppLifecycleListener? _waitReturn;

  /// Dans la bulle : quelle conversation montrer (et ses changements).
  static Future<void> initInBubble() async {
    inBubble = true;
    _ch.setMethodCallHandler((c) async {
      if (c.method == 'key' && c.arguments is String) key.value = c.arguments as String;
      return null;
    });
    try {
      key.value = await _ch.invokeMethod<String>('key');
    } catch (_) {}
  }

  /// Dans la bulle : rouvre la conversation dans l'appli en plein écran.
  static Future<void> expand() async {
    try {
      await _ch.invokeMethod('expand');
    } catch (_) {}
  }

  /// Ouvre la conversation en mini-fenêtre par-dessus les autres applis.
  static Future<void> open(BuildContext context, Contact c) async {
    final r = await _show(c);
    if (!context.mounted) return;
    switch (r) {
      case 'ok':
        toast(
          context,
          'Mini-fenêtre ouverte : touche la bulle pour l\'ouvrir ou la réduire, glisse-la en bas pour la fermer',
        );
      case 'refuse':
      case 'notifs':
        await _askPermission(context, c, notifs: r == 'notifs');
      default:
        _fallback(context, c, why: r == 'non' ? 'Ce téléphone ne sait pas faire les bulles' : null);
    }
  }

  static Future<String> _show(Contact c) async {
    try {
      final api = store.api;
      final face = store.avatarOf(c);
      if (api != null && face != null) {
        try {
          await loadNotifAvatars({c.key: face}, api.homeserver, api.accessToken ?? '');
        } catch (_) {}
      }
      final r = await _ch.invokeMethod<String>('show', {
        'key': c.key,
        'name': c.name,
        if (notifAvatar(c.key) != null) 'icon': notifAvatar(c.key),
      });
      return r ?? 'erreur';
    } catch (_) {
      return 'erreur';
    }
  }

  /// Bulles coupées : on explique en une phrase, un appui ouvre le réglage, la bulle s'ouvre au retour.
  static Future<void> _askPermission(BuildContext context, Contact c, {required bool notifs}) async {
    final go = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.bubble_chart_outlined, size: 40),
              const SizedBox(height: 12),
              Text(
                'Mini-fenêtre par-dessus les applis',
                textAlign: TextAlign.center,
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Text(
                notifs
                    ? 'Android a besoin des notifications de Messagerie pour afficher la mini-fenêtre. '
                          'Active-les, puis reviens : elle s\'ouvrira toute seule.'
                    : 'Android demande d\'autoriser les « bulles » une fois. Choisis « Toutes les conversations », '
                          'puis reviens : la mini-fenêtre s\'ouvrira toute seule.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: () => Navigator.pop(ctx, 'settings'), child: const Text('Autoriser')),
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'pip'),
                child: const Text('Plutôt le dernier message en petite fenêtre'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted) return;
    if (go == 'pip') return _fallback(context, c);
    if (go != 'settings') return;
    try {
      await _ch.invokeMethod('settings', {'notifs': notifs});
    } catch (_) {}
    // au retour du réglage : on réessaie une seule fois, sans redemander
    _waitReturn?.dispose();
    _waitReturn = AppLifecycleListener(
      onResume: () async {
        _waitReturn?.dispose();
        _waitReturn = null;
        final r = await _show(c);
        final ctx = appNavigatorKey.currentContext;
        if (ctx == null || !ctx.mounted) return;
        toast(
          ctx,
          r == 'ok' ? 'Mini-fenêtre ouverte' : 'Bulles toujours coupées : la mini-fenêtre n\'a pas pu s\'ouvrir',
        );
      },
    );
  }

  /// Repli : le dernier message (texte, photo, vidéo, liste) en petite fenêtre « image dans l'image ».
  static void _fallback(BuildContext context, Contact c, {String? why}) {
    final t = store.mergedTimeline(c);
    final last = t.reversed.where(canFloat).firstOrNull;
    if (last == null) {
      toast(context, why ?? 'La mini-fenêtre n\'a pas pu s\'ouvrir');
      return;
    }
    FloatingNote.show(last);
    toast(
      context,
      '${why == null ? '' : '$why. '}Dernier message gardé en petite fenêtre : quitte l\'appli, il reste à l\'écran',
    );
  }
}
