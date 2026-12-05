import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/app.dart';
import '../../core/matrix_api.dart';
import '../../core/models.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';
import '../snapchat/snap.dart';
import '../sms/google_messages.dart';
import '../mail/mail_page.dart';
import 'cookie_login.dart';

/// Une passerelle de ton serveur (WhatsApp, Messenger…).
class BridgeDef {
  final String id; // nom dans l'adresse /_bridge/<id>/
  final Network network;
  final String label;
  final bool extra;
  const BridgeDef(this.id, this.network, this.label, {this.extra = false});
}

const bridges = [
  BridgeDef('whatsapp', Network.whatsapp, 'WhatsApp'),
  BridgeDef('meta', Network.messenger, 'Messenger'),
  BridgeDef('instagram', Network.instagram, 'Instagram'),
  BridgeDef('gmessages', Network.sms, 'SMS (Google Messages)'),
  // Réseaux supplémentaires : affichés seulement si la passerelle est installée sur le serveur.
  BridgeDef('telegram', Network.telegram, 'Telegram', extra: true),
  BridgeDef('signal', Network.signal, 'Signal', extra: true),
  BridgeDef('discord', Network.discord, 'Discord', extra: true),
  BridgeDef('slack', Network.slack, 'Slack', extra: true),
  BridgeDef('twitter', Network.twitter, 'X (Twitter)', extra: true),
  BridgeDef('bluesky', Network.bluesky, 'Bluesky', extra: true),
  BridgeDef('linkedin', Network.linkedin, 'LinkedIn', extra: true),
];

/// « Mes réseaux » : voir ce qui est connecté et connecter un réseau en quelques touches.
class NetworksPage extends StatefulWidget {
  final bool firstRun;
  const NetworksPage({super.key, this.firstRun = false});
  @override
  State<NetworksPage> createState() => _NetworksPageState();
}

