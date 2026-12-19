import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';
import '../media/video_page.dart';
import '../media/video_thumbs.dart';

final _urlRe = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);

/// Premier lien d'un texte (sans la ponctuation finale).
String? firstUrl(String text) {
  final m = _urlRe.firstMatch(text);
  if (m == null) return null;
  return m.group(0)!.replaceFirst(RegExp(r'[.,;:!?)\]]+$'), '');
}

/// Découpe un texte en morceaux : texte normal et liens.
List<(String, bool)> splitLinks(String text) {
  final out = <(String, bool)>[];
  var i = 0;
  for (final m in _urlRe.allMatches(text)) {
    var url = m.group(0)!;
    final trimmed = url.replaceFirst(RegExp(r'[.,;:!?)\]]+$'), '');
    if (m.start > i) out.add((text.substring(i, m.start), false));
    out.add((trimmed, true));
    if (trimmed.length < url.length) out.add((url.substring(trimmed.length), false));
    i = m.end;
  }
  if (i < text.length) out.add((text.substring(i), false));
  return out;
}

class LinkInfo {
  final String url;
  final String? title;
  final String? site;
  final String? image; // http(s) ou mxc://
  final bool video;
  final String? author; // page ou compte qui a publié (ex. « Drôles Vidéos »)
  /// Fichier vidéo lisible directement (og:video de la page), pour la lire dans l'appli.
  final String? videoUrl;
  const LinkInfo(this.url, {this.title, this.site, this.image, this.video = false, this.author, this.videoUrl});
}

final _cache = <String, Future<LinkInfo?>>{};

String? youtubeId(String url) {
  final m = RegExp(r'(?:youtube\.com/(?:watch\?(?:.*&)?v=|shorts/|embed/|live/)|youtu\.be/)([A-Za-z0-9_-]{11})').firstMatch(url);
  return m?.group(1);
}

/// Lien vers une vidéo (YouTube, TikTok, Reels, Facebook…) : affiché en grande vignette.
bool isVideoLink(String url) => _isVideoHost(url);

bool _isVideoHost(String host) => RegExp(
  r'(youtube\.com|youtu\.be|tiktok\.com|vm\.tiktok|instagram\.com/(reel|p)|fb\.watch|facebook\.com/(watch|reel|share/(r|v))|vimeo\.com|dailymotion\.com|twitch\.tv)',
).hasMatch(host);

bool _isMeta(String host) =>
    host.contains('facebook.com') || host == 'fb.watch' || host == 'fb.me' || host.contains('instagram.com');

Future<LinkInfo?> fetchLinkInfo(String url) => _cache.putIfAbsent(url, () => _fetch(url));

