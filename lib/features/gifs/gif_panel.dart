import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../../core/app.dart';
import '../common/widgets.dart';

/// Un GIF de la bibliothèque GIPHY.
class Gif {
  final String id;
  final String previewUrl;
  final String sendUrl;
  final int width;
  final int height;
  Gif(this.id, this.previewUrl, this.sendUrl, this.width, this.height);
}

/// Accès à la bibliothèque GIPHY. La clé est un réglage du serveur : la changer ne demande pas de recompiler.
class GiphyApi {
  final String key;
  GiphyApi(this.key);

  Future<List<Gif>> trending() => _get('trending', {});
  Future<List<Gif>> search(String q) => _get('search', {'q': q});

  Future<List<Gif>> _get(String path, Map<String, String> q) async {
    final params = {'limit': '36', 'rating': 'pg-13', 'lang': 'fr', 'bundle': 'messaging_non_clips', ...q};
    final hs = store.api!.homeserver.replaceFirst(RegExp(r'/+$'), '');
    // relais GIF du serveur (/_gif/), qui détient la clé ; une clé saisie dans les Réglages sert de secours
    final relay = Uri.parse('$hs/_gif/v1/gifs/$path').replace(queryParameters: params);
    var res = await http.get(relay, headers: store.api!.authHeaders).timeout(const Duration(seconds: 15));
    if (res.statusCode >= 400 && key.isNotEmpty) {
      final direct = Uri.https('api.giphy.com', '/v1/gifs/$path', {'api_key': key, ...params});
      final r2 = await http.get(direct).timeout(const Duration(seconds: 15));
      if (r2.statusCode < 400) res = r2;
    }
    if (res.statusCode >= 400) {
      throw Exception('GIF indisponibles pour l\'instant (erreur ${res.statusCode}), réessaie plus tard');
    }
    final data = jsonDecode(res.body)['data'] as List;
    return [
      for (final g in data)
        if (g['images'] is Map)
          Gif(
            g['id'],
            (g['images']['fixed_width_downsampled'] ?? g['images']['fixed_width'])['url'],
            (g['images']['downsized'] ?? g['images']['original'])['url'],
            int.tryParse('${(g['images']['downsized'] ?? g['images']['original'])['width']}') ?? 300,
            int.tryParse('${(g['images']['downsized'] ?? g['images']['original'])['height']}') ?? 300,
          ),
    ];
  }

  static Future<Uint8List> download(String url) async {
    final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
    if (res.statusCode >= 400) throw Exception('Téléchargement du GIF impossible');
    return res.bodyBytes;
  }
}

/// Panneau GIF : tendances, catégories rapides et recherche.
class GifPanel extends StatefulWidget {
  final Color accent;
  final Future<void> Function(Gif gif) onPick;
  final VoidCallback onOpenSettings;
  const GifPanel({super.key, required this.accent, required this.onPick, required this.onOpenSettings});
  @override
  State<GifPanel> createState() => _GifPanelState();
}

class _GifPanelState extends State<GifPanel> {
  static const _moods = [
    'Tendances',
    'Mdr',
    'Merci',
    'Bravo',
    'Bisous',
    'Oui',
    'Non',
    'Wow',
    'Bonne nuit',
    'Joyeux anniversaire',
    'Danse',
    'Fatigué',
    'Je t\'aime',
    'Désolé',
    'Ok',
  ];
  final _q = TextEditingController();
  String _mood = 'Tendances';
  List<Gif> _gifs = [];
  bool _loading = false;
  String? _error;
  Timer? _debounce;
  final Map<String, List<Gif>> _cache = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final key = store.settings.gifApiKey ?? '';
    final term = _q.text.trim().isNotEmpty ? _q.text.trim() : (_mood == 'Tendances' ? '' : _mood);
    if (_cache[term] != null) {
      setState(() => _gifs = _cache[term]!);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = GiphyApi(key);
      final r = term.isEmpty ? await api.trending() : await api.search(term);
      _cache[term] = r;
      if (mounted) setState(() => _gifs = r);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.of(context).size.width > 600;
    return Container(
      height: 320,
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 4),
            child: TextField(
              controller: _q,
              decoration: InputDecoration(
                hintText: 'Rechercher un GIF',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: clearSearch(_q, onCleared: () {
                  _debounce?.cancel();
                  _load();
                }),
                isDense: true,
                filled: true,
                fillColor: scheme.surface,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
              ),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 400), _load);
              },
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              children: [
                for (final m in _moods)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: ChoiceChip(
                      label: Text(m),
                      showCheckmark: false,
                      selected: _q.text.isEmpty && _mood == m,
                      selectedColor: widget.accent.withValues(alpha: 0.25),
                      onSelected: (_) {
                        _q.clear();
                        if (mounted) setState(() => _mood = m);
                        _load();
                      },
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.gif_box_outlined, size: 40),
                        const SizedBox(height: 8),
                        const Text('GIF indisponibles pour le moment', style: TextStyle(fontWeight: FontWeight.w600)),
                        const SizedBox(height: 6),
                        const Text('Astuce : touche le bouton GIF de ton clavier (Gboard, Samsung…) pour en envoyer quand même.',
                            textAlign: TextAlign.center),
                        const SizedBox(height: 6),
                        Text(_error!, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                      ]),
                    ),
                  )
                : _loading && _gifs.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : GridView.builder(
                    padding: const EdgeInsets.all(6),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: wide ? 4 : 3,
                      mainAxisSpacing: 4,
                      crossAxisSpacing: 4,
                    ),
                    itemCount: _gifs.length,
                    itemBuilder: (context, i) {
                      final g = _gifs[i];
                      return InkWell(
                        onTap: () => widget.onPick(g),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(
                            g.previewUrl,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(color: scheme.surfaceContainerHighest),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('Propulsé par GIPHY', style: Theme.of(context).textTheme.labelSmall),
          ),
        ],
      ),
    );
  }
}
