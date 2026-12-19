import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import '../../core/app.dart';
import 'file_download.dart';

/// Copie locale d'une vidéo (PC) : la même pour la lecture et pour fabriquer sa vignette (une seule fois téléchargée).
Future<File> videoCacheFile(String mxc, String ext) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}videos');
  await dir.create(recursive: true);
  return File('${dir.path}${Platform.pathSeparator}${mxc.hashCode.toUnsigned(32)}.$ext');
}

/// Vidéo reçue ou envoyée, lue dans l'appli : lecture tout de suite (téléphone : en continu pendant le
/// téléchargement), pause, avance en glissant, son coupé / remis, vitesse. « ⋯ » : enregistrer, partager,
/// ouvrir avec une autre appli. Si la lecture est impossible (format rare), on propose une autre appli.
class VideoPage extends StatefulWidget {
  final String mxc;
  final String name;
  final String mime;
  final Future<void> Function()? onMore; // enregistrer / partager / ouvrir avec…
  /// Vidéo d'une page web (Facebook…) : lue directement depuis cette adresse, sans clé d'accès.
  final String? webUrl;
  /// Lecture impossible (vidéo web) : solution de repli, par ex. ouvrir la publication dans Facebook.
  final VoidCallback? onFail;
  const VideoPage({super.key, required this.mxc, required this.name, required this.mime, this.onMore, this.webUrl, this.onFail});

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoPlayerController? _v;
  bool _failed = false;
  bool _controls = true;
  bool _dragging = false;
  double _drag = 0;
  double _speed = 1;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _hide?.cancel();
    _v?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (widget.webUrl != null) {
      try {
        final v = VideoPlayerController.networkUrl(Uri.parse(widget.webUrl!));
        await v.initialize().timeout(const Duration(seconds: 30));
        if (!mounted) {
          await v.dispose();
          return;
        }
        v.addListener(() {
          if (mounted && !_dragging) setState(() {});
        });
        setState(() => _v = v);
        await v.play();
        _autoHide();
      } catch (_) {
        // adresse expirée ou refusée : on ouvre la publication à la place
        if (mounted && widget.onFail != null) {
          Navigator.of(context).pop();
          widget.onFail!();
        } else {
          _fail();
        }
      }
      return;
    }
    final api = store.api;
    final url = api?.mediaUrl(widget.mxc);
    if (api == null || url == null) return _fail();
    try {
      VideoPlayerController v;
      if (!kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS)) {
        // téléphone : lecture pendant le téléchargement
        v = VideoPlayerController.networkUrl(Uri.parse(url), httpHeaders: api.authHeaders);
      } else if (!kIsWeb) {
        // ordinateur : copie locale (gardée en cache pour la revoir sans attendre)
        final f = await videoCacheFile(widget.mxc, _ext());
        if (!await f.exists() || await f.length() == 0) await downloadToFile(widget.mxc, f);
        v = VideoPlayerController.file(f);
      } else {
        return _fail(); // navigateur : il ne peut pas joindre la clé d'accès, on télécharge à la place
      }
      await v.initialize().timeout(const Duration(seconds: 45));
      if (!mounted) {
        await v.dispose();
        return;
      }
      v.addListener(() {
        if (mounted && !_dragging) setState(() {});
      });
      setState(() => _v = v);
      await v.play();
      _autoHide();
    } catch (_) {
      _fail();
    }
  }

  String _ext() {
    final n = widget.name.toLowerCase();
    final i = n.lastIndexOf('.');
    if (i > 0 && n.length - i <= 5) return n.substring(i + 1);
    return widget.mime.contains('quicktime') ? 'mov' : (widget.mime.contains('webm') ? 'webm' : 'mp4');
  }

  void _fail() {
    if (mounted) setState(() => _failed = true);
  }

  bool get _audio => widget.mime.startsWith('audio/');

  void _autoHide() {
    _hide?.cancel();
    if (_audio) return; // musique : les commandes restent visibles
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted && (_v?.value.isPlaying ?? false)) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _autoHide();
  }

  Future<void> _playPause() async {
    final v = _v;
    if (v == null) return;
    if (v.value.isPlaying) {
      await v.pause();
    } else {
      if (v.value.position >= v.value.duration && v.value.duration > Duration.zero) await v.seekTo(Duration.zero);
      await v.play();
      _autoHide();
    }
    setState(() {});
  }

  Future<void> _jump(int seconds) async {
    final v = _v;
    if (v == null) return;
    var p = v.value.position + Duration(seconds: seconds);
    if (p < Duration.zero) p = Duration.zero;
    if (p > v.value.duration) p = v.value.duration;
    await v.seekTo(p);
    _autoHide();
  }

  Future<void> _cycleSpeed() async {
    final next = _speed == 1 ? 1.5 : (_speed == 1.5 ? 2.0 : (_speed == 2 ? 0.5 : 1.0));
    setState(() => _speed = next);
    await _v?.setPlaybackSpeed(next);
    _autoHide();
  }

  static String _fmt(Duration d) {
    final s = d.inSeconds;
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = (s % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$sec' : '$m:$sec';
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    final ready = v != null && v.value.isInitialized;
    final total = ready ? v.value.duration : Duration.zero;
    final pos = ready ? v.value.position : Duration.zero;
    final frac = _dragging ? _drag : (total.inMilliseconds == 0 ? 0.0 : pos.inMilliseconds / total.inMilliseconds);
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.black.withValues(alpha: _controls ? 0.35 : 0),
        foregroundColor: _controls ? Colors.white : Colors.transparent,
        elevation: 0,
        title: Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
        actions: [
          if (widget.onMore != null)
            IconButton(tooltip: 'Enregistrer, partager…', icon: const Icon(Icons.more_horiz_rounded), onPressed: widget.onMore),
        ],
      ),
      body: _failed
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.videocam_off_outlined, color: Colors.white54, size: 56),
                  const SizedBox(height: 12),
                  const Text('Cette vidéo ne peut pas être lue ici.',
                      textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 16)),
                  const SizedBox(height: 16),
                  if (widget.onMore != null)
                    FilledButton.icon(
                      onPressed: widget.onMore,
                      icon: const Icon(Icons.open_in_new_rounded),
                      label: Text(kIsWeb ? 'Télécharger' : 'Ouvrir avec une autre appli'),
                    ),
                ]),
              ),
            )
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleControls,
              onDoubleTapDown: (d) => _jump(d.localPosition.dx < MediaQuery.sizeOf(context).width / 2 ? -10 : 10),
              child: Stack(fit: StackFit.expand, children: [
                Center(
                  child: ready
                      ? (_audio
                          ? Column(mainAxisSize: MainAxisSize.min, children: [
                              const Icon(Icons.music_note_rounded, color: Colors.white70, size: 96),
                              const SizedBox(height: 12),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 24),
                                child: Text(widget.name,
                                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 17)),
                              ),
                            ])
                          : AspectRatio(aspectRatio: v.value.aspectRatio, child: VideoPlayer(v)))
                      : const CircularProgressIndicator(color: Colors.white),
                ),
                if (ready && v.value.isBuffering)
                  const Center(child: CircularProgressIndicator(color: Colors.white54)),
                if (ready)
                  AnimatedOpacity(
                    opacity: _controls ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: IgnorePointer(
                      ignoring: !_controls,
                      child: Stack(children: [
                        Center(
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            _btn(Icons.replay_10_rounded, 'Reculer de 10 s', () => _jump(-10), 36),
                            const SizedBox(width: 28),
                            _btn(v.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                v.value.isPlaying ? 'Pause' : 'Lecture', _playPause, 56),
                            const SizedBox(width: 28),
                            _btn(Icons.forward_10_rounded, 'Avancer de 10 s', () => _jump(10), 36),
                          ]),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Container(
                            padding: EdgeInsets.fromLTRB(16, 8, 8, 12 + MediaQuery.paddingOf(context).bottom),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: [Colors.black54, Colors.transparent],
                              ),
                            ),
                            child: Row(children: [
                              Text(_fmt(_dragging ? total * _drag : pos),
                                  style: const TextStyle(color: Colors.white, fontFeatures: [FontFeature.tabularFigures()])),
                              Expanded(
                                child: Slider(
                                  value: frac.clamp(0.0, 1.0),
                                  activeColor: Colors.white,
                                  inactiveColor: Colors.white24,
                                  onChangeStart: (x) => setState(() {
                                    _dragging = true;
                                    _drag = x;
                                    _hide?.cancel();
                                  }),
                                  onChanged: (x) => setState(() => _drag = x),
                                  onChangeEnd: (x) async {
                                    await v.seekTo(total * x);
                                    if (mounted) setState(() => _dragging = false);
                                    _autoHide();
                                  },
                                ),
                              ),
                              Text(_fmt(total),
                                  style: const TextStyle(color: Colors.white70, fontFeatures: [FontFeature.tabularFigures()])),
                              TextButton(
                                onPressed: _cycleSpeed,
                                child: Text('${_speed == 1 ? '1' : _speed}×',
                                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                              ),
                              IconButton(
                                tooltip: v.value.volume == 0 ? 'Remettre le son' : 'Couper le son',
                                icon: Icon(v.value.volume == 0 ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                                    color: Colors.white),
                                onPressed: () => v.setVolume(v.value.volume == 0 ? 1 : 0),
                              ),
                            ]),
                          ),
                        ),
                      ]),
                    ),
                  ),
              ]),
            ),
    );
  }

  Widget _btn(IconData icon, String tip, VoidCallback onTap, double size) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        style: IconButton.styleFrom(backgroundColor: Colors.black38),
        icon: Icon(icon, color: Colors.white, size: size),
      );
}
