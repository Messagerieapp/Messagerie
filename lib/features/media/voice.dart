import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/app.dart';
import '../assistant/ok_claude.dart';
import '../common/widgets.dart';

/// Enregistreur de vocal : toucher pour démarrer, toucher pour envoyer (ou la corbeille pour annuler).
class VoiceRecorder extends ChangeNotifier {
  final _rec = AudioRecorder();
  bool recording = false;
  DateTime? _start;
  Timer? _tick;
  String? _path;
  StreamSubscription<RecordState>? _stateSub;
  static const _ch = MethodChannel('fr.louis.messagerie/snap');

  static Future<void> _keepScreenOn(bool on) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _ch.invokeMethod('keepScreenOn', {'on': on});
    } catch (_) {}
  }

  int get elapsedMs => _start == null ? 0 : DateTime.now().difference(_start!).inMilliseconds;

  /// Retourne false si le micro n'est pas autorisé.
  Future<bool> start() async {
    if (kIsWeb || recording) return false;
    if (!await _rec.hasPermission()) return false;
    await OkClaude.pause(true); // le micro est pour le message vocal
    final dir = await getTemporaryDirectory();
    _path = '${dir.path}/vocal-${DateTime.now().millisecondsSinceEpoch}.m4a';
    // Vocaux coupés au milieu : par défaut, le micro se mettait en pause au moindre son d'une autre appli
    // (notification, GPS…) et ne reprenait plus. Désormais l'enregistrement continue quoi qu'il arrive,
    // et l'écran reste allumé pendant l'enregistrement (écran en veille = micro coupé par Android).
    await _rec.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          bitRate: 64000,
          sampleRate: 44100,
          numChannels: 1,
          audioInterruption: AudioInterruptionMode.none,
          audioRouteChange: AudioRouteChangeMode.follow, // casque débranché : on continue sur le micro du téléphone
        ),
        path: _path!);
    _start = DateTime.now();
    recording = true;
    unawaited(_keepScreenOn(true));
    // filet de sécurité : si Android met quand même le micro en pause, on relance tout de suite
    _stateSub?.cancel();
    _stateSub = _rec.onStateChanged().listen((s) {
      if (recording && s == RecordState.pause) unawaited(_rec.resume().catchError((_) {}));
    });
    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) => notifyListeners());
    notifyListeners();
    return true;
  }

  /// Arrête et retourne l'audio (null si annulé ou trop court).
  Future<(Uint8List, int)?> stop({bool cancel = false}) async {
    if (!recording) return null;
    unawaited(OkClaude.pause(false));
    _tick?.cancel();
    _stateSub?.cancel();
    _stateSub = null;
    unawaited(_keepScreenOn(false));
    final ms = elapsedMs;
    final path = await _rec.stop();
    recording = false;
    _start = null;
    notifyListeners();
    if (path == null) return null;
    final f = File(path);
    try {
      if (cancel || ms < 500) return null;
      return (await f.readAsBytes(), ms);
    } finally {
      try {
        await f.delete();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _stateSub?.cancel();
    if (recording) unawaited(_keepScreenOn(false));
    _rec.dispose();
    super.dispose();
  }
}

/// Barre affichée pendant l'enregistrement : annuler, point rouge qui clignote, durée.
class RecordingBar extends StatelessWidget {
  final VoiceRecorder recorder;
  final VoidCallback onCancel;
  const RecordingBar({super.key, required this.recorder, required this.onCancel});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: recorder,
      builder: (context, _) {
        final ms = recorder.elapsedMs;
        return Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: Colors.red.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(children: [
            IconButton(
              tooltip: 'Annuler',
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              onPressed: onCancel,
            ),
            AnimatedOpacity(
              opacity: (ms ~/ 500).isEven ? 1 : 0.2,
              duration: const Duration(milliseconds: 200),
              child: const Icon(Icons.circle, color: Colors.red, size: 12),
            ),
            const SizedBox(width: 8),
            Text(formatDuration(ms), style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()], fontSize: 16)),
            const SizedBox(width: 10),
            const Expanded(child: Text('Enregistrement…', overflow: TextOverflow.ellipsis)),
          ]),
        );
      },
    );
  }
}

