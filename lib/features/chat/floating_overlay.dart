import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_overlay_window/flutter_overlay_window.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../media/float_video.dart';
import '../notifications/notifications.dart' show appNavigatorKey;
import 'checklist.dart';
import 'floating_note.dart';
import 'floating_pip.dart';

// ─────────────────────────────────────────────────────────────────────────────────────────────────
// Côté appli : quand on quitte Messagerie avec une mini-fenêtre ouverte, elle continue par-dessus
// les autres applis (Android, autorisation « Afficher par-dessus les autres applis »). En revenant
// dans Messagerie, elle rentre dans l'appli. Tout est isolé : si quoi que ce soit échoue, la
// mini-fenêtre reste simplement dans l'appli.
// ─────────────────────────────────────────────────────────────────────────────────────────────────

bool get _android => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

class FloatingOverlay with WidgetsBindingObserver {
  FloatingOverlay._();
  static final instance = FloatingOverlay._();

  bool _started = false;
  bool _open = false;
  StreamSubscription? _sub;
  final _tickTimers = <String, Timer>{};

  void init() {
    if (!_android || _started) return;
    _started = true;
    try {
      WidgetsBinding.instance.addObserver(this);
      _sub = FlutterOverlayWindow.overlayListener.listen(_fromOverlay, onError: (_) {});
      FloatingNote.showHooks.add((_) => unawaited(_askOnce()));
      FloatingNote.askOutside = () => _ask(force: true);
      FloatingNote.current.addListener(() {
        if (FloatingNote.current.value == null && _open) unawaited(_hide());
      });
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (!_askingPermission) unawaited(_showOutside());
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_hide());
      // retour des réglages : le bouton « par-dessus les autres applis » disparaît si c'est autorisé
      if (FloatingNote.outsideBlocked.value) {
        unawaited(FlutterOverlayWindow.isPermissionGranted()
            .then((g) => FloatingNote.outsideBlocked.value = !g)
            .catchError((_) => FloatingNote.outsideBlocked.value));
      }
    }
  }

  /// À l'ouverture d'une mini-fenêtre : expliquer et proposer l'autorisation (sans elle, la mini-fenêtre
  /// reste dans l'appli). Redemandé à l'ouverture suivante si « Plus tard » (3 fois au plus) ; ensuite
  /// le bouton de la barre de la fenêtre reste là pour l'autoriser quand on veut.
  Future<void> _askOnce() => _ask(force: false);

  Future<void> _ask({required bool force}) async {
    try {
      // « image dans l'image » prend le relais sans aucune autorisation : rien à demander
      await Future.delayed(const Duration(milliseconds: 400)); // le temps de savoir si le téléphone le permet
      if (FloatingPip.supported && !force) {
        FloatingNote.outsideBlocked.value = false;
        return;
      }
      if (await FlutterOverlayWindow.isPermissionGranted()) {
        FloatingNote.outsideBlocked.value = false;
        return;
      }
      FloatingNote.outsideBlocked.value = true;
      final prefs = await SharedPreferences.getInstance();
      final asked = prefs.getInt('overlayAskedN') ?? ((prefs.getBool('overlayAsked') ?? false) ? 1 : 0);
      if (!force && asked >= 3) return;
      await prefs.setInt('overlayAskedN', asked + 1);
      final ctx = appNavigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      final ok = await showDialog<bool>(
        context: ctx,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.picture_in_picture_alt_rounded),
          title: const Text('Garder la mini-fenêtre partout ?'),
          content: const Text(
              'Elle peut rester à l\'écran quand tu passes dans une autre appli (accueil, navigateur, Maps…). '
              'Android demande pour ça l\'autorisation « Afficher par-dessus les autres applis » : active-la pour Messagerie puis reviens.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Plus tard')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Autoriser')),
          ],
        ),
      );
      if (ok == true) {
        await prefs.setInt('overlayAskedN', 99); // choisi : on ne redemande plus de soi-même
        _askingPermission = true;
        await FlutterOverlayWindow.requestPermission();
      }
    } catch (_) {
    } finally {
      _askingPermission = false;
    }
  }

  /// Écran des réglages Android ouvert pour l'autorisation : l'appli passe en arrière-plan sans qu'on la quitte.
  bool _askingPermission = false;

  Future<void> _showOutside() async {
    final m = FloatingNote.current.value;
    if (m == null || _open) return;
    try {
      if (await FloatingPip.active()) return; // déjà en fenêtre « image dans l'image »
      if (!await FlutterOverlayWindow.isPermissionGranted()) return;
      final payload = _payload(m);
      if (payload == null) return;
      final size = FloatingNote.size ?? FloatingNote.shown ?? const Size(270, 260);
      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      final screen = view.physicalSize / view.devicePixelRatio;
      final w = size.width.clamp(170.0, screen.width - 8).round();
      final h = size.height.clamp(110.0, screen.height * 0.85).round();
      payload['w'] = w;
      payload['h'] = h;
      payload['x'] = (screen.width - w - 12).round();
      payload['y'] = (screen.height * 0.35).round();
      payload['sw'] = screen.width.round();
      payload['sh'] = screen.height.round();
      _open = true;
      _last = payload;
      await FlutterOverlayWindow.showOverlay(
        width: w,
        height: h,
        alignment: OverlayAlignment.topLeft,
        startPosition: OverlayPosition(payload['x'].toDouble(), payload['y'].toDouble()),
        enableDrag: false, // déplacement et taille gérés dans la fenêtre (barre du haut / coin)
        flag: OverlayFlag.defaultFlag,
        overlayTitle: 'Mini-fenêtre Messagerie',
        overlayContent: 'La mini-fenêtre reste à l\'écran',
        visibility: NotificationVisibility.visibilitySecret,
      );
      // la fenêtre démarre à part : on lui envoie son contenu (et encore si elle le redemande)
      for (final ms in const [300, 1200, 3000]) {
        Future.delayed(Duration(milliseconds: ms), () {
          if (_open && _last != null) unawaited(FlutterOverlayWindow.shareData(jsonEncode(_last)).catchError((_) => null));
        });
      }
    } catch (_) {
      _open = false;
    }
  }

  Map<String, dynamic>? _last;

  Future<void> _hide() async {
    if (!_open) return;
    _open = false;
    try {
      // garder la taille choisie dehors pour la fenêtre dans l'appli
      await FlutterOverlayWindow.closeOverlay();
    } catch (_) {}
  }

  Map<String, dynamic>? _payload(Msg m) {
    final api = store.api;
    if (api == null) return null;
    final room = store.rooms[m.roomId];
    final from = room == null ? '' : store.contactByKey(store.contactKeyOf(room))?.name ?? '';
    final scheme = ThemeData(colorSchemeSeed: Color(store.settings.accentColor)).colorScheme;
    final p = <String, dynamic>{
      'from': from.isEmpty ? 'Message' : from,
      'accent': scheme.primary.toARGB32(),
      'event': m.eventId,
    };
    switch (floatKindOf(m)) {
      case FloatKind.list:
        var msg = m;
        var d = parseChecklist(msg.body)!;
        msg = latestListVersion(msg, d);
        d = parseChecklist(msg.body) ?? d;
        final on = listChecksOf(msg, d);
        p['kind'] = 'list';
        p['event'] = msg.eventId;
        p['title'] = d.title;
        p['items'] = [for (var i = 0; i < d.items.length; i++) d.items[i].$1];
        p['on'] = on.toList();
      case FloatKind.image:
        p['kind'] = 'image';
        p['url'] = api.mediaUrl(m.mxc, scale: true);
        p['headers'] = api.authHeaders;
      case FloatKind.video:
        p['kind'] = 'video';
        p['url'] = api.mediaUrl(m.mxc);
        if (m.thumb != null) p['thumb'] = api.mediaUrl(m.thumb, scale: true);
        p['headers'] = api.authHeaders;
      case FloatKind.text:
        p['kind'] = 'text';
        p['text'] = m.caption ?? m.body;
    }
    return p;
  }

  /// Messages venant de la fenêtre par-dessus les autres applis.
  void _fromOverlay(dynamic raw) {
    try {
      final j = raw is String ? jsonDecode(raw) : raw;
      if (j is! Map) return;
      if (j['ready'] == true && _open && _last != null) {
        unawaited(FlutterOverlayWindow.shareData(jsonEncode(_last)).catchError((_) => null));
      } else if (j['closed'] == true) {
        _open = false;
        FloatingNote.close();
      } else if (j['size'] is List) {
        final s = j['size'] as List;
        FloatingNote.size = Size((s[0] as num).toDouble(), (s[1] as num).toDouble());
      } else if (j['tick'] is String) {
        unawaited(_applyTick(j['tick'] as String, [for (final x in (j['on'] as List? ?? const [])) (x as num).toInt()]));
      }
    } catch (_) {}
  }

  /// Coche faite dans la fenêtre dehors : gardée tout de suite, envoyée aux autres après une courte pause.
  Future<void> _applyTick(String eventId, List<int> on) async {
    Msg? msg;
    for (final r in store.rooms.values) {
      for (final m in r.timeline) {
        if (m.eventId == eventId) msg = m;
      }
      if (msg != null) break;
    }
    final m = msg ?? FloatingNote.current.value;
    if (m == null || m.eventId != eventId) return;
    final d = parseChecklist(m.body);
    if (d == null) return;
    await store.setListChecks(eventId, on.toSet(), asSent: {for (var k = 0; k < d.items.length; k++) if (d.items[k].$2) k});
    if (_last != null && _last!['event'] == eventId) _last!['on'] = on;
    _tickTimers[eventId]?.cancel();
    if (!isSharedList(m)) return;
    _tickTimers[eventId] = Timer(const Duration(seconds: 4), () {
      _tickTimers.remove(eventId);
      final set = on.toSet();
      unawaited(pushListUpdate(m, d.title, [for (var i = 0; i < d.items.length; i++) (d.items[i].$1, set.contains(i))]));
    });
  }

  void dispose() {
    _sub?.cancel();
  }
}

