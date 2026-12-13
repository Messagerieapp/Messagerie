import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart' show ImagePicker, ImageSource;
import 'package:video_player/video_player.dart';

/// Ce que l'appareil photo rend : la photo ou la vidéo prise, et sa légende éventuelle.
class CameraShot {
  final XFile file;
  final bool video;
  final String caption;
  final int? durationMs;
  const CameraShot(this.file, {required this.video, this.caption = '', this.durationMs});
}

/// Appareil photo de l'appli, comme celui du téléphone : PHOTO / VIDÉO en glissant ou en touchant le mode,
/// déclencheur, flash, caméra avant / arrière, zoom en pinçant. Appui long sur le déclencheur en mode Photo :
/// une vidéo tant qu'on garde le doigt. Après la prise : aperçu, légende, « Envoyer » ou « Reprendre ».
/// Si l'appareil photo de l'appli ne démarre pas, celui du téléphone prend le relais (jamais bloqué).
Future<CameraShot?> openCamera(BuildContext context) async {
  if (kIsWeb || (defaultTargetPlatform != TargetPlatform.android && defaultTargetPlatform != TargetPlatform.iOS)) {
    return null;
  }
  final res = await Navigator.of(context).push<Object?>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const CameraPage()),
  );
  if (res is CameraShot) return res;
  if (res == 'fallback' && context.mounted) return _systemCamera(context);
  return null;
}

/// Secours : l'appareil photo du téléphone (choix Photo / Vidéo).
Future<CameraShot?> _systemCamera(BuildContext context) async {
  final video = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.photo_camera_outlined),
          title: const Text('Photo'),
          onTap: () => Navigator.pop(ctx, false),
        ),
        ListTile(
          leading: const Icon(Icons.videocam_outlined),
          title: const Text('Vidéo'),
          onTap: () => Navigator.pop(ctx, true),
        ),
      ]),
    ),
  );
  if (video == null) return null;
  final f = video
      ? await ImagePicker().pickVideo(source: ImageSource.camera)
      : await ImagePicker().pickImage(source: ImageSource.camera);
  return f == null ? null : CameraShot(f, video: video);
}

class CameraPage extends StatefulWidget {
  const CameraPage({super.key});
  @override
  State<CameraPage> createState() => _CameraPageState();
}