Future<LinkInfo?> _fetch(String url) async {
  final uri = Uri.tryParse(url);
  final api = store.api;
  if (uri == null || api == null) return null;
  final host = uri.host.replaceFirst('www.', '');
  final video = _isVideoHost(url);
  String? title, image, site, videoUrl;

  // 1. YouTube : la miniature est toujours disponible, le titre via oEmbed
  final yt = youtubeId(url);
  if (yt != null) {
    image = 'https://i.ytimg.com/vi/$yt/hqdefault.jpg';
    final o = await api.getPublicJson(Uri.https('www.youtube.com', '/oembed', {'url': url, 'format': 'json'}));
    return LinkInfo(
      url,
      title: o?['title'] as String?,
      site: 'YouTube',
      image: image,
      video: true,
      author: o?['author_name'] as String?,
    );
  }
  // 2. TikTok : oEmbed public
  if (host.contains('tiktok.com')) {
    final o = await api.getPublicJson(Uri.https('www.tiktok.com', '/oembed', {'url': url}));
    if (o != null) {
      return LinkInfo(
        url,
        title: o['title'] as String?,
        site: 'TikTok',
        image: o['thumbnail_url'] as String?,
        video: true,
        author: o['author_name'] as String?,
      );
    }
  }
  // 3. Aperçu calculé par ton serveur Matrix
  try {
    final p = await api.previewUrl(url);
    title = (p['og:title'] ?? p['title']) as String?;
    image = p['og:image'] as String?;
    site = p['og:site_name'] as String?;
  } catch (_) {}
  // 4. Sinon, lecture directe de la page (appli Android et PC)
  if ((title == null || image == null) && !kIsWeb) {
    // Facebook et Instagram ne donnent l'aperçu (titre, image) qu'à leur propre robot d'aperçu
    final meta = _isMeta(host);
    var raw = await api.getPublicHtml(uri, userAgent: meta ? 'facebookexternalhit/1.1' : null);
    if (meta && (raw == null || !raw.contains('og:'))) raw = await api.getPublicHtml(uri) ?? raw;
    final html = raw;
    if (html != null) {
      String? meta(String prop) {
        final a = RegExp(
          '<meta[^>]+(?:property|name)=["\']$prop["\'][^>]*content=["\']([^"\']+)["\']',
          caseSensitive: false,
        ).firstMatch(html);
        final b = RegExp(
          '<meta[^>]+content=["\']([^"\']+)["\'][^>]*(?:property|name)=["\']$prop["\']',
          caseSensitive: false,
        ).firstMatch(html);
        return _unescape((a ?? b)?.group(1));
      }

      title ??=
          meta('og:title') ??
          meta('twitter:title') ??
          _unescape(RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false).firstMatch(html)?.group(1));
      image ??= meta('og:image') ?? meta('twitter:image');
      site ??= meta('og:site_name');
      final v = meta('og:video:secure_url') ?? meta('og:video:url') ?? meta('og:video');
      if (v != null && v.startsWith('https://') && !v.contains('/embed') && !v.contains('.swf')) videoUrl = v;
    }
  }
  if (image != null && image.startsWith('//')) image = 'https:$image';
  // pages de connexion renvoyées à la place de la publication : pas un vrai titre
  if (title != null &&
      RegExp(r'^(facebook|instagram|log in|connexion|se connecter)', caseSensitive: false).hasMatch(title.trim()) &&
      image == null) {
    title = null;
  }
  // Facebook / Instagram sans aperçu : une carte simple quand même, toucher = la publication dans l'appli
  if (title == null && image == null && _isMeta(host)) {
    final ig = host.contains('instagram');
    return LinkInfo(
      url,
      title: video ? (ig ? 'Vidéo Instagram' : 'Vidéo Facebook') : (ig ? 'Publication Instagram' : 'Publication Facebook'),
      site: shareSourceLabel(url),
      video: video,
    );
  }
  if (title == null && image == null) return LinkInfo(url, site: host, video: video);
  return LinkInfo(url,
      title: title?.trim(), site: site ?? host, image: image, video: video || videoUrl != null, videoUrl: videoUrl);
}

String? _unescape(String? s) => s
    ?.replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&#x27;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>');

/// Carte d'aperçu sous un message. Une vidéo s'affiche comme dans Messenger : grande vignette arrondie,
/// source en haut, ▶ au centre, légende sur l'image, bouton partager à côté. Les autres liens : image en haut,
/// titre et site dessous. Un toucher ouvre le lien dans l'appli concernée (YouTube, TikTok, Facebook…).
class LinkPreview extends StatelessWidget {
  final String url;
  final Color fg;
  final double maxWidth;

  /// Le message ne contient que ce lien : le lien s'affiche seul tant que l'aperçu n'est pas là (ou s'il échoue).
  final bool alone;

  /// Aperçu déjà fourni par la passerelle (Messenger, Instagram…) : pas besoin d'aller chercher la page.
  final LinkInfo? given;

  /// Texte écrit avec le lien (affiché sur la vignette, au-dessus du titre de la vidéo).
  final String caption;
  const LinkPreview({
    super.key,
    required this.url,
    required this.fg,
    required this.maxWidth,
    this.alone = false,
    this.given,
    this.caption = '',
  });