// ─────────────────────────────────────────────────────────────────────────────────────────────────
// Côté fenêtre : un petit écran à part (Android le lance tout seul), sans accès au reste de l'appli.
// Il reçoit son contenu en JSON et renvoie les coches / la fermeture / la taille.
// ─────────────────────────────────────────────────────────────────────────────────────────────────

void runOverlayApp() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _OverlayApp());
}

class _OverlayApp extends StatefulWidget {
  const _OverlayApp();
  @override
  State<_OverlayApp> createState() => _OverlayAppState();
}

class _OverlayAppState extends State<_OverlayApp> {
  Map<String, dynamic>? _p;
  Set<int> _on = {};
  bool _mini = false;
  double _w = 270, _h = 260;
  double _x = 0, _y = 0;
  double _sw = 400, _sh = 800;
  // déplacement : la fenêtre bouge sous le doigt, on suit donc la position du doigt « à l'écran »
  Offset? _dragStartWin, _dragStartFinger;
  bool _busy = false;
  Offset? _pendingMove;
  Size? _pendingSize;

  @override
  void initState() {
    super.initState();
    try {
      FlutterOverlayWindow.overlayListener.listen(_onData, onError: (_) {});
      FlutterOverlayWindow.shareData(jsonEncode({'ready': true})).catchError((_) => null);
    } catch (_) {}
  }