class _CameraPageState extends State<CameraPage> with WidgetsBindingObserver {
  List<CameraDescription> _cams = const [];
  CameraController? _c;
  int _camIndex = 0;
  bool _videoMode = false;
  bool _recording = false;
  bool _quickVideo = false; // vidéo par appui long en mode Photo
  bool _busy = false;
  FlashMode _flash = FlashMode.auto;
  DateTime? _recStart;
  Timer? _tick;
  double _zoom = 1, _zoomBase = 1, _zoomMin = 1, _zoomMax = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    _c?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _c;
    // retour dans l'appli : la caméra libérée en partant est rouverte (avant : écran noir qui tourne sans fin)
    if (state == AppLifecycleState.resumed) {
      if (c == null && _cams.isNotEmpty && !_leaving && !_opening) unawaited(_open(_camIndex));
      return;
    }
    if (c == null || !c.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      // appel, volet des notifications… pendant une vidéo : on la termine proprement (gardée, à envoyer
      // ou reprendre) AVANT de libérer la caméra ; avant, elle était perdue et l'appli basculait sur
      // l'appareil photo du téléphone
      if (_recording) {
        unawaited(_stopVideo(release: true));
        return;
      }
      _c = null;
      c.dispose();
      if (mounted) setState(() {});
    }
  }

  bool _opening = false;

  /// L'appareil photo de l'appli ne marche pas ici : on passe à celui du téléphone.
  void _fallback() {
    if (!mounted || _leaving) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _leaving = true;
    Navigator.pop(context, 'fallback');
  }

  bool _leaving = false;

  Future<void> _start() async {
    try {
      _cams = await availableCameras();
      if (_cams.isEmpty) throw Exception('aucune caméra');
      final back = _cams.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      await _open(back < 0 ? 0 : back);
    } catch (_) {
      _fallback();
    }
  }

  Future<void> _open(int i) async {
    _opening = true;
    try {
      await _openCam(i);
    } finally {
      _opening = false;
    }
  }

  Future<void> _openCam(int i) async {
    final old = _c;
    _c = null;
    if (mounted) setState(() {});
    await old?.dispose();
    final c = CameraController(_cams[i], ResolutionPreset.veryHigh, enableAudio: true);
    try {
      await c.initialize();
      try {
        await c.setFlashMode(_flash);
      } catch (_) {}
      try {
        _zoomMin = await c.getMinZoomLevel();
        _zoomMax = await c.getMaxZoomLevel();
      } catch (_) {
        _zoomMin = _zoomMax = 1;
      }
      _zoom = 1.0.clamp(_zoomMin, _zoomMax);
      _camIndex = i;
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() => _c = c);
    } catch (_) {
      await c.dispose();
      _fallback();
    }
  }

  Future<void> _flip() async {
    if (_cams.length < 2 || _recording) return;
    final dir = _cams[_camIndex].lensDirection;
    final next = _cams.indexWhere((c) => c.lensDirection != dir);
    await _open(next < 0 ? (_camIndex + 1) % _cams.length : next);
  }

  Future<void> _cycleFlash() async {
    final next = switch (_flash) {
      FlashMode.auto => FlashMode.always,
      FlashMode.always => FlashMode.off,
      _ => FlashMode.auto,
    };
    setState(() => _flash = next);
    try {
      await _c?.setFlashMode(next);
    } catch (_) {}
  }

  Future<void> _shutter() async {
    final c = _c;
    if (c == null || _busy) return;
    if (_videoMode) {
      _recording ? await _stopVideo() : await _startVideo();
      return;
    }
    setState(() => _busy = true);
    try {
      final f = await c.takePicture();
      if (mounted) await _review(f, false);
    } catch (_) {
      _fallback();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startVideo() async {
    final c = _c;
    if (c == null || _recording) return;
    try {
      await c.startVideoRecording();
      _recStart = DateTime.now();
      _tick = Timer.periodic(const Duration(milliseconds: 250), (_) => mounted ? setState(() {}) : null);
      if (!mounted) return;
      setState(() => _recording = true);
      if (_stopWhenStarted) {
        _stopWhenStarted = false;
        await _stopVideo();
      }
    } catch (_) {
      _fallback();
    }
  }

  /// Doigt levé (vidéo rapide) avant que l'enregistrement ait vraiment démarré : on l'arrête dès qu'il démarre.
  bool _stopWhenStarted = false;

  Future<void> _stopVideo({bool release = false}) async {
    final c = _c;
    if (c == null) return;
    if (!_recording) {
      if (_quickVideo) _stopWhenStarted = true;
      return;
    }
    _tick?.cancel();
    final ms = _recStart == null ? null : DateTime.now().difference(_recStart!).inMilliseconds;
    setState(() {
      _recording = false;
      _quickVideo = false;
    });
    try {
      final f = await c.stopVideoRecording();
      if (release && identical(_c, c)) {
        _c = null;
        await c.dispose();
        if (mounted) setState(() {});
      }
      if (mounted) await _review(f, true, ms);
    } catch (_) {
      if (release) {
        if (identical(_c, c)) _c = null;
        try {
          await c.dispose();
        } catch (_) {}
        if (mounted) setState(() {});
        return; // la caméra se rouvrira au retour dans l'appli
      }
      _fallback();
    }
  }

  /// Aperçu après la prise : légende, Envoyer ou Reprendre.
  Future<void> _review(XFile f, bool video, [int? ms]) async {
    final caption = await Navigator.of(context).push<String>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _ReviewPage(file: f, video: video)),
    );
    if (caption == null || !mounted) return; // Reprendre
    Navigator.pop(context, CameraShot(f, video: video, caption: caption, durationMs: ms));
  }

  String get _elapsed {
    final s = _recStart == null ? 0 : DateTime.now().difference(_recStart!).inSeconds;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          // haut : fermer, minuteur pendant la vidéo, flash
          SizedBox(
            height: 56,
            child: Row(children: [
              IconButton(
                tooltip: 'Fermer',
                icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
                onPressed: _recording ? null : () => Navigator.pop(context),
              ),
              const Spacer(),
              if (_recording)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(6)),
                  child: Text(_elapsed,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
                ),
              const Spacer(),
              IconButton(
                tooltip: 'Flash',
                onPressed: _recording ? null : _cycleFlash,
                icon: Icon(
                  switch (_flash) {
                    FlashMode.always => Icons.flash_on_rounded,
                    FlashMode.off => Icons.flash_off_rounded,
                    _ => Icons.flash_auto_rounded,
                  },
                  color: _flash == FlashMode.always ? Colors.amber : Colors.white,
                ),
              ),
            ]),
          ),
          // image de la caméra : glisser à gauche / droite change de mode, pincer pour zoomer
          Expanded(
            child: GestureDetector(
              onHorizontalDragEnd: (d) {
                if (_recording) return;
                final v = d.primaryVelocity ?? 0;
                if (v < -200 && !_videoMode) setState(() => _videoMode = true);
                if (v > 200 && _videoMode) setState(() => _videoMode = false);
              },
              onScaleStart: (_) => _zoomBase = _zoom,
              onScaleUpdate: (d) {
                if (c == null || d.pointerCount < 2) return;
                final z = (_zoomBase * d.scale).clamp(_zoomMin, _zoomMax);
                if ((z - _zoom).abs() < 0.02) return;
                _zoom = z;
                unawaited(c.setZoomLevel(z).catchError((_) {}));
                setState(() {});
              },
              child: Stack(fit: StackFit.expand, children: [
                if (c != null && c.value.isInitialized)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Center(child: CameraPreview(c)),
                  )
                else
                  const Center(child: CircularProgressIndicator(color: Colors.white)),
                if (_zoom > 1.05)
                  Positioned(
                    bottom: 12,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(12)),
                        child: Text('${_zoom.toStringAsFixed(1)}×', style: const TextStyle(color: Colors.amber)),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          // modes, comme l'appareil photo du téléphone
          if (!_recording)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              _mode('VIDÉO', _videoMode, () => setState(() => _videoMode = true)),
              const SizedBox(width: 18),
              _mode('PHOTO', !_videoMode, () => setState(() => _videoMode = false)),
            ])
          else
            const SizedBox(height: 32),
          const SizedBox(height: 14),
          // bas : galerie, déclencheur, caméra avant / arrière
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 18),
            child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              _round(Icons.photo_library_outlined, 'Galerie', _recording ? null : _fromGallery),
              GestureDetector(
                onTap: _quickVideo ? null : _shutter,
                onLongPressStart: _videoMode || _recording
                    ? null
                    : (_) {
                        _quickVideo = true;
                        _stopWhenStarted = false;
                        unawaited(_startVideo());
                      },
                onLongPressEnd: (_) {
                  if (_quickVideo) unawaited(_stopVideo());
                },
                child: _ShutterButton(video: _videoMode || _quickVideo, recording: _recording, busy: _busy),
              ),
              _round(Icons.cameraswitch_outlined, 'Retourner', _recording || _cams.length < 2 ? null : _flip),
            ]),
          ),
        ]),
      ),
    );
  }

  Future<void> _fromGallery() async {
    final f = await ImagePicker().pickMedia();
    if (f == null || !mounted) return;
    final n = f.name.toLowerCase();
    final video = (f.mimeType ?? '').startsWith('video/') || RegExp(r'\.(mp4|mov|m4v|3gp|webm|mkv)$').hasMatch(n);
    await _review(f, video);
  }

  Widget _mode(String label, bool on, VoidCallback tap) => GestureDetector(
        onTap: tap,
        child: Text(label,
            style: TextStyle(
              color: on ? Colors.amber : Colors.white70,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              fontSize: 13,
            )),
      );

  Widget _round(IconData icon, String tip, VoidCallback? onTap) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        style: IconButton.styleFrom(backgroundColor: Colors.white12, fixedSize: const Size(52, 52)),
        icon: Icon(icon, color: onTap == null ? Colors.white24 : Colors.white, size: 26),
      );
}

