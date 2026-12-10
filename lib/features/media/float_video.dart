import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// Vraie lecture possible dans une petite fenêtre (téléphone) ? Ailleurs on affiche l'aperçu + « Lire ».
bool get canPlayInline => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

/// Petit lecteur vidéo pour la mini-fenêtre : touche = lecture / pause, barre fine d'avancement
/// qu'on glisse, son coupé / remis. Ne dépend pas du reste de l'appli (sert aussi à la fenêtre
/// par-dessus les autres applis, qui tourne à part).
class FloatVideo extends StatefulWidget {
  final String url;
  final Map<String, String> headers;
  final double? aspect;
  final Widget? placeholder;
  const FloatVideo({super.key, required this.url, required this.headers, this.aspect, this.placeholder});

  @override
  State<FloatVideo> createState() => _FloatVideoState();
}

class _FloatVideoState extends State<FloatVideo> {
  VideoPlayerController? _v;
  bool _failed = false;
  bool _muted = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(FloatVideo old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _v?.dispose();
      _v = null;
      _failed = false;
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _v?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final v = VideoPlayerController.networkUrl(Uri.parse(widget.url), httpHeaders: widget.headers);
      await v.initialize().timeout(const Duration(seconds: 45));
      if (!mounted) {
        await v.dispose();
        return;
      }
      v.addListener(() {
        if (mounted) setState(() {});
      });
      setState(() => _v = v);
      await v.play();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _playPause() async {
    final v = _v;
    if (v == null) return;
    if (v.value.isPlaying) {
      await v.pause();
    } else {
      if (v.value.duration > Duration.zero && v.value.position >= v.value.duration) await v.seekTo(Duration.zero);
      await v.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    if (_failed) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(12),
        child: const Text('Vidéo illisible ici', style: TextStyle(color: Colors.white70)),
      );
    }
    if (v == null) {
      return Stack(fit: StackFit.expand, children: [
        if (widget.placeholder != null) widget.placeholder! else const ColoredBox(color: Colors.black),
        const Center(child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
      ]);
    }
    final dur = v.value.duration.inMilliseconds;
    final pos = v.value.position.inMilliseconds;
    return ColoredBox(
      color: Colors.black,
      child: Stack(fit: StackFit.expand, children: [
        GestureDetector(
          onTap: _playPause,
          child: Center(child: AspectRatio(aspectRatio: v.value.aspectRatio > 0 ? v.value.aspectRatio : (widget.aspect ?? 16 / 9), child: VideoPlayer(v))),
        ),
        if (!v.value.isPlaying)
          IgnorePointer(
            child: Center(
              child: Container(
                decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
                padding: const EdgeInsets.all(8),
                child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34),
              ),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Row(children: [
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2.5,
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape: SliderComponentShape.noOverlay,
                ),
                child: Slider(
                  value: dur <= 0 ? 0 : (pos / dur).clamp(0.0, 1.0),
                  activeColor: Colors.white,
                  inactiveColor: Colors.white38,
                  onChanged: dur <= 0 ? null : (x) => v.seekTo(Duration(milliseconds: (x * dur).round())),
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: _muted ? 'Remettre le son' : 'Couper le son',
              icon: Icon(_muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, color: Colors.white, size: 18),
              onPressed: () {
                setState(() => _muted = !_muted);
                v.setVolume(_muted ? 0 : 1);
              },
            ),
          ]),
        ),
      ]),
    );
  }
}