  void _onData(dynamic raw) {
    try {
      final j = raw is String ? jsonDecode(raw) : raw;
      if (j is! Map || j['kind'] == null) return;
      setState(() {
        final fresh = _p == null || _p!['event'] != j['event'];
        _p = Map<String, dynamic>.from(j);
        _on = {for (final x in (j['on'] as List? ?? const [])) (x as num).toInt()};
        if (fresh) {
          _w = (j['w'] as num?)?.toDouble() ?? _w;
          _h = (j['h'] as num?)?.toDouble() ?? _h;
          _x = (j['x'] as num?)?.toDouble() ?? _x;
          _y = (j['y'] as num?)?.toDouble() ?? _y;
          _mini = false;
        }
        _sw = (j['sw'] as num?)?.toDouble() ?? _sw;
        _sh = (j['sh'] as num?)?.toDouble() ?? _sh;
      });
    } catch (_) {}
  }

  void _send(Map<String, dynamic> m) {
    try {
      FlutterOverlayWindow.shareData(jsonEncode(m)).catchError((_) => null);
    } catch (_) {}
  }

  Future<void> _flush() async {
    if (_busy) return;
    _busy = true;
    try {
      while (_pendingMove != null || _pendingSize != null) {
        final mv = _pendingMove;
        final sz = _pendingSize;
        _pendingMove = null;
        _pendingSize = null;
        if (sz != null) await FlutterOverlayWindow.resizeOverlay(sz.width.round(), sz.height.round(), false);
        if (mv != null) await FlutterOverlayWindow.moveOverlay(OverlayPosition(mv.dx, mv.dy));
      }
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  void _moveTo(Offset p) {
    final w = _mini ? 60.0 : _w, h = _mini ? 60.0 : _h;
    _x = p.dx.clamp(0.0, (_sw - w).clamp(0.0, double.infinity));
    _y = p.dy.clamp(0.0, (_sh - h).clamp(0.0, double.infinity));
    _pendingMove = Offset(_x, _y);
    unawaited(_flush());
  }

  void _resize(Size s) {
    _pendingSize = s;
    unawaited(_flush());
  }

  void _setMini(bool on) {
    setState(() => _mini = on);
    _resize(on ? const Size(60, 60) : Size(_w, _h));
  }

  Future<void> _close() async {
    _send({'closed': true});
    try {
      await FlutterOverlayWindow.closeOverlay();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final accent = Color((p?['accent'] as num?)?.toInt() ?? 0xFF3478F6);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: accent, useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: accent, brightness: Brightness.dark, useMaterial3: true),
      color: Colors.transparent,
      home: Material(
        type: MaterialType.transparency,
        child: p == null ? const SizedBox.shrink() : (_mini ? _bubble(context, p) : _card(context, p)),
      ),
    );
  }

  Widget _bubble(BuildContext context, Map<String, dynamic> p) {
    final scheme = Theme.of(context).colorScheme;
    final icon = switch (p['kind']) {
      'list' => Icons.checklist_rounded,
      'image' => Icons.photo_outlined,
      'video' => Icons.smart_display_outlined,
      _ => Icons.sticky_note_2_outlined,
    };
    return GestureDetector(
      onTap: () => _setMini(false),
      onPanStart: (d) {
        _dragStartWin = Offset(_x, _y);
        _dragStartFinger = Offset(_x, _y) + d.globalPosition;
      },
      onPanUpdate: (d) {
        final finger = Offset(_x, _y) + d.globalPosition;
        _moveTo(_dragStartWin! + (finger - _dragStartFinger!));
      },
      child: Container(
        decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
        child: Center(child: Icon(icon, color: scheme.onPrimary)),
      ),
    );
  }

  Widget _card(BuildContext context, Map<String, dynamic> p) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          GestureDetector(
            onPanStart: (d) {
              _dragStartWin = Offset(_x, _y);
              _dragStartFinger = Offset(_x, _y) + d.globalPosition;
            },
            onPanUpdate: (d) {
              final finger = Offset(_x, _y) + d.globalPosition;
              _moveTo(_dragStartWin! + (finger - _dragStartFinger!));
            },
            child: Container(
              color: scheme.primary.withValues(alpha: 0.12),
              padding: const EdgeInsets.only(left: 10),
              child: Row(children: [
                Icon(Icons.drag_indicator_rounded, size: 18, color: scheme.primary),
                const SizedBox(width: 4),
                Expanded(
                  child: Text('${p['from'] ?? ''}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: scheme.primary, fontWeight: FontWeight.w600)),
                ),
                IconButton(
                  tooltip: 'Réduire en pastille',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.remove_rounded, size: 18),
                  onPressed: () => _setMini(true),
                ),
                IconButton(
                  tooltip: 'Fermer',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: _close,
                ),
              ]),
            ),
          ),
          Expanded(child: _content(context, p)),
        ]),
        Positioned(
          right: 0,
          bottom: 0,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanUpdate: (d) {
              // le coin haut-gauche ne bouge pas : la position du doigt donne la nouvelle taille
              setState(() {
                _w = (d.globalPosition.dx + 12).clamp(170.0, _sw - _x);
                _h = (d.globalPosition.dy + 12).clamp(110.0, _sh - _y);
              });
              _resize(Size(_w, _h));
            },
            onPanEnd: (_) => _send({
              'size': [_w.round(), _h.round()]
            }),
            child: Container(
              width: 34,
              height: 34,
              alignment: Alignment.bottomRight,
              padding: const EdgeInsets.all(6),
              child: Icon(Icons.open_in_full_rounded, size: 15, color: scheme.primary.withValues(alpha: 0.75)),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _content(BuildContext context, Map<String, dynamic> p) {
    final fg = Theme.of(context).colorScheme.onSurface;
    final headers = <String, String>{
      for (final e in ((p['headers'] as Map?) ?? const {}).entries) '${e.key}': '${e.value}',
    };
    switch (p['kind']) {
      case 'image':
        return ColoredBox(
          color: Colors.black,
          child: InteractiveViewer(
            maxScale: 5,
            child: Image.network('${p['url']}', headers: headers, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink()),
          ),
        );
      case 'video':
        final thumb = p['thumb'] == null
            ? null
            : Image.network('${p['thumb']}', headers: headers, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink());
        return FloatVideo(key: ValueKey(p['event']), url: '${p['url']}', headers: headers, placeholder: thumb);
      case 'list':
        final items = [for (final x in (p['items'] as List? ?? const [])) '$x'];
        final title = '${p['title'] ?? ''}';
        return ListView(padding: const EdgeInsets.fromLTRB(8, 6, 8, 26), children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: Text(title.isEmpty ? 'Liste' : title, style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 15)),
          ),
          for (var i = 0; i < items.length; i++)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                setState(() => _on.contains(i) ? _on.remove(i) : _on.add(i));
                _send({'tick': p['event'], 'on': _on.toList()});
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(_on.contains(i) ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      size: 20, color: _on.contains(i) ? Theme.of(context).colorScheme.primary : fg.withValues(alpha: 0.6)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(items[i],
                        style: TextStyle(
                          color: _on.contains(i) ? fg.withValues(alpha: 0.5) : fg,
                          decoration: _on.contains(i) ? TextDecoration.lineThrough : null,
                          fontSize: 14.5,
                        )),
                  ),
                ]),
              ),
            ),
        ]);
      default:
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 26),
          child: Text('${p['text'] ?? ''}', style: TextStyle(color: fg, fontSize: 14.5, height: 1.3)),
        );
    }
  }
}
