import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart' as ap;
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:path_provider/path_provider.dart';

/// Lecture d'un son (message vocal, fichier audio), quel que soit l'appareil.
///
/// Sur Windows, le lecteur du système ne sait pas lire les vocaux WhatsApp / Messenger (Ogg Opus) :
/// on passe par media_kit (libmpv, qui lit tout). Si media_kit n'est pas disponible, on retombe
/// sur le lecteur habituel : jamais de maillon qui bloque le reste.
abstract class Sound {
  Stream<Duration> get position;
  Stream<Duration> get duration;
  Stream<void> get completed;
  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration d);
  Future<void> setRate(double r);
  Future<void> dispose();

  static bool _mkReady = false;
  static bool _mkBroken = false;

  /// Prépare le son [bytes] ([id] sert à nommer le fichier temporaire).
  static Future<Sound> load(Uint8List bytes, {String? mime, required String id}) async {
    if (kIsWeb) {
      final p = ap.AudioPlayer();
      await p.setSourceBytes(bytes, mimeType: mime);
      return _ApSound(p);
    }
    final dir = await getTemporaryDirectory();
    final m = (mime ?? '').toLowerCase();
    final ext = m.contains('ogg') || m.contains('opus')
        ? 'ogg'
        : m.contains('mpeg') || m.contains('mp3')
        ? 'mp3'
        : m.contains('wav')
        ? 'wav'
        : m.contains('webm')
        ? 'webm'
        : 'm4a';
    final f = File('${dir.path}${Platform.pathSeparator}audio-$id.$ext');
    await f.writeAsBytes(bytes);
    if (Platform.isWindows && !_mkBroken) {
      try {
        if (!_mkReady) {
          mk.MediaKit.ensureInitialized();
          _mkReady = true;
        }
        final p = mk.Player();
        await p.open(mk.Media(f.path), play: false);
        return _MkSound(p);
      } catch (e) {
        debugPrint('media_kit indisponible, lecteur Windows à la place : $e');
        _mkBroken = true;
      }
    }
    final p = ap.AudioPlayer();
    await p.setSourceDeviceFile(f.path, mimeType: mime);
    return _ApSound(p);
  }
}

class _ApSound implements Sound {
  final ap.AudioPlayer p;
  _ApSound(this.p);
  @override
  Stream<Duration> get position => p.onPositionChanged;
  @override
  Stream<Duration> get duration => p.onDurationChanged;
  @override
  Stream<void> get completed => p.onPlayerComplete;
  @override
  Future<void> play() => p.resume();
  @override
  Future<void> pause() => p.pause();
  @override
  Future<void> seek(Duration d) => p.seek(d);
  @override
  Future<void> setRate(double r) => p.setPlaybackRate(r);
  @override
  Future<void> dispose() => p.dispose();
}

class _MkSound implements Sound {
  final mk.Player p;
  _MkSound(this.p);
  @override
  Stream<Duration> get position => p.stream.position;
  @override
  Stream<Duration> get duration => p.stream.duration.where((d) => d > Duration.zero);
  @override
  Stream<void> get completed => p.stream.completed.where((c) => c);
  @override
  Future<void> play() async {
    // relancer après la fin : on repart du début
    if (p.state.completed) await p.seek(Duration.zero);
    await p.play();
  }

  @override
  Future<void> pause() => p.pause();
  @override
  Future<void> seek(Duration d) => p.seek(d);
  @override
  Future<void> setRate(double r) => p.setRate(r);
  @override
  Future<void> dispose() => p.dispose();
}