/// Déclencheur : rond blanc (photo), rond rouge (vidéo), carré rouge pendant l'enregistrement.
class _ShutterButton extends StatelessWidget {
  final bool video;
  final bool recording;
  final bool busy;
  const _ShutterButton({required this.video, required this.recording, required this.busy});
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 78,
      height: 78,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 4)),
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: recording ? 30 : 60,
          height: recording ? 30 : 60,
          decoration: BoxDecoration(
            color: busy ? Colors.white54 : (video ? Colors.red : Colors.white),
            borderRadius: BorderRadius.circular(recording ? 7 : 30),
          ),
        ),
      ),
    );
  }
}

/// Aperçu de la photo ou de la vidéo prise : légende, « Reprendre » ou « Envoyer ».
class _ReviewPage extends StatefulWidget {
  final XFile file;
  final bool video;
  const _ReviewPage({required this.file, required this.video});
  @override
  State<_ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<_ReviewPage> {
  final _caption = TextEditingController();
  VideoPlayerController? _v;

  @override
  void initState() {
    super.initState();
    if (widget.video) {
      final v = VideoPlayerController.file(File(widget.file.path));
      v.initialize().then((_) {
        if (!mounted) return;
        v.setLooping(true);
        v.play();
        setState(() => _v = v);
      }).catchError((_) {});
    }
  }

  @override
  void dispose() {
    _v?.dispose();
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = _v;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.refresh_rounded, color: Colors.white),
              label: const Text('Reprendre', style: TextStyle(color: Colors.white)),
            ),
          ),
          Expanded(
            child: Center(
              child: widget.video
                  ? (v != null && v.value.isInitialized
                      ? GestureDetector(
                          onTap: () => setState(() => v.value.isPlaying ? v.pause() : v.play()),
                          child: AspectRatio(aspectRatio: v.value.aspectRatio, child: VideoPlayer(v)),
                        )
                      : const Icon(Icons.videocam_rounded, color: Colors.white54, size: 64))
                  : Image.file(File(widget.file.path), fit: BoxFit.contain),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 12),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: _caption,
                  style: const TextStyle(color: Colors.white),
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Ajouter une légende…',
                    hintStyle: const TextStyle(color: Colors.white54),
                    filled: true,
                    fillColor: Colors.white12,
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                tooltip: 'Envoyer',
                style: IconButton.styleFrom(backgroundColor: const Color(0xFF0A84FF), fixedSize: const Size(50, 50)),
                onPressed: () => Navigator.pop(context, _caption.text.trim()),
                icon: const Icon(Icons.arrow_upward_rounded, color: Colors.white),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