  /// Aperçu fourni avec le message (com.beeper.linkpreviews).
  static LinkInfo? fromMap(Map<String, String>? p) {
    final url = p?['url'];
    if (p == null || url == null) return null;
    return LinkInfo(url, title: p['title'] ?? p['desc'], site: p['site'], image: p['image'], video: isVideoLink(url));
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<LinkInfo?>(
      future: given != null && (given!.image != null || given!.title != null) ? Future.value(given) : fetchLinkInfo(url),
      initialData: given,
      builder: (context, snap) {
        final info = snap.data;
        final video = info?.video ?? isVideoLink(url);
        if (video && alone) {
          return VideoCard(
            url: url,
            info: info,
            caption: caption,
            loading: snap.connectionState != ConnectionState.done,
            maxWidth: maxWidth,
          );
        }
        if (info == null || (info.title == null && info.image == null && !info.video)) {
          return alone ? _rawLink(context) : const SizedBox.shrink();
        }
        if (info.video) return VideoCard(url: url, info: info, loading: false, maxWidth: maxWidth, share: false);
        return _card(context, info);
      },
    );
  }

  Widget _rawLink(BuildContext context) => GestureDetector(
    onTap: () => openUrl(context, Uri.parse(url)),
    child: Text(
      url,
      style: TextStyle(color: fg, fontSize: 15.5, decoration: TextDecoration.underline),
    ),
  );

  Widget _card(BuildContext context, LinkInfo info) {
    final w = maxWidth.clamp(160.0, 300.0);
    Widget? img;
    if (info.image != null) {
      img = info.image!.startsWith('mxc://')
          ? MxcImage(info.image!, thumbSize: 640, width: w, height: w * 9 / 16)
          : Image.network(
              info.image!,
              width: w,
              height: w * 9 / 16,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => SizedBox(width: w, height: 0),
            );
    }
    return GestureDetector(
      onTap: () => openUrl(context, Uri.parse(info.url)),
      child: Container(
        width: w,
        margin: const EdgeInsets.only(top: 6),
        decoration: BoxDecoration(color: fg.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ?img,
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (info.title != null)
                    Text(
                      info.title!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                  if (info.site != null) Text(info.site!, style: TextStyle(color: fg.withValues(alpha: 0.7), fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Vignette de vidéo façon Messenger. Sans image (vidéo privée, site qui bloque) : fond sombre avec ▶ et titre,
/// toujours touchable.
class VideoCard extends StatelessWidget {
  final String url;
  final LinkInfo? info;
  final bool loading;
  final double maxWidth;
  final bool share;

  /// Toucher (par défaut : ouvrir le lien). Pour une vidéo reçue en fichier : l'enregistrer.
  final VoidCallback? onTap;

  /// Toucher le ▶ (s'il est différent du reste de la carte) : lire la vidéo dans l'appli.
  final VoidCallback? onPlay;
  final String caption;

  /// Vidéo reçue en fichier : type (pour fabriquer sa vignette si elle n'en a pas) et proportions (largeur / hauteur).
  final String? mime;
  final double? aspect;
  const VideoCard({
    super.key,
    required this.url,
    required this.info,
    required this.loading,
    required this.maxWidth,
    this.share = true,
    this.onTap,
    this.onPlay,
    this.caption = '',
    this.mime,
    this.aspect,
  });

  static const _white = TextStyle(
    color: Colors.white,
    shadows: [Shadow(blurRadius: 6, color: Colors.black54)],
  );

  @override
  Widget build(BuildContext context) {
    final w = maxWidth.clamp(180.0, 280.0);
    final source =
        info?.author ?? info?.site ?? (url.startsWith('http') ? Uri.tryParse(url)?.host.replaceFirst('www.', '') : null) ?? '';
    final image = info?.image;
    final title = [caption.trim(), info?.title?.trim() ?? ''].where((t) => t.isNotEmpty).toSet().join('\n');
    // sans vignette : format vertical (comme un Reel), assez haut pour que la légende ne touche pas le ▶
    final fallback = Container(
      width: w,
      height: w * (title.isEmpty ? 1.0 : 1.25),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2B2D42), Color(0xFF111111)],
        ),
      ),
    );
    // proportions de la vidéo quand on les connaît (paysage, portrait), sinon format Reel
    final h = aspect != null && aspect! > 0 ? (w / aspect!).clamp(w * 9 / 16, w * 1.6) : w * 1.25;
    Widget img;
    if (image == null && url.startsWith('mxc://') && VideoThumbs.supported) {
      // vidéo reçue sans vignette : une image de la vidéo, fabriquée sur l'appareil
      img = VideoThumbImage(mxc: url, mime: mime, width: w, height: h, fallback: fallback);
    } else if (image == null) {
      img = fallback;
    } else if (image.startsWith('mxc://')) {
      img = MxcImage(image, thumbSize: 640, width: w, height: h, fallback: fallback);
    } else {
      // format d'origine (vertical pour un Reel, horizontal pour YouTube), limité en hauteur
      img = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: w * 1.6, minHeight: w * 9 / 16),
        child: Image.network(image, width: w, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
      );
    }
    final card = GestureDetector(
      onTap: onTap ?? () => openUrl(context, Uri.parse(url)),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: SizedBox(
          width: w,
          child: Stack(
            alignment: Alignment.center,
            children: [
              img,
              // dégradés pour lire la source et la légende sur n'importe quelle image
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.45),
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.6),
                      ],
                      stops: const [0, 0.25, 0.6, 1],
                    ),
                  ),
                ),
              ),
              if (source.isNotEmpty)
                Positioned(
                  left: 12,
                  right: 12,
                  top: 10,
                  child: Row(
                    children: [
                      if (url.startsWith('http')) ...[_SiteIcon(url: url, size: 22), const SizedBox(width: 8)],
                      Expanded(
                        child: Text(
                          source,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _white.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              loading
                  ? const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                  : GestureDetector(
                      // ▶ : lecture ici ; le reste de la carte (titre, source) ouvre la publication
                      onTap: onPlay ?? info?.playHere(context),
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), shape: BoxShape.circle),
                          child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 40),
                        ),
                      ),
                    ),
              if (title.isNotEmpty)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 10,
                  child: Text(
                    title,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: _white.copyWith(fontSize: 14.5, height: 1.25),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (!share) return Padding(padding: const EdgeInsets.only(top: 6), child: card);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: card),
        const SizedBox(width: 8),
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          shape: const CircleBorder(),
          child: IconButton(
            tooltip: 'Partager',
            icon: const Icon(Icons.shortcut_rounded),
            onPressed: () => shareLink(context, url),
          ),
        ),
      ],
    );
  }
}

