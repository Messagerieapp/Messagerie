import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';

import '../../core/app.dart';
import 'disk_image.dart';

String _two(int n) => n.toString().padLeft(2, '0');

String formatShortTime(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) return '${_two(d.hour)}:${_two(d.minute)}';
  final yesterday = now.subtract(const Duration(days: 1));
  if (d.year == yesterday.year && d.month == yesterday.month && d.day == yesterday.day) return 'Hier';
  if (now.difference(d).inDays < 7) return const ['lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'][d.weekday - 1];
  return '${_two(d.day)}/${_two(d.month)}';
}

String formatTime(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return '${_two(d.hour)}:${_two(d.minute)}';
}

String formatDay(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final now = DateTime.now();
  if (d.year == now.year && d.month == now.month && d.day == now.day) return "Aujourd'hui";
  final y = now.subtract(const Duration(days: 1));
  if (d.year == y.year && d.month == y.month && d.day == y.day) return 'Hier';
  const months = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
  return '${d.day} ${months[d.month - 1]}${d.year != now.year ? ' ${d.year}' : ''}';
}

String formatDuration(int ms) {
  final s = (ms / 1000).round();
  return '${s ~/ 60}:${_two(s % 60)}';
}

String initials(String name) {
  if (AppStore.looksLikePhone(name)) return '';
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts[0].characters.first.toUpperCase();
  return (parts[0].characters.first + parts[1].characters.first).toUpperCase();
}

/// Image d'un média du serveur (les médias demandent d'être connecté).
class MxcImage extends StatelessWidget {
  final String mxc;
  final int? thumbSize;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? fallback;
  final bool scaled; // miniature 800x600 proportionnée
  const MxcImage(this.mxc, {super.key, this.thumbSize, this.width, this.height, this.fit = BoxFit.cover, this.fallback, this.scaled = false});

  @override
  Widget build(BuildContext context) {
    final url = store.api?.mediaUrl(mxc, thumbSize: thumbSize, scale: scaled);
    if (url == null) return fallback ?? const SizedBox.shrink();
    return Image(
      image: cachedNetworkImage(url, store.api!.authHeaders),
      width: width,
      height: height,
      fit: fit,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => fallback ?? SizedBox(width: width, height: height),
      loadingBuilder: (context, child, progress) => progress == null
          ? child
          : SizedBox(
              width: width,
              height: height,
              child: const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
            ),
    );
  }
}

/// Avatar d'un contact : sa photo (choisie ou celle d'un réseau), sinon ses initiales,
/// avec une pastille de couleur par réseau.
class ContactAvatar extends StatelessWidget {
  final Contact contact;
  final double radius;
  final bool showNetworks;
  const ContactAvatar({super.key, required this.contact, this.radius = 24, this.showNetworks = true});

  @override
  Widget build(BuildContext context) {
    final nets = store.networksOf(contact).toList()..sort((a, b) => a.index.compareTo(b.index));
    final mxc = store.avatarOf(contact);
    return SizedBox(
      width: radius * 2 + 4,
      height: radius * 2 + 4,
      child: Stack(clipBehavior: Clip.none, children: [
        if (mxc == null && contact.rooms.any(store.isGroup))
          GroupAvatar(room: contact.rooms.firstWhere(store.isGroup), name: contact.name, radius: radius)
        else
          PlainAvatar(name: contact.name, mxc: mxc, radius: radius, group: contact.rooms.any(store.isGroup)),
        if (showNetworks)
          Positioned(
            right: -2,
            bottom: -2,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              for (final n in nets)
                Container(
                  width: radius * 0.58,
                  height: radius * 0.58,
                  margin: const EdgeInsets.only(left: 1),
                  decoration: BoxDecoration(
                    color: n.color,
                    shape: BoxShape.circle,
                    border: Border.all(color: Theme.of(context).scaffoldBackgroundColor, width: 2),
                  ),
                ),
            ]),
          ),
      ]),
    );
  }
}

/// Groupe sans photo : les visages de deux participants, l'un sur l'autre (comme sur iPhone).
class GroupAvatar extends StatelessWidget {
  final RoomInfo room;
  final String name;
  final double radius;
  const GroupAvatar({super.key, required this.room, required this.name, this.radius = 24});

  @override
  Widget build(BuildContext context) {
    final members = store.groupMembers(room);
    if (members.length < 2) return PlainAvatar(name: name, radius: radius, group: true);
    final small = radius * 0.72;
    final ring = Theme.of(context).colorScheme.surface;
    Widget face(String u) => Container(
          padding: const EdgeInsets.all(1.5),
          decoration: BoxDecoration(color: ring, shape: BoxShape.circle),
          child: PlainAvatar(name: store.senderName(room, u), mxc: room.memberAvatars[u], radius: small),
        );
    return SizedBox(
      width: radius * 2,
      height: radius * 2,
      child: Stack(children: [
        Positioned(right: 0, top: 0, child: face(members[1])),
        Positioned(left: 0, bottom: 0, child: face(members[0])),
      ]),
    );
  }
}

class PlainAvatar extends StatelessWidget {
  final String name;
  final String? mxc;
  final double radius;
  final bool group;
  const PlainAvatar({super.key, required this.name, this.mxc, this.radius = 24, this.group = false});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // une couleur douce et stable par personne, comme sur iPhone
    final hue = (name.hashCode % 360).abs().toDouble();
    final bg = HSLColor.fromAHSL(1, hue, 0.45, Theme.of(context).brightness == Brightness.dark ? 0.35 : 0.80).toColor();
    final text = initials(name);
    final fallback = CircleAvatar(
      radius: radius,
      backgroundColor: bg,
      child: text.isEmpty || group
          ? Icon(group ? Icons.group_rounded : Icons.person_rounded, size: radius, color: scheme.onSurface.withValues(alpha: 0.7))
          : Text(text,
              style: TextStyle(
                  color: scheme.onSurface.withValues(alpha: 0.8), fontWeight: FontWeight.w600, fontSize: radius * 0.7)),
    );
    if (mxc == null) return fallback;
    return ClipOval(
      child: MxcImage(mxc!, thumbSize: 128, width: radius * 2, height: radius * 2, fallback: fallback),
    );
  }
}

