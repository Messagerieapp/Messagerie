import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../onboarding/join_page.dart';
import 'recovery.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _server = TextEditingController(text: kDefaultHomeserver);
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  String? _error;
  bool _showServer = kDefaultHomeserver.isEmpty;

  @override
  void initState() {
    super.initState();
    // le dernier serveur utilisé est retenu sur l'appareil (jamais écrit dans le code)
    SharedPreferences.getInstance().then((p) {
      // l'identifiant du dernier compte est prérempli (jamais le mot de passe)
      final last = p.getString('lastUser');
      if (last != null && last.isNotEmpty && _user.text.isEmpty && mounted) {
        _user.text = last;
        _pass.clear();
      }
      final hs = p.getString('hs');
      if (hs != null && hs.isNotEmpty && mounted) {
        setState(() {
          _server.text = hs;
          _showServer = false;
        });
      }
    });
  }

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await store.login(_server.text, _user.text, _pass.text);
    } catch (e) {
      final s = e.toString();
      if (mounted) setState(() => _error = s.contains('M_FORBIDDEN') || s.contains('Invalid')
          ? 'Identifiant ou mot de passe incorrect. Oublié ? Demande un nouveau mot de passe à la personne qui t\'a invité(e).'
          : 'Connexion impossible. Vérifie ta connexion Internet.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: AutofillGroup(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const NetworkDotsLogo(),
                const SizedBox(height: 20),
                Text('Messagerie',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('Tous tes messages au même endroit',
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 32),
                TextField(
                  controller: _user,
                  autofillHints: const [AutofillHints.username],
                  textInputAction: TextInputAction.next,
                  // Entrée (PC) ou « Suivant » (téléphone) : passe au mot de passe
                  onSubmitted: (_) => FocusScope.of(context).nextFocus(),
                  decoration: const InputDecoration(
                      labelText: 'Identifiant', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder()),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _pass,
                  obscureText: _hide,
                  autofillHints: const [AutofillHints.password],
                  decoration: InputDecoration(
                    labelText: 'Mot de passe',
                    prefixIcon: const Icon(Icons.lock_outline),
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      onPressed: () => setState(() => _hide = !_hide),
                    ),
                  ),
                  textInputAction: TextInputAction.go,
                  onSubmitted: (_) => _busy ? null : _login(),
                ),
                if (_showServer) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _server,
                    decoration: const InputDecoration(
                        labelText: 'Adresse du serveur', hintText: 'https://…', prefixIcon: Icon(Icons.dns_outlined), border: OutlineInputBorder()),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy ? null : _login,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: _busy
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Se connecter'),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    final hs = _server.text.trim();
                    if (hs.isEmpty) {
                      if (mounted) setState(() => _showServer = true);
                      return;
                    }
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ForgotPasswordPage(homeserver: hs)));
                  },
                  child: const Text('Mot de passe oublié ?'),
                ),
                const SizedBox(height: 28),
                const Divider(),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const JoinPage())),
                  icon: const Icon(Icons.qr_code_2),
                  label: const Padding(padding: EdgeInsets.all(10), child: Text('J\'ai une invitation')),
                ),
                const SizedBox(height: 4),
                Text('Pas besoin de créer de compte : scanne simplement l\'invitation.',
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                if (!_showServer)
                  TextButton(
                      onPressed: () => setState(() => _showServer = true), child: const Text('Changer de serveur')),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
