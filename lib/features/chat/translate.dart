import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_language_id/google_mlkit_language_id.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

import '../../core/app.dart';

/// Noms français des langues les plus courantes (sinon « Traduit » tout court).
const _names = {
  'en': 'l\'anglais', 'es': 'l\'espagnol', 'it': 'l\'italien', 'pt': 'le portugais', 'de': 'l\'allemand',
  'nl': 'le néerlandais', 'ar': 'l\'arabe', 'tr': 'le turc', 'ru': 'le russe', 'uk': 'l\'ukrainien', 'pl': 'le polonais',
  'ro': 'le roumain', 'zh': 'le chinois', 'ja': 'le japonais', 'ko': 'le coréen', 'el': 'le grec', 'hi': 'l\'hindi',
  'vi': 'le vietnamien', 'th': 'le thaï', 'sv': 'le suédois', 'da': 'le danois', 'cs': 'le tchèque', 'hr': 'le croate',
};
String translatedFrom(String code) => _names[code] == null ? 'Traduit' : 'Traduit depuis ${_names[code]}';

/// Texte assez long pour reconnaître sa langue sans se tromper (ni « ok », ni un lien, ni des emojis).
String? translatable(Msg m) {
  if (m.mine || m.deleted || m.msgtype != 'm.text') return null;
  final t = m.body.replaceAll(RegExp(r'(https?://|www\.)\S+'), ' ').trim();
  final letters = RegExp(r'\p{L}', unicode: true).allMatches(t).length;
  final asian = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]').hasMatch(t);
  return letters >= (asian ? 4 : 14) ? t : null;
}

/// Traduction en français faite sur le téléphone (ML Kit) : aucun texte n'est envoyé. La langue (30 Mo environ)
/// est téléchargée une seule fois, à la première traduction.
class Translate {
  static bool get available =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android && store.settings.translateButton;

  static final Map<String, Future<String?>> _lang = {}; // message -> langue étrangère, ou null
  static final Map<String, String> done = {}; // message -> traduction

  /// Langue du message s'il est étranger et traduisible, sinon null.
  static Future<String?> foreign(Msg m) => _lang[m.eventId] ??= () async {
        final text = translatable(m);
        if (text == null) return null;
        final id = LanguageIdentifier(confidenceThreshold: 0.65);
        try {
          final code = (await id.identifyLanguage(text)).split('-').first;
          if (code == 'fr' || code == 'und') return null;
          return TranslateLanguage.values.any((l) => l.bcpCode == code) ? code : null;
        } catch (_) {
          return null;
        } finally {
          unawaited(id.close().catchError((_) {}));
        }
      }();

  static Future<String> toFrench(Msg m, String code) async {
    final t = OnDeviceTranslator(
        sourceLanguage: TranslateLanguage.values.firstWhere((l) => l.bcpCode == code), targetLanguage: TranslateLanguage.french);
    try {
      // les modèles manquants se téléchargent avant la traduction
      final models = OnDeviceTranslatorModelManager();
      for (final l in {code, 'fr'}) {
        if (!await models.isModelDownloaded(l)) await models.downloadModel(l, isWifiRequired: false);
      }
      return done[m.eventId] = await t.translateText(m.body).timeout(const Duration(seconds: 60));
    } finally {
      unawaited(t.close().catchError((_) {}));
    }
  }
}

/// Sous un message étranger : « Traduire », puis le texte en français.
class TranslateLine extends StatefulWidget {
  final Msg msg;
  final Color color;
  const TranslateLine({super.key, required this.msg, required this.color});
  @override
  State<TranslateLine> createState() => _TranslateLineState();
}

class _TranslateLineState extends State<TranslateLine> {
  String? _code;
  bool _busy = false, _failed = false, _shown = true;

  @override
  void initState() {
    super.initState();
    Translate.foreign(widget.msg).then((c) {
      if (mounted && c != null) setState(() => _code = c);
    });
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      await Translate.toFrench(widget.msg, _code!);
    } catch (_) {
      _failed = true;
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_code == null) return const SizedBox.shrink();
    final soft = widget.color.withValues(alpha: 0.8);
    final text = Translate.done[widget.msg.eventId];
    final label = _busy
        ? 'Traduction… (la première fois, la langue se télécharge)'
        : _failed
            ? 'Traduction impossible, touche pour réessayer'
            : text == null
                ? 'Traduire'
                : _shown
                    ? '${translatedFrom(_code!)} · Masquer'
                    : 'Voir la traduction';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (text != null && _shown)
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.only(left: 8),
            decoration: BoxDecoration(border: Border(left: BorderSide(color: soft, width: 2))),
            child: SelectableText(text, style: TextStyle(color: widget.color, fontSize: 15.5, height: 1.3)),
          ),
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _busy ? null : (text == null ? _go : () => setState(() => _shown = !_shown)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_busy)
                  SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: soft))
                else
                  Icon(Icons.translate_rounded, size: 15, color: soft),
                const SizedBox(width: 6),
                Flexible(child: Text(label, style: TextStyle(color: soft, fontSize: 13))),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