/// Lecteur d'un message vocal.
class VoicePlayer extends StatefulWidget {
  final Msg msg;
  final Color color;
  final Color textColor;
  const VoicePlayer({super.key, required this.msg, required this.color, required this.textColor});
  @override
  State<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends State<VoicePlayer> {
  AudioPlayer? _player;
  bool _loading = false;
  bool _playing = false;
  Duration _pos = Duration.zero;
  Duration? _dur;
  final List<StreamSubscription> _subs = [];

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_player == null) {
      if (widget.msg.mxc == null) return;
      setState(() => _loading = true);
      try {
        final bytes = await store.api!.download(widget.msg.mxc!);
        final p = AudioPlayer();
        _subs.add(p.onPositionChanged.listen((d) => setState(() => _pos = d)));
        _subs.add(p.onDurationChanged.listen((d) => setState(() => _dur = d)));
        _subs.add(p.onPlayerComplete.listen((_) => setState(() {
              _playing = false;
              _pos = Duration.zero;
            })));
        if (kIsWeb) {
          await p.setSourceBytes(bytes, mimeType: widget.msg.mimetype);
        } else {
          final dir = await getTemporaryDirectory();
          final ext = (widget.msg.mimetype ?? '').contains('ogg') ? 'ogg' : 'm4a';
          final f = File('${dir.path}/audio-${widget.msg.eventId.hashCode}.$ext');
          await f.writeAsBytes(bytes);
          await p.setSourceDeviceFile(f.path, mimeType: widget.msg.mimetype);
        }
        _player = p;
      } catch (_) {
        if (mounted) toast(context, 'Impossible de lire ce message vocal');
        if (mounted) setState(() => _loading = false);
        return;
      }
      if (mounted) setState(() => _loading = false);
    }
    if (_playing) {
      await _player!.pause();
    } else {
      await _player!.resume();
    }
    if (mounted) setState(() => _playing = !_playing);
  }

  double _speed = 1;
  double? _dragFraction; // position pendant qu'on fait glisser le doigt sur l'onde

  int get _totalMs => _dur?.inMilliseconds ?? widget.msg.durationMs ?? 0;

  Future<void> _seekTo(double fraction) async {
    if (_player == null) await _toggle(); // charge le son au premier geste
    if (_player == null || _totalMs == 0) return;
    final ms = (fraction.clamp(0.0, 1.0) * _totalMs).round();
    await _player!.seek(Duration(milliseconds: ms));
    if (mounted) setState(() => _pos = Duration(milliseconds: ms));
  }

  Future<void> _cycleSpeed() async {
    final next = _speed == 1 ? 1.5 : (_speed == 1.5 ? 2.0 : 1.0);
    setState(() => _speed = next);
    await _player?.setPlaybackRate(next);
  }

  @override
  Widget build(BuildContext context) {
    final total = _totalMs;
    final shownMs = _dragFraction != null ? (_dragFraction! * total).round() : _pos.inMilliseconds;
    final progress = total == 0 ? 0.0 : (shownMs / total).clamp(0.0, 1.0);
    final precise = _dragFraction != null;
    return SizedBox(
      width: 250,
      child: Row(children: [
        IconButton(
          onPressed: widget.msg.pending ? null : _toggle,
          icon: _loading
              ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: widget.textColor))
              : Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: widget.textColor, size: 32),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            // onde sonore : toucher ou glisser pour aller précisément à un moment du vocal
            LayoutBuilder(builder: (context, box) {
              double frac(Offset p) => (p.dx / box.maxWidth).clamp(0.0, 1.0);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _seekTo(frac(d.localPosition)),
                onHorizontalDragStart: (d) => setState(() => _dragFraction = frac(d.localPosition)),
                onHorizontalDragUpdate: (d) => setState(() => _dragFraction = frac(d.localPosition)),
                onHorizontalDragEnd: (_) {
                  final f = _dragFraction;
                  if (mounted) setState(() => _dragFraction = null);
                  if (f != null) _seekTo(f);
                },
                child: SizedBox(
                  height: 32,
                  width: box.maxWidth,
                  child: CustomPaint(
                    painter: _WavePainter(
                        seed: widget.msg.eventId.hashCode, progress: progress, color: widget.textColor, thumb: _player != null || precise),
                  ),
                ),
              );
            }),
            Row(children: [
              Text(
                precise
                    ? '${formatPrecise(shownMs)} / ${formatPrecise(total)}'
                    : (_playing || _pos > Duration.zero ? '${formatDuration(shownMs)} / ${formatDuration(total)}' : formatDuration(total)),
                style: TextStyle(
                    fontSize: precise ? 13 : 11,
                    fontWeight: precise ? FontWeight.bold : null,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: widget.textColor.withValues(alpha: 0.85)),
              ),
              const Spacer(),
              if (_player != null)
                InkWell(
                  onTap: _cycleSpeed,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: widget.textColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text('${_speed == 1 ? '1' : _speed}×',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: widget.textColor)),
                  ),
                ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Temps précis au dixième de seconde (pendant qu'on navigue dans le vocal).
String formatPrecise(int ms) {
  final s = ms ~/ 1000;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}.${(ms % 1000) ~/ 100}';
}

class _WavePainter extends CustomPainter {
  final int seed;
  final double progress;
  final Color color;
  final bool thumb;
  _WavePainter({required this.seed, required this.progress, required this.color, this.thumb = false});

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 28;
    final w = size.width / bars;
    var x = seed;
    for (var i = 0; i < bars; i++) {
      x = (x * 1103515245 + 12345) & 0x7fffffff;
      final h = size.height * (0.25 + (x % 1000) / 1000 * 0.75);
      final paint = Paint()
        ..color = (i + 0.5) / bars <= progress ? color : color.withValues(alpha: 0.35)
        ..strokeWidth = w * 0.55
        ..strokeCap = StrokeCap.round;
      final cx = i * w + w / 2;
      canvas.drawLine(Offset(cx, (size.height - h) / 2), Offset(cx, (size.height + h) / 2), paint);
    }
    if (thumb) {
      canvas.drawCircle(Offset(size.width * progress, size.height / 2), 6, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.progress != progress || old.color != color || old.thumb != thumb;
}