class NetworkDotsLogo extends StatelessWidget {
  final double size;
  const NetworkDotsLogo({super.key, this.size = 44});
  @override
  Widget build(BuildContext context) {
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      for (final n in [Network.messenger, Network.whatsapp, Network.instagram, Network.sms])
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          width: size,
          height: size,
          decoration: BoxDecoration(color: n.color, borderRadius: BorderRadius.circular(size * 0.32)),
          child: Icon(n.icon, color: Colors.white, size: size * 0.55),
        ),
    ]);
  }
}

/// Petite étiquette colorée « WhatsApp », « SMS »…
class NetworkBadge extends StatelessWidget {
  final Network network;
  final bool small;
  const NetworkBadge(this.network, {super.key, this.small = false});
  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(network.icon, size: small ? 11 : 14, color: network.color),
      const SizedBox(width: 3),
      Text(network.label,
          style: TextStyle(fontSize: small ? 11 : 13, color: network.color, fontWeight: FontWeight.w600)),
    ]);
  }
}

Future<bool> confirm(BuildContext context, String title, String message,
    {String ok = 'Confirmer', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: Theme.of(ctx).colorScheme.error) : null,
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r == true;
}

/// Petite croix dans un champ de recherche : visible dès qu'il y a du texte, l'efface d'un geste.
Widget clearSearch(TextEditingController c, {VoidCallback? onCleared}) => ValueListenableBuilder<TextEditingValue>(
      valueListenable: c,
      builder: (context, v, _) => v.text.isEmpty
          ? const SizedBox.shrink()
          : IconButton(
              tooltip: 'Effacer',
              icon: const Icon(Icons.cancel, size: 20),
              onPressed: () {
                c.clear();
                onCleared?.call();
              },
            ),
    );

void toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
}

/// Rangée horizontale qui défile comme un carrousel, aussi à la souris (PC, web) :
/// glisser, molette, et flèches ‹ › sur les bords quand tout ne tient pas.
class ChipCarousel extends StatefulWidget {
  final List<Widget> children;
  final EdgeInsets padding;
  const ChipCarousel({super.key, required this.children, this.padding = const EdgeInsets.symmetric(horizontal: 8)});

  @override
  State<ChipCarousel> createState() => _ChipCarouselState();
}

class _ChipCarouselState extends State<ChipCarousel> {
  final _ctrl = ScrollController();
  bool _canLeft = false;
  bool _canRight = false;
  bool _mouse = false; // flèches seulement avec une souris (au doigt, on fait glisser)

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(_update);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void didUpdateWidget(covariant ChipCarousel old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) => _update());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _update() {
    if (!mounted || !_ctrl.hasClients) return;
    final p = _ctrl.position;
    final l = p.pixels > 1;
    final r = p.pixels < p.maxScrollExtent - 1;
    if (l != _canLeft || r != _canRight) {
      setState(() {
        _canLeft = l;
        _canRight = r;
      });
    }
  }

  void _by(double dx) {
    if (!_ctrl.hasClients) return;
    final p = _ctrl.position;
    _ctrl.animateTo(
      (p.pixels + dx).clamp(0.0, p.maxScrollExtent),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  Widget _arrow(bool left) {
    final scheme = Theme.of(context).colorScheme;
    final bg = Theme.of(context).scaffoldBackgroundColor;
    return Positioned(
      left: left ? 0 : null,
      right: left ? null : 0,
      top: 0,
      bottom: 0,
      child: Container(
        width: 44,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: left ? Alignment.centerLeft : Alignment.centerRight,
            end: left ? Alignment.centerRight : Alignment.centerLeft,
            colors: [bg, bg.withValues(alpha: 0)],
          ),
        ),
        alignment: left ? Alignment.centerLeft : Alignment.centerRight,
        child: Material(
          color: scheme.surfaceContainerHighest,
          shape: const CircleBorder(),
          elevation: 1,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => _by((left ? -1 : 1) * (_ctrl.position.viewportDimension * 0.7)),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(left ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, size: 22),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (e) {
        if (e.kind == PointerDeviceKind.mouse && !_mouse) setState(() => _mouse = true);
      },
      onExit: (_) {
        if (_mouse) setState(() => _mouse = false);
      },
      child: Listener(
        // molette verticale → défilement horizontal
        onPointerSignal: (e) {
          if (e is PointerScrollEvent && _ctrl.hasClients) {
            final d = e.scrollDelta.dx.abs() > e.scrollDelta.dy.abs() ? e.scrollDelta.dx : e.scrollDelta.dy;
            final p = _ctrl.position;
            _ctrl.jumpTo((p.pixels + d).clamp(0.0, p.maxScrollExtent));
          }
        },
        child: Stack(
          children: [
            ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                dragDevices: {...PointerDeviceKind.values},
                scrollbars: false,
              ),
              child: ListView(
                controller: _ctrl,
                scrollDirection: Axis.horizontal,
                padding: widget.padding,
                children: widget.children,
              ),
            ),
            if (_mouse && _canLeft) _arrow(true),
            if (_mouse && _canRight) _arrow(false),
          ],
        ),
      ),
    );
  }
}