/// Partager un lien : feuille de partage Android, sinon copie (PC, web).
Future<void> shareLink(BuildContext context, String url) async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      await const MethodChannel('fr.louis.messagerie/snap').invokeMethod('shareText', {'text': url});
      return;
    } catch (_) {}
  }
  await Clipboard.setData(ClipboardData(text: url));
  if (context.mounted) toast(context, 'Lien copié');
}

/// Petite icône du site (favicon) ; rien si elle ne charge pas.
class _SiteIcon extends StatelessWidget {
  final String url;
  final double size;
  const _SiteIcon({required this.url, required this.size});

  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(url)?.host;
    if (host == null || host.isEmpty) return const SizedBox.shrink();
    return ClipOval(
      child: Container(
        width: size,
        height: size,
        color: Colors.white,
        padding: const EdgeInsets.all(3),
        child: Image.network(
          'https://$host/favicon.ico',
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => Icon(Icons.play_circle_fill, size: size - 6, color: Colors.black87),
        ),
      ),
    );
  }
}

/// Lien partagé (publication, annonce Marketplace, vidéo Facebook…) porté par une photo ou une vidéo reçue
/// de Messenger. Null pour une photo ordinaire.
String? sharedUrlOf(Msg m) {
  if (m.mxc == null || m.deleted || !(m.isImage || m.msgtype == 'm.video')) return null;
  final s = m.preview?['share'];
  if (s != null) return s;
  // messages gardés en mémoire par une version d'avant : la légende commence par le lien
  final c = m.caption?.trimLeft();
  final u = c == null ? null : firstUrl(c);
  return u != null && c!.startsWith(u) ? u : null;
}

/// Ce que la personne a écrit avec le partage (sans le lien), ou null.
String? sharedTextOf(Msg m, String url) {
  final t = (m.caption ?? '').replaceAll(url, '').trim();
  return t.isEmpty ? null : t;
}

