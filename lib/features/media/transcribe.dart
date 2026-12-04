import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';

/// Vocal → texte, sur le téléphone (Android), avec le modèle vocal français d'« Ok Claude » :
/// rien n'est envoyé à un service extérieur. Les textes sont gardés sur le téléphone.
class Transcripts {
  static const _ch = MethodChannel('fr.louis.messagerie/snap');
  static Map<String, String>? _cache;
  static final Map<String, Future<String?>> _running = {};

  static bool get available => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<Map<String, String>> _load() async {
    if (_cache != null) return _cache!;
    try {
      final p = await SharedPreferences.getInstance();
      _cache = Map<String, String>.from(jsonDecode(p.getString('transcripts') ?? '{}') as Map);
    } catch (_) {
      _cache = {};
    }
    return _cache!;
  }

  static Future<String?> cached(String eventId) async => (await _load())[eventId];

  static Future<String?> transcribe(Msg msg) =>
      _running.putIfAbsent(msg.eventId, () => _do(msg).whenComplete(() => _running.remove(msg.eventId)));

  static Future<String?> _do(Msg msg) async {
    final bytes = await store.api!.download(msg.mxc!);
    final dir = await getTemporaryDirectory();
    final ext = (msg.mimetype ?? '').contains('ogg') ? 'ogg' : 'm4a';
    final f = File('${dir.path}/transcrire-${msg.eventId.hashCode}.$ext');
    await f.writeAsBytes(bytes);
    try {
      final text = (await _ch.invokeMethod<String>('transcribe', {'path': f.path}))?.trim() ?? '';
      // un résultat vide (bruit, ou modèle pas prêt) n'est pas gardé : on pourra réessayer
      if (text.isEmpty) return text;
      final m = await _load();
      m[msg.eventId] = text;
      // au plus 300 textes gardés
      while (m.length > 300) {
        m.remove(m.keys.first);
      }
      final p = await SharedPreferences.getInstance();
      await p.setString('transcripts', jsonEncode(m));
      return text;
    } finally {
      try {
        await f.delete();
      } catch (_) {}
    }
  }
}

/// Sous un vocal : « Transcrire » (un toucher), puis le texte.
class VoiceTranscript extends StatefulWidget {
  final Msg msg;
  final Color color;
  const VoiceTranscript({super.key, required this.msg, required this.color});
  @override
  State<VoiceTranscript> createState() => _VoiceTranscriptState();
}

class _VoiceTranscriptState extends State<VoiceTranscript> {
  String? _text;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    Transcripts.cached(widget.msg.eventId).then((t) {
      if (mounted && t != null) setState(() => _text = t);
    });
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final t = await Transcripts.transcribe(widget.msg);
      if (mounted) setState(() => _text = t);
    } catch (e) {
      if (mounted) {
        if (mounted) setState(() => _error = '$e'.contains('model')
            ? 'Préparation du modèle vocal impossible, réessaie en Wi-Fi'
            : 'Transcription impossible');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: widget.color, fontSize: 14);
    final t = _text;
    if (t != null) {
      return SizedBox(
        width: 250,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
          child: Text(t.isEmpty ? '(rien de compréhensible)' : '« $t »', style: style.copyWith(fontStyle: FontStyle.italic)),
        ),
      );
    }
    return InkWell(
      onTap: _busy ? null : _go,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 2, 8, 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (_busy)
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: widget.color))
          else
            Icon(Icons.subtitles_outlined, size: 16, color: widget.color.withValues(alpha: 0.8)),
          const SizedBox(width: 6),
          Text(_busy ? 'Transcription…' : (_error ?? 'Transcrire'),
              style: style.copyWith(fontSize: 13, color: widget.color.withValues(alpha: 0.8))),
        ]),
      ),
    );
  }
}
