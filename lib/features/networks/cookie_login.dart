import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Page web de connexion (Messenger, Instagram, Google) : on se connecte normalement,
/// et l'appli récupère toute seule les cookies dont la passerelle a besoin.
/// Plus besoin de F12 ni de copier des cookies à la main.
class CookieLoginPage extends StatefulWidget {
  final String title;
  final Map<String, dynamic> params; // url, user_agent, fields[{id, required, sources[{type, name, cookie_domain}]}]
  const CookieLoginPage({super.key, required this.title, required this.params});

  static bool get supported =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.windows);

  @override
  State<CookieLoginPage> createState() => _CookieLoginPageState();
}

class _CookieLoginPageState extends State<CookieLoginPage> {
  InAppWebViewController? _web;
  Timer? _poll;
  bool _done = false;
  bool _ready = false;

  String get _url => widget.params['url'].toString();
  List<Map<String, dynamic>> get _fields => List<Map<String, dynamic>>.from(widget.params['fields'] ?? const []);

  @override
  void initState() {
    super.initState();
    // la session web est gardée : déjà connecté une fois → c'est immédiat (bouton « Autre compte » pour changer)
    _ready = true;
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_done || _web == null) return;
    final values = <String, String>{};
    final cache = <String, List<Cookie>>{};
    // certaines passerelles (Slack…) fournissent un petit script qui lit les valeurs dans la page
    final special = <String, String>{};
    final js = widget.params['extract_js']?.toString();
    if (js != null && js.isNotEmpty) {
      try {
        final r = await _web!.callAsyncJavaScript(
            functionBody: 'const f = ($js); const r = (typeof f === "function") ? await f() : await f; '
                'return r ? JSON.stringify(r) : null;');
        final v = r?.value;
        if (v is String && v.isNotEmpty && v != 'null') {
          final m = jsonDecode(v);
          if (m is Map) m.forEach((k, x) => x == null ? null : special['$k'] = '$x');
        }
      } catch (_) {}
    }
    for (final f in _fields) {
      String? v;
      for (final src in List<Map<String, dynamic>>.from(f['sources'] ?? const [])) {
        final name = src['name']?.toString() ?? f['id'].toString();
        if (src['type'] == 'cookie') {
          var domain = (src['cookie_domain'] ?? Uri.parse(_url).host).toString();
          if (domain.startsWith('.')) domain = domain.substring(1);
          final cookies = cache[domain] ??= await CookieManager.instance().getCookies(url: WebUri('https://$domain/'));
          for (final c in cookies) {
            if (c.name == name && '${c.value}'.isNotEmpty) v = '${c.value}';
          }
        } else if (src['type'] == 'special') {
          v = special[name] ?? special[f['id'].toString()];
        } else if (src['type'] == 'local_storage') {
          final r = await _web!.evaluateJavascript(source: 'window.localStorage.getItem(${_js(name)})');
          if (r != null && '$r'.isNotEmpty && '$r' != 'null') v = '$r';
        }
        if (v != null) break;
      }
      v ??= special[f['id'].toString()];
      if (v != null) {
        values[f['id'].toString()] = v;
      } else if (f['required'] == true) {
        return; // pas encore connecté
      }
    }
    if (values.isEmpty) return;
    _done = true;
    _poll?.cancel();
    if (mounted) Navigator.pop(context, values);
  }

  String _js(String s) => "'${s.replaceAll(r'\', r'\\').replaceAll("'", r"\'")}'";

  @override
  Widget build(BuildContext context) {
    final ua = widget.params['user_agent']?.toString();
    return Scaffold(
      appBar: AppBar(
        title: Text('Connexion ${widget.title}'),
        actions: [
          TextButton(
            onPressed: () async {
              await CookieManager.instance().deleteAllCookies();
              await _web?.loadUrl(urlRequest: URLRequest(url: WebUri(_url)));
            },
            child: const Text('Autre compte'),
          ),
        ],
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(28),
          child: Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text('Connecte-toi (tes mots de passe enregistrés sont proposés) : la page se ferme toute seule.', style: TextStyle(fontSize: 13)),
          ),
        ),
      ),
      body: !_ready
          ? const Center(child: CircularProgressIndicator())
          : InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(_url)),
              initialSettings: InAppWebViewSettings(
                userAgent: (ua == null || ua.isEmpty) ? null : ua,
                javaScriptEnabled: true,
                domStorageEnabled: true,
                // le remplissage automatique d'Android (mots de passe enregistrés dans Google) marche dans cette page
                saveFormData: true,
                thirdPartyCookiesEnabled: true,
              ),
              onWebViewCreated: (c) {
                _web = c;
                _poll = Timer.periodic(const Duration(seconds: 2), (_) => _check());
              },
              onLoadStop: (c, u) => _check(),
            ),
    );
  }
}
