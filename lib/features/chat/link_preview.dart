import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';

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
  const LinkInfo(this.url, {this.title, this.site, this.image, this.video = false});
}

final _cache = <String, Future<LinkInfo?>>{};

String? youtubeId(String url) {
  final m = RegExp(r'(?:youtube\.com/(?:watch\?(?:.*&)?v=|shorts/|embed/|live/)|youtu\.be/)([A-Za-z0-9_-]{11})').firstMatch(url);
  return m?.group(1);
}

bool _isVideoHost(String host) => RegExp(
        r'(youtube\.com|youtu\.be|tiktok\.com|vm\.tiktok|instagram\.com/(reel|p)|fb\.watch|facebook\.com/(watch|reel|share/(r|v))|vimeo\.com|dailymotion\.com|twitch\.tv)')
    .hasMatch(host);

Future<LinkInfo?> fetchLinkInfo(String url) => _cache.putIfAbsent(url, () => _fetch(url));

Future<LinkInfo?> _fetch(String url) async {
  final uri = Uri.tryParse(url);
  final api = store.api;
  if (uri == null || api == null) return null;
  final host = uri.host.replaceFirst('www.', '');
  final video = _isVideoHost(url);
  String? title, image, site;

  // 1. YouTube : la miniature est toujours disponible, le titre via oEmbed
  final yt = youtubeId(url);
  if (yt != null) {
    image = 'https://i.ytimg.com/vi/$yt/hqdefault.jpg';
    final o = await api.getPublicJson(Uri.https('www.youtube.com', '/oembed', {'url': url, 'format': 'json'}));
    return LinkInfo(url, title: o?['title'] as String?, site: 'YouTube', image: image, video: true);
  }
  // 2. TikTok : oEmbed public
  if (host.contains('tiktok.com')) {
    final o = await api.getPublicJson(Uri.https('www.tiktok.com', '/oembed', {'url': url}));
    if (o != null) {
      return LinkInfo(url, title: o['title'] as String?, site: 'TikTok', image: o['thumbnail_url'] as String?, video: true);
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
    final html = await api.getPublicHtml(uri);
    if (html != null) {
      String? meta(String prop) {
        final a = RegExp('<meta[^>]+(?:property|name)=["\']$prop["\'][^>]*content=["\']([^"\']+)["\']', caseSensitive: false)
            .firstMatch(html);
        final b = RegExp('<meta[^>]+content=["\']([^"\']+)["\'][^>]*(?:property|name)=["\']$prop["\']', caseSensitive: false)
            .firstMatch(html);
        return _unescape((a ?? b)?.group(1));
      }

      title ??= meta('og:title') ?? meta('twitter:title') ?? _unescape(RegExp(r'<title[^>]*>([^<]+)</title>', caseSensitive: false).firstMatch(html)?.group(1));
      image ??= meta('og:image') ?? meta('twitter:image');
      site ??= meta('og:site_name');
    }
  }
  if (image != null && image.startsWith('//')) image = 'https:$image';
  if (title == null && image == null) return LinkInfo(url, site: host, video: video);
  return LinkInfo(url, title: title?.trim(), site: site ?? host, image: image, video: video);
}

String? _unescape(String? s) => s
    ?.replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&#x27;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>');

/// Carte d'aperçu sous un message : miniature (▶ si vidéo), titre, site. Un toucher ouvre le lien
/// dans l'appli concernée (YouTube, TikTok, Facebook…) ou le navigateur.
class LinkPreview extends StatelessWidget {
  final String url;
  final Color fg;
  final double maxWidth;
  const LinkPreview({super.key, required this.url, required this.fg, required this.maxWidth});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<LinkInfo?>(
      future: fetchLinkInfo(url),
      builder: (context, snap) {
        final info = snap.data;
        if (info == null || (info.title == null && info.image == null && !info.video)) return const SizedBox.shrink();
        final w = maxWidth.clamp(160.0, 300.0);
        Widget? img;
        if (info.image != null) {
          img = info.image!.startsWith('mxc://')
              ? MxcImage(info.image!, thumbSize: 640, width: w, height: w * 9 / 16)
              : Image.network(info.image!, width: w, height: w * 9 / 16, fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => SizedBox(width: w, height: 0));
        } else if (info.video) {
          img = Container(width: w, height: w * 9 / 16, color: Colors.black12);
        }
        return GestureDetector(
          onTap: () => openUrl(context, Uri.parse(info.url)),
          child: Container(
            width: w,
            margin: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(color: fg.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12)),
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (img != null)
                Stack(alignment: Alignment.center, children: [
                  img,
                  if (info.video)
                    Container(
                      width: 52,
                      height: 52,
                      decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                      child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 36),
                    ),
                ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (info.title != null)
                    Text(info.title!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 14)),
                  if (info.site != null)
                    Text(info.site!, style: TextStyle(color: fg.withValues(alpha: 0.7), fontSize: 12)),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }
}