/// Nom court de la source, comme Messenger l'affiche sous la carte.
String shareSourceLabel(String url) {
  final u = Uri.tryParse(url);
  final host = (u?.host ?? '').replaceFirst(RegExp(r'^(www|m|web|l)\.'), '');
  if (host.contains('facebook.com') || host == 'fb.watch' || host == 'fb.me') {
    return (u?.path ?? '').contains('/marketplace') ? 'Marketplace' : 'facebook.com';
  }
  if (host.contains('instagram.com')) return 'instagram.com';
  return host;
}

/// Publication ou annonce partagée, présentée comme dans Messenger : l'image en haut, puis sur fond gris
/// le titre, la description et la source. Un toucher ouvre la publication (dans l'appli Facebook si elle est là).
class SharedPostCard extends StatelessWidget {
  final Msg msg;
  final String url;
  final double maxWidth;

  /// Vidéo partagée : toucher l'image (▶) la lit dans l'appli ; toucher le bandeau du titre ouvre la publication.
  final VoidCallback? onPlay;
  const SharedPostCard({super.key, required this.msg, required this.url, required this.maxWidth, this.onPlay});

  @override
  Widget build(BuildContext context) {
    final title = msg.preview?['title'];
    final desc = msg.preview?['desc'];
    // pas de titre donné par Messenger : on le cherche sur la page (une fois, gardé en cache)
    if (title == null && desc == null) {
      return FutureBuilder<LinkInfo?>(
        future: fetchLinkInfo(url),
        builder: (context, snap) => _build(context, snap.data?.title, null),
      );
    }
    return _build(context, title, desc);
  }

  Widget _build(BuildContext context, String? title, String? desc) {
    final scheme = Theme.of(context).colorScheme;
    final w = maxWidth.clamp(200.0, 300.0);
    final ratio = (msg.width ?? 0) > 0 && (msg.height ?? 0) > 0 ? msg.width! / msg.height! : 1.0;
    final video = onPlay != null;
    final h = (w / ratio).clamp(w * 0.5, video ? w * 1.6 : w * 1.25);
    final fg = scheme.onSurface;
    final source = shareSourceLabel(url);
    Widget media;
    if (video) {
      final dark = Container(width: w, height: h, color: const Color(0xFF1C1C1E));
      final thumb = msg.thumb != null
          ? MxcImage(msg.thumb!, thumbSize: 800, width: w, height: h, fallback: dark)
          : VideoThumbs.supported
          ? VideoThumbImage(mxc: msg.mxc!, mime: msg.mimetype, width: w, height: h, fallback: dark)
          : dark;
      media = GestureDetector(
        onTap: onPlay,
        child: Stack(
          alignment: Alignment.center,
          children: [
            thumb,
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), shape: BoxShape.circle),
              child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 40),
            ),
          ],
        ),
      );
    } else {
      media = MxcImage(
        msg.mxc!,
        thumbSize: 800,
        width: w,
        height: h,
        fallback: Container(
          width: w,
          height: h * 0.6,
          color: fg.withValues(alpha: 0.06),
          child: Icon(Icons.image_outlined, color: fg.withValues(alpha: 0.4)),
        ),
      );
    }
    final band = GestureDetector(
      onTap: () => openUrl(context, Uri.parse(url)),
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: w,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title != null && title.isNotEmpty)
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 15, height: 1.25),
                ),
              if (desc != null && desc.isNotEmpty && desc != title)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    desc,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg.withValues(alpha: 0.75), fontSize: 13.5, height: 1.25),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(source, style: TextStyle(color: fg.withValues(alpha: 0.6), fontSize: 12.5)),
              ),
            ],
          ),
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: Container(
        width: w,
        color: scheme.surfaceContainerHighest,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // photo : toute la carte ouvre la publication ; vidéo : l'image la lit ici
            video ? media : GestureDetector(onTap: () => openUrl(context, Uri.parse(url)), child: media),
            band,
          ],
        ),
      ),
    );
  }
}


extension on LinkInfo {
  /// Lecture dans l'appli quand la page donne le fichier vidéo (sinon null : le ▶ ouvre la publication).
  VoidCallback? playHere(BuildContext context) {
    final v = videoUrl;
    if (v == null || kIsWeb) return null;
    return () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => VideoPage(mxc: '', webUrl: v, name: title ?? 'Vidéo', mime: 'video/mp4', onFail: () => openUrl(context, Uri.parse(url)))));
  }
}
