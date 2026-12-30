import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/app.dart';
import '../common/disk_image.dart';
import '../common/widgets.dart';
import '../settings/settings_page.dart' show pickColor;

/// Fond d'une conversation : une couleur douce ou une photo, plus ou moins marquée.
/// Enregistré en texte (réglages synchronisés) : « c:ARGB|force », « mxc://…|force » ou « none ».
class ChatBg {
  final int? color;
  final String? mxc;
  final int strength; // 10 à 100
  const ChatBg({this.color, this.mxc, this.strength = 60});

  static ChatBg? parse(String? s) {
    if (s == null || s.isEmpty || s == 'none') return null;
    final i = s.lastIndexOf('|');
    final v = i < 0 ? s : s.substring(0, i);
    final force = (i < 0 ? null : int.tryParse(s.substring(i + 1)))?.clamp(10, 100) ?? 60;
    if (v.startsWith('mxc://')) return ChatBg(mxc: v, strength: force);
    final c = v.startsWith('c:') ? int.tryParse(v.substring(2)) : null;
    return c == null ? null : ChatBg(color: c, strength: force);
  }

  String encode() => '${mxc ?? 'c:$color'}|$strength';
  ChatBg withStrength(int s) => ChatBg(color: color, mxc: mxc, strength: s);

  /// Fond à afficher pour cette personne : le sien, sinon celui de toutes les conversations.
  static ChatBg? of(String? contactKey) =>
      parse((contactKey == null ? null : store.data.backgrounds[contactKey]) ?? store.settings.chatBackground);
}

/// Dit aux bulles qu'il y a un fond derrière elles : elles deviennent opaques, pour rester lisibles.
class OnBackground extends InheritedWidget {
  final bool active;
  const OnBackground({super.key, required this.active, required super.child});
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<OnBackground>()?.active ?? false;
  @override
  bool updateShouldNotify(OnBackground old) => old.active != active;

  /// Petit texte posé hors d'une bulle (« Lu », réseau) : sur une pastille quand il y a un fond.
  static Widget pill(BuildContext context, Widget child) => !of(context)
      ? child
      : Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: Theme.of(context).scaffoldBackgroundColor.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(9),
          ),
          child: child,
        );
}

/// Le fond lui-même. Une photo introuvable (hors ligne) laisse simplement le fond habituel.
class ChatBackground extends StatelessWidget {
  final ChatBg? bg;
  const ChatBackground(this.bg, {super.key});

  @override
  Widget build(BuildContext context) {
    final b = bg;
    if (b == null) return const SizedBox.shrink();
    final base = Theme.of(context).scaffoldBackgroundColor;
    if (b.color != null) {
      return ColoredBox(color: Color.alphaBlend(Color(b.color!).withValues(alpha: b.strength / 200), base));
    }
    final url = store.api?.mediaUrl(b.mxc);
    if (url == null) return const SizedBox.shrink();
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image(
            image: cachedNetworkImage(url, store.api!.authHeaders),
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
          ColoredBox(color: base.withValues(alpha: 1 - b.strength / 100)),
        ],
      ),
    );
  }
}

/// Choix du fond : pour toutes les conversations ([contactKey] null) ou pour une seule.
class BackgroundPage extends StatefulWidget {
  final String? contactKey;
  final String? name;
  const BackgroundPage({super.key, this.contactKey, this.name});
  @override
  State<BackgroundPage> createState() => _BackgroundPageState();
}

class _BackgroundPageState extends State<BackgroundPage> {
  late String? _value = widget.contactKey == null ? store.settings.chatBackground : store.data.backgrounds[widget.contactKey];
  bool _busy = false;

  ChatBg? get _shown => ChatBg.parse(_value ?? (widget.contactKey == null ? null : store.settings.chatBackground));

  Future<void> _set(String? v) async {
    setState(() => _value = v);
    await _save();
  }

  Future<void> _save() async {
    try {
      await store.setChatBackground(widget.contactKey, _value);
    } catch (_) {
      if (mounted) toast(context, 'Enregistrement impossible, réessaie quand tu seras connecté');
    }
  }

  Future<void> _photo() async {
    try {
      final img = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, maxHeight: 2400, imageQuality: 85);
      if (img == null || !mounted) return;
      setState(() => _busy = true);
      final mxc = await store.api!.upload(await img.readAsBytes(), img.mimeType ?? 'image/jpeg', 'fond');
      if (mounted) await _set(ChatBg(mxc: mxc, strength: _shown?.strength ?? 60).encode());
    } catch (_) {
      if (mounted) toast(context, 'Cette photo n\'a pas pu être envoyée, réessaie');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _color() async {
    final c = await pickColor(context, 'Couleur du fond', _shown?.color ?? 0);
    if (c != null && mounted) await _set(ChatBg(color: c, strength: _shown?.strength ?? 60).encode());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final one = widget.contactKey != null;
    final bg = _shown;
    Widget bubble(String t, bool mine) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: mine ? scheme.primary : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(t, style: TextStyle(fontSize: 15.5, color: mine ? scheme.onPrimary : scheme.onSurface)),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text(one ? 'Fond avec ${widget.name ?? 'cette personne'}' : 'Fond des conversations')),
      body: SafeArea(
        child: Column(
          children: [
            // aperçu en haut, boutons en bas (à portée du pouce)
            Expanded(
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Stack(
                  children: [
                    Positioned.fill(child: ChatBackground(bg)),
                    ListView(
                      reverse: true,
                      padding: const EdgeInsets.all(12),
                      children: [
                        bubble('Parfait, à tout à l\'heure 😊', true),
                        bubble('J\'arrive vers 18h', false),
                        bubble('Tu viens ce soir ?', true),
                      ],
                    ),
                    if (_busy) const Center(child: CircularProgressIndicator()),
                  ],
                ),
              ),
            ),
            if (bg != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    const Text('Discret'),
                    Expanded(
                      child: Slider(
                        min: 10,
                        max: 100,
                        divisions: 9,
                        value: bg.strength.toDouble(),
                        onChanged: (v) => setState(() => _value = bg.withStrength(v.round()).encode()),
                        onChangeEnd: (_) => _save(),
                      ),
                    ),
                    const Text('Marqué'),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _busy ? null : _photo,
                      icon: const Icon(Icons.photo_outlined),
                      label: const Text('Photo'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _busy ? null : _color,
                      icon: const Icon(Icons.palette_outlined),
                      label: const Text('Couleur'),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  if (one && _value != null)
                    TextButton(onPressed: _busy ? null : () => _set(null), child: const Text('Comme les autres conversations')),
                  if (bg != null) TextButton(onPressed: _busy ? null : () => _set(one ? 'none' : null), child: const Text('Aucun fond')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