class _NetworksPageState extends State<NetworksPage> with WidgetsBindingObserver {
  final Map<String, List<Map<String, dynamic>>?> _logins = {};
  final Map<String, bool> _unavailable = {};
  final Map<String, String> _why = {}; // code d'erreur, pour le diagnostic
  bool? _snapOn;
  bool _mail = false; // onglet : messageries ou e-mails
  bool _snapAsked = false; // parti dans les réglages Android

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    _snapCheck();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // retour des réglages Android : on revérifie l'accès aux notifications
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _snapCheck();
  }

  Future<void> _snapCheck() async {
    if (!SnapBridge.available) return;
    final on = await SnapBridge.enabled();
    if (on) SnapBridge.drain();
    if (mounted) setState(() => _snapOn = on);
    // revenu des réglages sans que ça marche : c'est le blocage « paramètres restreints »
    if (!on && _snapAsked && mounted) {
      _snapAsked = false;
      _snapRestrictedGuide();
    }
  }

  /// Android bloque l'accès pour les applis installées hors Play Store : on guide pas à pas.
  Future<void> _snapRestrictedGuide() async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Une étape de plus'),
        content: const Text(
            'Android bloque cet accès pour les applis qui ne viennent pas du Play Store. Pour le débloquer :\n\n'
            '1. Touche « Ouvrir » : la page de Messagerie s\'affiche.\n'
            '2. Touche les 3 points ⋮ en haut à droite.\n'
            '3. Touche « Autoriser les paramètres restreints » et confirme.\n'
            '4. Reviens ici et touche « Activer » sur Snapchat ou TikTok.\n\n'
            'Si tu ne vois pas les 3 points, essaie d\'abord une fois d\'activer : Android ne les montre qu\'après un refus.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Plus tard')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ouvrir')),
        ],
      ),
    );
    if (go == true) SnapBridge.openAppDetails();
  }

  Future<void> _snapSetup(Network net) async {
    final name = net.label;
    if (_snapOn == true) {
      // déjà actif : un rappel de ce qui marche, et un accès direct à l'appli
      final open = await confirm(
          context,
          name,
          'Actif sur ce téléphone, sans aucune connexion à ton compte $name (aucun risque de blocage) :\n\n'
              '• les messages reçus arrivent ici, et sur le PC ;\n'
              '• tu réponds d\'ici, même depuis le PC : ton téléphone l\'envoie ;\n'
              '• pas d\'historique, ni photos ni vidéos.\n\n'
              'Astuce : dans $name, laisse les notifications de messages activées, avec l\'aperçu du texte.',
          ok: 'Ouvrir $name');
      if (open) SnapBridge.openApp(net);
      return;
    }
    final ok = await confirm(
        context,
        name,
        '$name ne permet aucune connexion directe. L\'appli lit donc les notifications $name de ce téléphone, '
            'sans jamais se connecter à ton compte (aucun risque de blocage) :\n\n'
            '• les messages texte reçus arrivent ici (aussi sur le PC), sur la fiche de la personne ;\n'
            '• tu réponds d\'ici, même depuis le PC : ton téléphone l\'envoie ;\n'
            '• pas d\'historique, ni photos ni vidéos.\n\n'
            'Sur l\'écran suivant, active « Messagerie ».',
        ok: 'Autoriser');
    if (!ok) return;
    if (await SnapBridge.restricted()) {
      _snapRestrictedGuide();
      return;
    }
    _snapAsked = true;
    SnapBridge.openSettings();
  }

  final Map<Network, bool> _installed = {};

  Widget _snapTile(Network net) {
    final on = _snapOn == true;
    if (!_installed.containsKey(net)) {
      _installed[net] = true; // en attendant la réponse
      SnapBridge.installed(net).then((v) {
        if (mounted && v != _installed[net]) setState(() => _installed[net] = v);
      });
    }
    final installed = _installed[net] ?? true;
    return ListTile(
      leading: CircleAvatar(backgroundColor: net.color, child: Icon(net.icon, color: Colors.white)),
      title: Text(net.label),
      subtitle: Text(_snapOn == null
          ? 'Vérification…'
          : on
              ? (installed ? 'Actif · messages via les notifications' : 'Prêt · ${net.label} n\'est pas installé sur ce téléphone')
              : 'Pas activé'),
      trailing: _snapOn == null
          ? null
          : on
              ? const Icon(Icons.check_circle, color: Colors.green)
              : FilledButton(onPressed: () => _snapSetup(net), child: const Text('Activer')),
      onTap: _snapOn == null ? null : () => _snapSetup(net),
    );
  }

  Future<void> _refresh() async {
    await Future.wait(bridges.map((b) async {
      try {
        final r = await store.api!.bridge(b.id, 'GET', '/v3/whoami');
        _logins[b.id] = List<Map<String, dynamic>>.from(r['logins'] ?? const []);
        _unavailable[b.id] = false;
      } catch (e) {
        _logins[b.id] = const [];
        _unavailable[b.id] = true;
        _why[b.id] = e is MatrixException ? '${e.status} ${e.errcode}'.trim() : (e is TimeoutException ? 'délai' : 'réseau');
      }
      if (mounted) setState(() {});
    }));
  }

  Future<void> _connect(BridgeDef b) async {
    // SMS : Google Messages doit être installé et par défaut (ex. téléphone Samsung avec Samsung Messages)
    if (b.id == 'gmessages' && !(_logins[b.id]?.isNotEmpty ?? false)) {
      if (!await googleMessagesGuide(context) || !mounted) return;
    }
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ConnectFlowPage(bridge: b)));
    if (ok == true && mounted) toast(context, '${b.label} connecté ! Tes conversations arrivent.');
    _refresh();
  }

  Future<void> _disconnect(BridgeDef b, Map<String, dynamic> login) async {
    final ok = await confirm(context, 'Déconnecter ${b.label} ?',
        'Tu ne recevras plus tes messages ${b.label} ici. Tes anciennes conversations restent.', ok: 'Déconnecter');
    if (!ok) return;
    try {
      await store.api!.bridge(b.id, 'POST', '/v3/logout/${Uri.encodeComponent(login['id'].toString())}');
    } catch (_) {
      if (mounted) toast(context, 'Déconnexion impossible');
    }
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.firstRun ? 'Bienvenue !' : 'Mes réseaux'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('Messages'), icon: Icon(Icons.chat_bubble_outline)),
                  ButtonSegment(value: true, label: Text('E-mails'), icon: Icon(Icons.mail_outline)),
                ],
                selected: {_mail},
                onSelectionChanged: (v) => setState(() => _mail = v.first),
              ),
            ),
          ),
        ),
      ),
      body: _mail ? const MailAccountsPage(embedded: true) : ListView(padding: const EdgeInsets.symmetric(vertical: 8), children: [
        if (widget.firstRun)
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Text('Connecte les messageries que tu utilises. Tu pourras en ajouter d\'autres plus tard dans Réglages → Mes réseaux.',
                style: TextStyle(fontSize: 16)),
          ),
        for (final b in bridges)
          if (!b.extra || _unavailable[b.id] == false) _tile(b),
        if (SnapBridge.available) _snapTile(Network.snapchat),
        if (SnapBridge.available) _snapTile(Network.tiktok),
        if (widget.firstRun)
          Padding(
            padding: const EdgeInsets.all(20),
            child: FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Terminé')),
          ),
      ]),
    );
  }

  Widget _tile(BridgeDef b) {
    final logins = _logins[b.id];
    final unavailable = _unavailable[b.id] == true;
    final connected = logins != null && logins.isNotEmpty;
    bool loginOk(Map l) {
      final st = (l['state'] as Map?)?['state_event']?.toString() ?? '';
      return st.isEmpty || st == 'CONNECTED' || st == 'CONNECTING' || st == 'BACKFILLING';
    }
    // compte présent mais déconnecté (ex. SMS après un redémarrage) : bouton bien visible
    final broken = connected && !logins.any(loginOk);
    String subtitle;
    if (logins == null) {
      subtitle = 'Vérification…';
    } else if (unavailable) {
      subtitle = 'Pas disponible sur ce serveur pour l\'instant${_why[b.id] == null ? '' : ' (${_why[b.id]})'}';
    } else if (connected) {
      subtitle = logins
          .map((l) {
            final st = (l['state'] as Map?)?['state_event']?.toString() ?? '';
            final ok = st.isEmpty || st == 'CONNECTED' || st == 'CONNECTING' || st == 'BACKFILLING';
            return '${l['name'] ?? 'Connecté'}${ok ? '' : ' · à reconnecter'}';
          })
          .join(', ');
    } else {
      subtitle = 'Pas connecté';
    }
    return ListTile(
      leading: CircleAvatar(backgroundColor: b.network.color, child: Icon(b.network.icon, color: Colors.white)),
      title: Text(b.label),
      subtitle: Text(subtitle),
      trailing: logins == null || unavailable
          ? null
          : broken
              ? FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: Colors.orange),
                  onPressed: () => _connect(b),
                  child: const Text('Reconnecter'))
              : connected
              ? PopupMenuButton<String>(
                  icon: const Icon(Icons.check_circle, color: Colors.green),
                  onSelected: (v) => v == 'add' ? _connect(b) : _disconnect(b, logins.first),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'add', child: Text('Reconnecter / ajouter un compte')),
                    PopupMenuItem(value: 'out', child: Text('Déconnecter')),
                  ],
                )
              : FilledButton(onPressed: () => _connect(b), child: const Text('Connecter')),
      onTap: logins == null || unavailable ? null : () => _connect(b),
    );
  }
}

