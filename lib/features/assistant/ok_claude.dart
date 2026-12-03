import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';

/// « Ok Claude » : le téléphone écoute ces deux mots (100 % sur l'appareil, rien n'est envoyé)
/// et ouvre l'appli Claude. Désactivé par défaut, interrupteur dans les Réglages.
class OkClaude {
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<Map<String, dynamic>> status() async {
    if (!available) return const {};
    try {
      return Map<String, dynamic>.from(await _ch.invokeMethod('okClaudeStatus') as Map);
    } catch (_) {
      return const {};
    }
  }

  /// Au lancement de l'appli et à chaque retour dedans : relance l'écoute si elle était activée mais arrêtée
  /// (Android l'arrête parfois et ne permet de la relancer que depuis l'appli visible), ou réessaie après une erreur.
  static Future<void> resumeIfEnabled() async {
    if (!available) return;
    final s = await status();
    if (s['enabled'] == true && (s['state'] == 'off' || s['state'] == 'error')) {
      try {
        await _ch.invokeMethod('okClaudeStart', {'server': store.api?.homeserver});
      } catch (_) {}
    }
  }

  static AppLifecycleListener? _resumeWatch;

  /// Surveille les retours dans l'appli pour relancer « Ok Claude » si besoin.
  static void watchResume() {
    if (!available || _resumeWatch != null) return;
    _resumeWatch = AppLifecycleListener(onResume: () => unawaited(resumeIfEnabled()));
  }

  /// Message vocal dans Messagerie : on libère le micro.
  static Future<void> pause(bool p) async {
    if (!available) return;
    try {
      await _ch.invokeMethod('okClaudePause', {'pause': p});
    } catch (_) {}
  }

  static Future<void> stop() async {
    try {
      await _ch.invokeMethod('okClaudeStop');
    } catch (_) {}
  }

  /// Activation guidée. Renvoie vrai si l'écoute est lancée.
  static Future<bool> enable(BuildContext context) async {
    final ok = await confirm(
        context,
        'Ok Claude',
        'Dis « Ok Claude » et l\'appli Claude s\'ouvre, même écran éteint ou dans une autre appli.\n\n'
            '• L\'écoute se fait entièrement sur ton téléphone : rien n\'est enregistré ni envoyé.\n'
            '• Un petit modèle vocal français (40 Mo) est téléchargé une fois, de préférence en Wi-Fi.\n'
            '• Consomme un peu plus de batterie (micro actif en continu).\n'
            '• Une petite notification « Ok Claude » reste affichée tant que c\'est actif.',
        ok: 'Activer');
    if (!ok || !context.mounted) return false;
    if (!await AudioRecorder().hasPermission()) {
      if (context.mounted) toast(context, 'Autorise le micro pour utiliser « Ok Claude »');
      return false;
    }
    final started = await _ch.invokeMethod<bool>('okClaudeStart', {'server': store.api?.homeserver}) ?? false;
    if (!started) {
      if (context.mounted) toast(context, 'Impossible de démarrer l\'écoute. Ouvre Messagerie et réessaie.');
      return false;
    }
    final s = await status();
    if (!context.mounted) return true;
    if (s['claude'] != true) {
      final go = await confirm(context, 'Installer Claude',
          'L\'appli Claude n\'est pas encore sur ce téléphone. Installe-la depuis le Play Store pour que « Ok Claude » l\'ouvre.',
          ok: 'Play Store');
      if (go && context.mounted) {
        await openUrl(context, Uri.parse('https://play.google.com/store/apps/details?id=com.anthropic.claude'));
      }
    } else if (s['overlay'] != true) {
      final go = await confirm(
          context,
          'Ouvrir Claude directement',
          'Pour que Claude s\'ouvre tout seul par-dessus tes applis, Android demande une autorisation : '
              'sur l\'écran suivant, active « Messagerie ».\n\nSans elle, une notification « Ok Claude » apparaît en haut et tu la touches.',
          ok: 'Autoriser');
      if (go) await _ch.invokeMethod('openOverlay');
    }
    return true;
  }

  static String describe(Map<String, dynamic> s) {
    if (s['enabled'] != true) return 'Désactivé';
    return switch (s['state']) {
      'download' => 'Téléchargement du modèle vocal… ${s['progress'] ?? 0} %',
      'listening' => s['overlay'] == true ? 'À l\'écoute' : 'À l\'écoute · ouverture par notification',
      'paused' => 'En pause (micro utilisé)',
      'error' => 'Erreur : ${s['error'] ?? 'inconnue'} (désactive puis réactive)',
      _ => 'Démarrage…',
    };
  }
}

/// Interrupteur « Ok Claude » des Réglages, avec l'état en direct.
class OkClaudeTile extends StatefulWidget {
  final Widget leading;
  const OkClaudeTile({super.key, required this.leading});
  @override
  State<OkClaudeTile> createState() => _OkClaudeTileState();
}

const _ch = MethodChannel('fr.louis.messagerie/snap');

class _OkClaudeTileState extends State<OkClaudeTile> {
  Map<String, dynamic> _s = const {};
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _load();
    _t = Timer.periodic(const Duration(seconds: 2), (_) => _load());
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final s = await OkClaude.status();
    if (mounted) setState(() => _s = s);
  }

  @override
  Widget build(BuildContext context) {
    final on = _s['enabled'] == true;
    final tile = SwitchListTile.adaptive(
      secondary: widget.leading,
      title: const Text('Ok Claude'),
      subtitle: Text(OkClaude.describe(_s)),
      value: _s['enabled'] == true,
      onChanged: (v) async {
        if (v) {
          await OkClaude.enable(context);
        } else {
          await OkClaude.stop();
        }
        _load();
      },
    );
    if (!on || _s['claude'] != true) return tile;
    final voice = _s['assistant'] == true;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      tile,
      SwitchListTile.adaptive(
        secondary: const Icon(Icons.battery_saver_outlined),
        title: const Text('Économie si batterie faible'),
        subtitle: const Text('Sous 15 % (hors charge), « Ok Claude » se met en pause. Désactivé : toujours à l\'écoute.'),
        value: _s['saver'] == true,
        onChanged: (v) async {
          await _ch.invokeMethod('okClaudeSaver', {'on': v}).catchError((_) => null);
          _load();
        },
      ),
      ListTile(
        leading: Icon(voice ? Icons.mic : Icons.mic_none, color: voice ? Colors.green : null),
        title: const Text('Ouvrir Claude directement en mode vocal'),
        subtitle: Text(voice
            ? 'Activé : Claude est ton assistant par défaut, « Ok Claude » lance le mode vocal.'
            : 'Choisis Claude comme « Assistant numérique » dans les applis par défaut d\'Android. Sinon, « Ok Claude » ouvre une nouvelle conversation.'),
        trailing: voice ? null : const Icon(Icons.chevron_right),
        onTap: voice ? null : () => _ch.invokeMethod('openDefaultApps').catchError((_) => null),
      ),
    ]);
  }
}
