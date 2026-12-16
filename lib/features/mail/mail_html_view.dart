import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../contacts/reach.dart';
import 'mail_html.dart';

/// Une vraie page web n'existe que sur le téléphone (Android) et le PC (Windows).
bool get mailHtmlSupported =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.windows);

/// L'e-mail tel qu'il a été conçu (comme dans Gmail) : couleurs, logos, images, boutons, tableaux.
/// Sa hauteur suit le contenu, pour défiler avec le reste de la page. Liens : ouverts dans le navigateur
/// (« mailto: » : nouvel e-mail dans l'appli). Si l'affichage échoue, [onFailed] repasse en texte simple.
class MailHtmlView extends StatefulWidget {
  final String html;
  final void Function(String email)? onMailto;
  final VoidCallback? onFailed;
  const MailHtmlView({super.key, required this.html, this.onMailto, this.onFailed});
  @override
  State<MailHtmlView> createState() => _MailHtmlViewState();
}

class _MailHtmlViewState extends State<MailHtmlView> {
  InAppWebViewController? _web;
  double _height = 120;
  bool _shown = false;
  Timer? _giveUp;
  final _timers = <Timer>[];

  @override
  void initState() {
    super.initState();
    // page jamais prête (WebView absente ou cassée) : on n'attend pas, le texte simple prend le relais
    _giveUp = Timer(const Duration(seconds: 12), () {
      if (!_shown) widget.onFailed?.call();
    });
  }

  @override
  void dispose() {
    _giveUp?.cancel();
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  Future<void> _measure() async {
    try {
      final h = await _web?.evaluateJavascript(source: mailFitScript);
      final v = h is num ? h.toDouble() : double.tryParse('$h');
      if (v != null && v > 0 && mounted) {
        setState(() {
          _shown = true;
          if ((v - _height).abs() > 2) _height = v + 4;
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: _shown ? 1 : 0.01,
      duration: const Duration(milliseconds: 150),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: _height,
          child: InAppWebView(
            initialData: InAppWebViewInitialData(data: widget.html, mimeType: 'text/html', encoding: 'utf-8', baseUrl: WebUri('about:blank')),
            initialSettings: InAppWebViewSettings(
              javaScriptEnabled: true, // seulement pour notre mesure : les scripts de l'e-mail sont retirés
              useShouldOverrideUrlLoading: true,
              supportZoom: false,
              builtInZoomControls: false,
              disableVerticalScroll: true,
              disableHorizontalScroll: true,
              verticalScrollBarEnabled: false,
              horizontalScrollBarEnabled: false,
              transparentBackground: false,
              mediaPlaybackRequiresUserGesture: true,
              allowFileAccess: false,
              allowContentAccess: false,
              geolocationEnabled: false,
              thirdPartyCookiesEnabled: false,
              mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW, // vieux logos en http://
            ),
            onWebViewCreated: (c) => _web = c,
            onLoadStop: (c, _) {
              _measure();
              // images qui arrivent après coup : on remesure un peu plus tard
              for (final ms in const [400, 1200, 3000, 6000]) {
                _timers.add(Timer(Duration(milliseconds: ms), _measure));
              }
            },
            onReceivedError: (c, req, err) {
              if (req.isForMainFrame ?? false) widget.onFailed?.call();
            },
            shouldOverrideUrlLoading: (c, action) async {
              final uri = action.request.url;
              final s = uri?.scheme.toLowerCase() ?? '';
              if (uri == null || s.isEmpty || s == 'about' || s == 'data') return NavigationActionPolicy.ALLOW;
              if (s == 'mailto') {
                final to = Uri.decodeComponent(uri.toString().substring(7).split('?').first);
                widget.onMailto?.call(to);
              } else if (s == 'http' || s == 'https' || s == 'tel' || s == 'sms') {
                if (context.mounted) unawaited(openUrl(context, Uri.parse(uri.toString())));
              }
              return NavigationActionPolicy.CANCEL;
            },
          ),
        ),
      ),
    );
  }
}
