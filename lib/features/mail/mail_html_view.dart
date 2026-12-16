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

  /// Ajuste la largeur (e-mail trop large réduit à l'écran, comme Gmail) puis affiche la page.
  Future<void> _fit() async {
    try {
      await _web?.evaluateJavascript(source: mailFitScript);
    } catch (_) {}
    if (mounted && !_shown) setState(() => _shown = true);
  }

  @override
  Widget build(BuildContext context) {
    // la page de l'e-mail occupe toute la place et défile elle-même : pas de hauteur à deviner,
    // donc rien de coupé ni de page blanche, même pour une très longue lettre d'information
    return Stack(
      children: [
        Positioned.fill(
          child: AnimatedOpacity(
            opacity: _shown ? 1 : 0.01,
            duration: const Duration(milliseconds: 150),
            child: InAppWebView(
              initialData: InAppWebViewInitialData(
                data: widget.html,
                mimeType: 'text/html',
                encoding: 'utf-8',
                baseUrl: WebUri('about:blank'),
              ),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true, // seulement pour notre mise à la largeur : les scripts de l'e-mail sont retirés
                useShouldOverrideUrlLoading: true,
                supportZoom: true, // deux doigts pour agrandir, comme dans Gmail
                builtInZoomControls: true,
                displayZoomControls: false,
                verticalScrollBarEnabled: true,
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
                _fit();
                // images qui arrivent après coup (et élargissent parfois l'e-mail) : on réajuste un peu plus tard
                for (final ms in const [800, 3000]) {
                  _timers.add(Timer(Duration(milliseconds: ms), _fit));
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
        if (!_shown) const Center(child: CircularProgressIndicator()),
      ],
    );
  }
}
