import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../auth/recovery.dart';
import '../../core/store.dart' show kDefaultHomeserver;
import '../../core/matrix_api.dart';
import '../networks/networks_page.dart';
import 'invite.dart';

/// « J'ai une invitation » : scanner le QR code (ou taper le code), choisir un prénom
/// et un mot de passe. Aucun e-mail, aucun numéro, aucun compte Google.
class JoinPage extends StatefulWidget {
  const JoinPage({super.key});
  @override
  State<JoinPage> createState() => _JoinPageState();
}

class _JoinPageState extends State<JoinPage> {
  Invite? _invite;
  final _code = TextEditingController();
  final _server = TextEditingController(text: kDefaultHomeserver);

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      final hs = p.getString('hs');
      if (_server.text.isEmpty && hs != null && mounted) setState(() => _server.text = hs);
    });
    // moins de clics : l'appareil photo s'ouvre tout de suite (retour = taper le code)
    if (_canScan) WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }
  final _name = TextEditingController();
  final _pass = TextEditingController();
  final _email = TextEditingController();
  bool _hide = true;
  bool _busy = false;
  String? _error;

  bool get _canScan => !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> _scan() async {
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const _ScanPage()));
    if (raw == null) return;
    final inv = Invite.parse(raw, defaultHomeserver: kDefaultHomeserver);
    if (mounted) setState(() {
      _invite = inv;
      _error = inv == null ? 'Ce QR code n\'est pas une invitation Messagerie.' : null;
    });
  }

  void _useCode() {
    final inv = Invite.parse(_code.text, defaultHomeserver: _server.text.trim());
    if (mounted) setState(() {
      _invite = inv;
      _error = inv == null
          ? 'Code incomplet : il fait 8 caractères.'
          : (inv.homeserver.isEmpty ? 'Ajoute l\'adresse du serveur (elle est écrite sous le QR code).' : null);
      if (inv != null && inv.homeserver.isEmpty) _invite = null;
    });
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    var user = usernameFromName(name);
    if (user.isEmpty) return setState(() => _error = 'Écris ton prénom');
    if (_pass.text.length < 8) return setState(() => _error = 'Mot de passe trop court (8 caractères minimum)');
    final mail = _email.text.trim();
    if (mail.isNotEmpty && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(mail)) {
      return setState(() => _error = 'Cette adresse e-mail n\'a pas l\'air complète.');
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final inv = _invite!;
      // « lea » déjà pris ? on essaie « lea2 », « lea3 »…
      final probe = MatrixApiProbe(inv.homeserver);
      for (var i = 2; i < 20 && !await probe.available(user); i++) {
        user = '${usernameFromName(name)}$i';
      }
      await store.registerWithInvite(inv.homeserver, user, _pass.text, inv.token);
      try {
        await store.api!.setDisplayName(name);
      } catch (_) {}
      if (inv.gifKey != null) {
        store.settings.gifApiKey = inv.gifKey;
        try {
          await store.saveSettings();
        } catch (_) {}
      }
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      // juste après : connecter ses messageries
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NetworksPage(firstRun: true)));
      // l'e-mail de secours est relié juste après (lien à ouvrir) : un souci d'e-mail ne bloque jamais l'inscription
      final email = _email.text.trim();
      if (email.contains('@')) {
        Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => RecoveryEmailPage(prefill: email, knownPassword: _pass.text, onboarding: true)));
      }
    } catch (e) {
      final s = e.toString();
      if (mounted) setState(() => _error = s.contains('M_FORBIDDEN') || s.contains('token') || s.contains('401')
          ? 'Cette invitation a déjà servi ou a expiré. Demande une nouvelle invitation.'
          : 'Création impossible. Vérifie ta connexion Internet.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final inv = _invite;
    final user = usernameFromName(_name.text);
    return Scaffold(
      appBar: AppBar(title: const Text('J\'ai une invitation')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: ListView(padding: const EdgeInsets.all(24), children: [
            if (inv == null) ...[
              const Text('La personne qui t\'invite te montre un QR code sur son téléphone.',
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 16)),
              const SizedBox(height: 20),
              if (_canScan)
                FilledButton.icon(
                  onPressed: _scan,
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Padding(padding: EdgeInsets.all(12), child: Text('Scanner le QR code')),
                ),
              const SizedBox(height: 24),
              Text(_canScan ? 'Ou tape le code d\'invitation :' : 'Tape le code d\'invitation :'),
              const SizedBox(height: 8),
              TextField(
                controller: _code,
                textCapitalization: TextCapitalization.none,
                autocorrect: false,
                style: const TextStyle(fontSize: 20, letterSpacing: 3),
                decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'ex. Ab3dE9xY'),
                onSubmitted: (_) => _useCode(),
              ),
              if (kDefaultHomeserver.isEmpty) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _server,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                      labelText: 'Adresse du serveur', hintText: 'https://…', border: OutlineInputBorder(), isDense: true),
                ),
              ],
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _useCode, child: const Text('Continuer')),
            ] else ...[
              const Icon(Icons.verified_rounded, color: Colors.green, size: 48),
              const SizedBox(height: 8),
              const Text('Invitation valide !', textAlign: TextAlign.center, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 24),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Ton prénom', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder()),
              ),
              if (user.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4, left: 4),
                  child: Text('Ton identifiant sera « $user »', style: Theme.of(context).textTheme.bodySmall),
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _pass,
                obscureText: _hide,
                autofillHints: const [AutofillHints.newPassword],
                decoration: InputDecoration(
                  labelText: 'Choisis un mot de passe',
                  prefixIcon: const Icon(Icons.lock_outline),
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    onPressed: () => setState(() => _hide = !_hide),
                  ),
                ),
                onSubmitted: (_) => _create(),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [AutofillHints.email],
                decoration: const InputDecoration(
                    labelText: 'Ton e-mail (pour un mot de passe oublié)',
                    prefixIcon: Icon(Icons.mail_outline),
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 6),
              Text('Mot de passe oublié un jour ? Un lien sera envoyé à cette adresse.',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _busy ? null : _create,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: _busy
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Text('Créer mon accès'),
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ],
          ]),
        ),
      ),
    );
  }
}

class _ScanPage extends StatefulWidget {
  const _ScanPage();
  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<_ScanPage> {
  bool _done = false;
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Scanner l\'invitation')),
      body: Stack(children: [
        MobileScanner(
          onDetect: (capture) {
            final v = capture.barcodes.firstOrNull?.rawValue;
            if (v == null || _done) return;
            _done = true;
            Navigator.pop(context, v);
          },
          errorBuilder: (context, error) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Autorise l\'appareil photo pour scanner le QR code.\n(${error.errorCode.name})',
                  textAlign: TextAlign.center),
            ),
          ),
        ),
        Center(
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3), borderRadius: BorderRadius.circular(24)),
          ),
        ),
      ]),
    );
  }
}

/// Vérifie si un identifiant est libre, avant d'avoir un compte.
class MatrixApiProbe {
  final String hs;
  MatrixApiProbe(this.hs);
  Future<bool> available(String user) async {
    try {
      return await MatrixApi(MatrixApi.normalizeHomeserver(hs)).usernameAvailable(user);
    } catch (_) {
      return true; // en cas de doute, on tente l'inscription
    }
  }
}