/// Déroulé d'une connexion, piloté par la passerelle : formulaire, QR code, code à taper, ou page web.
class ConnectFlowPage extends StatefulWidget {
  final BridgeDef bridge;
  const ConnectFlowPage({super.key, required this.bridge});

  /// Erreur de la passerelle traduite (testée à part).
  static String? bridgeErrorText(String? stepId, String instructions) => _ConnectFlowPageState.bridgeErrorText(stepId, instructions);
  @override
  State<ConnectFlowPage> createState() => _ConnectFlowPageState();
}

class _ConnectFlowPageState extends State<ConnectFlowPage> {
  List<Map<String, dynamic>>? _flows;
  Map<String, dynamic>? _step;
  String? _error;
  bool _busy = false;
  final Map<String, TextEditingController> _inputs = {};
  bool _cancelled = false;
  bool _chooseManually = false;
  final Map<String, String> _fieldErrors = {}; // champ vide ou code mal tapé : affiché sous le champ, jamais un tap muet

  BridgeDef get b => widget.bridge;
  bool get _isPhone => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  void initState() {
    super.initState();
    _loadFlows();
  }

  @override
  void dispose() {
    _cancelled = true;
    for (final c in _inputs.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadFlows() async {
    try {
      final r = await store.api!.bridge(b.id, 'GET', '/v3/login/flows');
      final flows = List<Map<String, dynamic>>.from(r['flows'] ?? const []);
      flows.sort((x, y) => _score(y['id']).compareTo(_score(x['id'])));
      if (mounted) setState(() => _flows = flows);
      // moins de clics : on lance directement la méthode la plus simple (« Autre méthode » reste possible)
      if (flows.isNotEmpty && !_chooseManually) _start(flows.first);
    } catch (e) {
      if (mounted) setState(() => _error = 'Impossible de joindre ${b.label} sur ton serveur.');
    }
  }

  /// Le mode le plus simple d'abord, selon l'appareil.
  int _score(Object? id) {
    final s = id.toString();
    if (b.id == 'whatsapp') return s == (_isPhone ? 'phone' : 'qr') ? 2 : 1;
    if (b.id == 'gmessages') return s == 'google' ? 2 : 1; // le QR se scanne avec le téléphone : impossible sur lui-même
    if (b.id == 'meta') return s == 'messenger' ? 3 : (s.contains('facebook') ? 2 : 1);
    if (b.id == 'instagram') return s == 'instagram' ? 2 : 1;
    return 0;
  }

  String _flowLabel(Map<String, dynamic> f) {
    final id = f['id'].toString();
    return switch (id) {
      'phone' => 'Avec mon numéro de téléphone (recommandé sur ce téléphone)',
      'qr' => b.id == 'gmessages' ? 'En scannant un QR code avec Messages' : 'En scannant un QR code',
      'google' => 'Avec mon compte Google (recommandé)',
      'messenger' => 'Avec mon compte Messenger',
      'facebook' || 'facebook-native' => 'Avec mon compte Facebook',
      'instagram' => 'Avec mon compte Instagram',
      'token' || 'auth-token' when b.id == 'slack' => 'Avec mon compte Slack',
      'cookies' when b.id == 'twitter' => 'Avec mon compte X',
      'cookies' when b.id == 'linkedin' => 'Avec mon compte LinkedIn',
      'password' when b.id == 'bluesky' => 'Avec mon compte Bluesky',
      _ => f['name']?.toString() ?? id,
    };
  }

  Future<void> _start(Map<String, dynamic> flow) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await store.api!.bridge(b.id, 'POST', '/v3/login/start/${Uri.encodeComponent(flow['id'].toString())}');
      _handle(r);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _submit(String type, Map<String, dynamic> body, {Duration timeout = const Duration(seconds: 40)}) async {
    final s = _step!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await store.api!.bridge(
          b.id, 'POST', '/v3/login/step/${Uri.encodeComponent(s['login_id'])}/${Uri.encodeComponent(s['step_id'])}/$type',
          body: body, timeout: timeout);
      if (_cancelled) return;
      // l'utilisateur a choisi une autre méthode entre-temps : on ignore, sauf si c'est connecté
      if (r['type'] != 'complete' && _step?['step_id'] != s['step_id']) return;
      _handle(r);
    } catch (e) {
      if (!_cancelled && _step?['step_id'] == s['step_id']) _fail(e);
    }
  }

  void _fail(Object e) {
    final s = e.toString();
    if (mounted) setState(() {
      _busy = false;
      _error = s.contains('Timeout') || s.contains('timed out')
          ? 'Trop long : recommence.'
          : 'La connexion a échoué. Réessaie.\n(${s.length > 160 ? s.substring(0, 160) : s})';
    });
  }

  void _handle(Map<String, dynamic> r) {
    final type = r['type'];
    if (type == 'complete') {
      if (mounted) Navigator.pop(context, true);
      return;
    }
    if (mounted) setState(() {
      _step = r;
      _busy = false;
    });
    if (type == 'display_and_wait') {
      // on attend que l'utilisateur ait scanné / tapé le code : la passerelle répond quand c'est fait
      _submit('display_and_wait', const {}, timeout: const Duration(minutes: 3));
    } else if (type == 'cookies') {
      _openWeb();
    }
  }

  Future<void> _openWeb() async {
    final params = Map<String, dynamic>.from(_step!['cookies'] as Map);
    if (!CookieLoginPage.supported) {
      setState(() => _error = 'Cette connexion se fait depuis le téléphone ou le PC (pas depuis le navigateur).');
      return;
    }
    final values = await Navigator.of(context).push<Map<String, String>>(MaterialPageRoute(
      builder: (_) => CookieLoginPage(title: b.label, params: params),
    ));
    if (values == null) {
      if (mounted) Navigator.pop(context, false);
      return;
    }
    _submit('cookies', values);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Connecter ${b.label}')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: ListView(padding: const EdgeInsets.all(24), children: [
            CircleAvatar(
                radius: 32, backgroundColor: b.network.color, child: Icon(b.network.icon, color: Colors.white, size: 32)),
            const SizedBox(height: 20),
            ..._body(),
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              const SizedBox(height: 8),
              OutlinedButton(
                  onPressed: () {
                    if (mounted) setState(() {
                      _step = null;
                      _error = null;
                      _chooseManually = true;
                    });
                    _loadFlows();
                  },
                  child: const Text('Recommencer')),
            ],
          ]),
        ),
      ),
    );
  }

  List<Widget> _body() {
    final s = _step;
    if (s == null) {
      final flows = _flows;
      if (flows == null || _busy) return [const Center(child: CircularProgressIndicator())];
      return [
        const Text('Comment veux-tu te connecter ?', textAlign: TextAlign.center, style: TextStyle(fontSize: 17)),
        const SizedBox(height: 12),
        for (final (i, f) in flows.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: i == 0
                ? FilledButton(onPressed: () => _start(f), child: Padding(padding: const EdgeInsets.all(10), child: Text(_flowLabel(f))))
                : OutlinedButton(onPressed: () => _start(f), child: Padding(padding: const EdgeInsets.all(10), child: Text(_flowLabel(f)))),
          ),
      ];
    }
    final instructions = (s['instructions'] as String?) ?? '';
    final help = _help(s);
    final out = <Widget>[
      if (_bridgeError(s) case final err?)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(err,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.error)),
        ),
      if (help != null) Text(help, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
      if (help == null && instructions.isNotEmpty) Text(instructions, textAlign: TextAlign.center),
      const SizedBox(height: 16),
    ];
    if ((_flows?.length ?? 0) > 1) {
      out.insert(
          0,
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => setState(() {
                _step = null;
                _busy = false;
                _chooseManually = true;
              }),
              child: const Text('Autre méthode'),
            ),
          ));
    }
    switch (s['type']) {
      case 'user_input':
        final fields = List<Map<String, dynamic>>.from((s['user_input'] as Map)['fields'] ?? const []);
        final selects = fields.where((f) => f['type'] == 'select').toList();
        final texts = fields.where((f) => f['type'] != 'select').toList();
        for (final f in texts) {
          final id = f['id'].toString();
          final c = _inputs.putIfAbsent(id, () => TextEditingController());
          final pin = _digitsOnly(f);
          out.add(Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              controller: c,
              obscureText: f['type'] == 'password',
              keyboardType: f['type'] == 'phone_number' || pin != null ? (pin != null ? TextInputType.number : TextInputType.phone) : null,
              maxLength: pin,
              textInputAction: TextInputAction.go,
              onSubmitted: _busy || selects.isNotEmpty ? null : (_) => _sendInputs(fields),
              decoration: InputDecoration(
                labelText: f['type'] == 'phone_number'
                    ? 'Ton numéro (ex. +33 6 12 34 56 78)'
                    : s['step_id'] == 'fi.mau.meta.history_pin'
                        ? 'Code à 6 chiffres'
                        : (f['name'] ?? f['id']).toString(),
                helperText: f['type'] == 'phone_number'
                    ? null
                    : s['step_id'] == 'fi.mau.meta.history_pin'
                        ? 'Le code à 6 chiffres de ton stockage sécurisé Messenger'
                        : f['description']?.toString(),
                helperMaxLines: 3,
                errorText: _fieldErrors[id],
                border: const OutlineInputBorder(),
              ),
            ),
          ));
        }
        if (selects.isNotEmpty) {
          // Choix proposés par la passerelle : des boutons, le premier (ou « restore ») mis en avant.
          for (final f in selects) {
            final opts = _options(f);
            for (final o in opts) {
              final main = o.$1 == 'restore' || (!opts.any((x) => x.$1 == 'restore') && o == opts.first);
              final label = _optionLabel(o.$1, o.$2);
              void pick() {
                _inputs.putIfAbsent(f['id'].toString(), () => TextEditingController()).text = o.$1;
                if (selects.length == 1) _sendInputs(fields);
              }
              out.add(Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: main
                    ? FilledButton(onPressed: _busy ? null : pick, child: Padding(padding: const EdgeInsets.all(12), child: Text(label)))
                    : OutlinedButton(onPressed: _busy ? null : pick, child: Padding(padding: const EdgeInsets.all(12), child: Text(label))),
              ));
            }
          }
          if (_busy) out.add(const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator())));
          if (selects.length == 1) break;
        }
        out.add(FilledButton(
          onPressed: _busy ? null : () => _sendInputs(fields),
          child: Padding(
              padding: const EdgeInsets.all(12),
              child: _busy
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Continuer')),
        ));
        if (s['step_id'] == 'fi.mau.meta.history_pin') {
          out.add(Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton(
                onPressed: _busy ? null : () => _sendInputs(fields, skip: true),
                child: Text((pinAttemptsLeft((s['instructions'] as String?) ?? '') ?? 99) <= 2
                    ? 'Passer (ne pas risquer de bloquer ma sauvegarde)'
                    : 'Je n\'ai pas de code, passer')),
          ));
        }
      case 'display_and_wait':
        final d = Map<String, dynamic>.from(s['display_and_wait'] as Map);
        final data = d['data']?.toString() ?? '';
        if (d['type'] == 'qr') {
          out.add(Center(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
              child: QrImageView(data: data, size: 260, backgroundColor: Colors.white),
            ),
          ));
          // Signal (et autres) : sur le téléphone lui-même, impossible de scanner son propre écran → lien direct
          if (_isPhone && (data.startsWith('sgnl://') || data.startsWith('tg://'))) {
            out.add(Padding(
              padding: const EdgeInsets.only(top: 12),
              child: FilledButton.tonalIcon(
                onPressed: () => openUrl(context, Uri.parse(data)),
                icon: const Icon(Icons.open_in_new),
                label: Text('Ouvrir ${b.label} sur ce téléphone'),
              ),
            ));
          }
        } else if (d['type'] == 'code' || d['type'] == 'emoji') {
          out.add(SelectableText(data,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w800, letterSpacing: 4)));
        }
        out.add(const SizedBox(height: 20));
        out.add(const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          SizedBox(width: 10),
          Text('En attente…'),
        ]));
      case 'cookies':
        out.add(_busy
            ? const Center(child: CircularProgressIndicator())
            : FilledButton(onPressed: _openWeb, child: const Text('Ouvrir la page de connexion')));
    }
    return out;
  }

  /// Champ « chiffres seulement » (ex. code PIN ^[0-9]{6}$) : renvoie le nombre de chiffres attendu.
  static int? _digitsOnly(Map<String, dynamic> f) {
    final p = f['pattern']?.toString() ?? '';
    final m = RegExp(r'^\^?(?:\[0-9\]|\\d)\{(\d+)\}\$?$').firstMatch(p);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// Options d'un champ « select » : chaînes simples ou {value, label}.
  static List<(String, String)> _options(Map<String, dynamic> f) => [
        for (final o in (f['options'] as List?) ?? const [])
          if (o is Map)
            ((o['value'] ?? o['id'] ?? '').toString(), (o['label'] ?? o['name'] ?? o['value'] ?? '').toString())
          else
            (o.toString(), o.toString()),
      ];

  static String _optionLabel(String value, String label) => switch (value) {
        'restore' => 'Récupérer mon historique',
        'skip' => 'Passer',
        _ => label.isEmpty ? value : label,
      };

  void _sendInputs(List<Map<String, dynamic>> fields, {bool skip = false}) {
    final optional = _step?['step_id'] == 'fi.mau.meta.history_pin';
    final errors = <String, String>{};
    for (final f in fields) {
      if (skip) break;
      final id = f['id'].toString();
      final pin = _digitsOnly(f);
      final v = _inputs[id]?.text.trim() ?? '';
      if (v.isEmpty && !optional) {
        errors[id] = f['type'] == 'select' ? 'Choisis une option.' : 'À remplir.';
      } else if (pin != null && v.isNotEmpty && !RegExp('^[0-9]{$pin}\$').hasMatch(v)) {
        errors[id] = 'Il faut exactement $pin chiffres.';
      }
    }
    setState(() {
      _fieldErrors
        ..clear()
        ..addAll(errors);
    });
    if (errors.isNotEmpty) return;
    if (skip) {
      for (final f in fields) {
        _inputs[f['id'].toString()]?.clear();
      }
    }
    _submit('user_input', {
      for (final f in fields)
        f['id'].toString(): f['type'] == 'phone_number'
            ? (_inputs[f['id'].toString()]?.text ?? '').replaceAll(RegExp(r'[^0-9+]'), '').replaceFirst(RegExp(r'^0'), '+33')
            : (_inputs[f['id'].toString()]?.text ?? '').trim(),
    });
  }

  /// Essais restants annoncés par Messenger pour le code (null si inconnu).
  static int? pinAttemptsLeft(String instructions) {
    final m = RegExp(r'(\d+) attempts? remaining', caseSensitive: false).firstMatch(instructions);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// Erreur renvoyée par la passerelle sur une étape connue (même étape, texte d'erreur) : traduite, en rouge.
  /// Sans ça, notre texte fixe masquerait « code refusé » et l'utilisateur épuiserait ses essais.
  static String? bridgeErrorText(String? stepId, String instructions) {
    if (stepId != 'fi.mau.meta.history_pin' && stepId != 'fi.mau.meta.history_restore') return null;
    final first = instructions.trim().split('\n').first.trim();
    final lower = first.toLowerCase();
    final isError = lower.startsWith("couldn't") ||
        lower.startsWith('could not') ||
        lower.contains("hasn't confirmed") ||
        lower.contains('attempt') ||
        lower.contains('failed') ||
        lower.contains('error');
    if (!isError) return null;
    final n = pinAttemptsLeft(first);
    if (lower.contains('verify your pin') || n != null) {
      final base = n == null ? 'Code refusé par Messenger.' : 'Code refusé par Messenger : il reste $n essai${n > 1 ? 's' : ''}.';
      return n != null && n <= 2 ? '$base Si tu n\'es pas sûr du code, touche « Passer » pour ne pas bloquer ta sauvegarde.' : base;
    }
    if (lower.contains('restore encrypted history')) return 'Impossible de récupérer l\'historique, tu peux passer.';
    if (lower.contains('check your saved history')) return 'Impossible de vérifier l\'historique sauvegardé, tu peux passer.';
    if (lower.contains("hasn't confirmed")) return 'Messenger n\'a pas encore confirmé la récupération : réessaie dans un instant ou passe.';
    if (lower.contains('save history setup')) return 'Impossible d\'enregistrer ce choix, réessaie ou passe.';
    if (lower.contains('queue your saved history')) return 'Impossible de lancer la récupération de l\'historique, tu peux passer.';
    return first;
  }

  String? _bridgeError(Map<String, dynamic> s) => bridgeErrorText(s['step_id']?.toString(), (s['instructions'] as String?) ?? '');

  /// Des explications simples, en français, pour les étapes connues.
  String? _help(Map<String, dynamic> s) {
    final d = s['display_and_wait'] as Map?;
    if (b.id == 'whatsapp' && s['type'] == 'user_input') {
      return 'Écris le numéro de téléphone de ton compte WhatsApp.';
    }
    if (b.id == 'whatsapp' && d?['type'] == 'code') {
      return 'Dans WhatsApp : ⋮ → Appareils connectés → Connecter un appareil → « Lier avec le numéro de téléphone à la place », puis tape ce code :';
    }
    if (b.id == 'whatsapp' && d?['type'] == 'qr') {
      return 'Sur ton téléphone, dans WhatsApp : ⋮ → Appareils connectés → Connecter un appareil, puis scanne ce QR code.';
    }
    if (b.id == 'gmessages' && d?['type'] == 'qr') {
      return 'Sur ton téléphone, dans Messages : photo de profil → Messages pour le Web → Scanner le code QR.';
    }
    if (b.id == 'gmessages' && d?['type'] == 'emoji') {
      return 'Sur ton téléphone, touche cet emoji dans l\'appli Messages :';
    }
    if (b.id == 'signal' && d?['type'] == 'qr') {
      return _isPhone
          ? 'Touche « Ouvrir Signal sur ce téléphone » puis confirme. Si ça ne marche pas, ouvre Mes réseaux sur ton PC et scanne le QR code depuis Signal : Réglages → Appareils reliés → +.'
          : 'Sur ton téléphone, dans Signal : Réglages → Appareils reliés → +, puis scanne ce QR code.';
    }
    if (b.id == 'bluesky' && s['type'] == 'user_input') {
      return 'Ton identifiant Bluesky (ex. louis.bsky.social) et ton mot de passe.';
    }
    if (s['step_id'] == 'fi.mau.meta.history_restore') {
      return 'Récupérer tes anciens messages chiffrés Messenger ? Il faudra ton code de stockage sécurisé à 6 chiffres.';
    }
    if (s['step_id'] == 'fi.mau.meta.history_pin') {
      return 'Tape le code à 6 chiffres de ton stockage sécurisé Messenger (celui que Messenger te demande sur un nouvel appareil).';
    }
    if (s['type'] == 'cookies') {
      return 'Une page ${b.label} va s\'ouvrir : connecte-toi normalement. L\'appli récupère la connexion toute seule.';
    }
    return null;
  }
}
