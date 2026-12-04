import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../../core/matrix_api.dart';
import '../common/widgets.dart';

String _explain(Object e) {
  final s = '$e';
  if (s.contains('M_THREEPID_NOT_FOUND') || s.toLowerCase().contains('not found')) {
    return 'Aucun compte n\'est relié à cet e-mail.';
  }
  if (s.contains('M_THREEPID_IN_USE') || s.toLowerCase().contains('already in use')) {
    return 'Cet e-mail est déjà relié à un autre compte.';
  }
  if (s.contains('M_UNAUTHORIZED') || s.toLowerCase().contains('validated') || s.toLowerCase().contains('verified')) {
    return 'Le lien de l\'e-mail n\'a pas encore été ouvert. Ouvre-le, puis réessaie.';
  }
  if (s.contains('M_THREEPID_AUTH_FAILED') || s.contains('M_FORBIDDEN') || s.toLowerCase().contains('password')) {
    return 'Mot de passe incorrect.';
  }
  if (s.toLowerCase().contains('email') && s.toLowerCase().contains('disabled')) {
    return 'L\'envoi d\'e-mails n\'est pas encore prêt sur le serveur. Réessaie plus tard.';
  }
  return 'Ça n\'a pas marché ($s).';
}

/// Mon e-mail de secours : sert à récupérer le mot de passe en cas d'oubli.
class RecoveryEmailPage extends StatefulWidget {
  final String? prefill;
  final String? knownPassword; // juste après l'inscription : pas besoin de le redemander
  final bool onboarding;
  const RecoveryEmailPage({super.key, this.prefill, this.knownPassword, this.onboarding = false});
  @override
  State<RecoveryEmailPage> createState() => _RecoveryEmailPageState();
}

class _RecoveryEmailPageState extends State<RecoveryEmailPage> {
  late final _email = TextEditingController(text: widget.prefill ?? '');
  final _pass = TextEditingController();
  List<String>? _mine;
  String? _sid;
  String _secret = MatrixApi.clientSecret();
  int _attempt = 1;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
    // juste après l'inscription : on envoie le lien tout de suite
    if (widget.onboarding && (widget.prefill ?? '').contains('@')) WidgetsBinding.instance.addPostFrameCallback((_) => _send());
  }

  Future<void> _reload() async {
    try {
      final m = await store.api!.myEmails();
      if (mounted) setState(() => _mine = m);
    } catch (_) {
      if (mounted) setState(() => _mine = const []);
    }
  }

  Future<void> _send() async {
    final email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) return setState(() => _error = 'Cette adresse e-mail n\'a pas l\'air complète.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _sid = await store.api!.requestEmailLink('add', email, _secret, attempt: _attempt++);
    } catch (e) {
      _sid = null;
      _error = _explain(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _confirm() async {
    final pass = widget.knownPassword ?? _pass.text;
    if (pass.isEmpty) return setState(() => _error = 'Tape ton mot de passe Messagerie pour confirmer.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await store.api!.addEmail(_sid!, _secret, pass);
      if (!mounted) return;
      toast(context, 'E-mail de secours enregistré');
      if (widget.onboarding) {
        Navigator.pop(context);
        return;
      }
      if (mounted) setState(() {
        _sid = null;
        _secret = MatrixApi.clientSecret();
        _attempt = 1;
        _email.clear();
      });
      _reload();
    } catch (e) {
      if (mounted) setState(() => _error = _explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    return Scaffold(
      appBar: AppBar(title: const Text('E-mail de secours'), automaticallyImplyLeading: !widget.onboarding),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Si tu oublies ton mot de passe, un lien t\'est envoyé à cette adresse pour en choisir un nouveau.',
            style: TextStyle(fontSize: 15)),
        const SizedBox(height: 16),
        if (_mine != null && _mine!.isNotEmpty) ...[
          for (final m in _mine!)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.verified_outlined, color: Colors.green),
              title: Text(m),
              trailing: widget.onboarding
                  ? null
                  : TextButton(
                      onPressed: () async {
                        final ok = await confirm(context, 'Retirer $m ?', 'Tu ne pourras plus récupérer ton mot de passe avec cette adresse.',
                            ok: 'Retirer', danger: true);
                        if (!ok) return;
                        try {
                          await store.api!.removeEmail(m);
                        } catch (_) {}
                        _reload();
                      },
                      child: const Text('Retirer')),
            ),
          const Divider(),
        ],
        if (_sid == null) ...[
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(labelText: 'Mon adresse e-mail', prefixIcon: Icon(Icons.mail_outline), border: OutlineInputBorder()),
            onSubmitted: (_) => _send(),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _send,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text(_mine?.isNotEmpty == true ? 'Ajouter cette adresse' : 'Enregistrer'),
            ),
          ),
        ] else ...[
          const Icon(Icons.mark_email_unread_outlined, size: 48),
          const SizedBox(height: 8),
          Text('Un e-mail vient de partir vers ${_email.text.trim()}.', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          const Text('Ouvre-le et touche le lien qu\'il contient, puis reviens ici.', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          if (widget.knownPassword == null)
            TextField(
              controller: _pass,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Mon mot de passe Messagerie', border: OutlineInputBorder()),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _confirm,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('C\'est fait, j\'ai ouvert le lien'),
            ),
          ),
          TextButton(onPressed: _busy ? null : _send, child: const Text('Renvoyer l\'e-mail')),
          TextButton(onPressed: _busy ? null : () => setState(() => _sid = null), child: const Text('Changer d\'adresse')),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
        if (widget.onboarding) ...[
          const SizedBox(height: 24),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Plus tard (Réglages → E-mail de secours)')),
        ],
        const SizedBox(height: 12),
        Text('L\'adresse sert uniquement à récupérer ton mot de passe.', style: small, textAlign: TextAlign.center),
      ]),
    );
  }
}

/// « Mot de passe oublié » depuis l'écran de connexion : lien par e-mail, puis nouveau mot de passe.
class ForgotPasswordPage extends StatefulWidget {
  final String homeserver;
  const ForgotPasswordPage({super.key, required this.homeserver});
  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  final _email = TextEditingController();
  final _p1 = TextEditingController();
  final _p2 = TextEditingController();
  late final _api = MatrixApi(MatrixApi.normalizeHomeserver(widget.homeserver));
  final _secret = MatrixApi.clientSecret();
  int _attempt = 1;
  String? _sid;
  bool _busy = false;
  String? _error;

  Future<void> _send() async {
    final email = _email.text.trim();
    if (!email.contains('@')) return setState(() => _error = 'Tape l\'adresse e-mail reliée à ton compte.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _sid = await _api.requestEmailLink('reset', email, _secret, attempt: _attempt++);
    } catch (e) {
      _error = _explain(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _reset() async {
    if (_p1.text.length < 8) return setState(() => _error = 'Le nouveau mot de passe doit faire au moins 8 caractères.');
    if (_p1.text != _p2.text) return setState(() => _error = 'Les deux mots de passe ne sont pas identiques.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _api.resetPasswordByEmail(_sid!, _secret, _p1.text);
      if (!mounted) return;
      toast(context, 'Mot de passe changé. Tu peux te connecter.');
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = _explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mot de passe oublié')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        if (_sid == null) ...[
          const Text('Tape l\'adresse e-mail de secours de ton compte. Tu vas recevoir un lien.', style: TextStyle(fontSize: 15)),
          const SizedBox(height: 16),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Adresse e-mail', prefixIcon: Icon(Icons.mail_outline), border: OutlineInputBorder()),
            onSubmitted: (_) => _send(),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _send,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Recevoir le lien'),
            ),
          ),
          const SizedBox(height: 12),
          Text('Pas d\'e-mail de secours ? La personne qui t\'a invité(e) peut te donner un nouveau mot de passe (Réglages → Membres).',
              style: Theme.of(context).textTheme.bodySmall),
        ] else ...[
          const Icon(Icons.mark_email_unread_outlined, size: 48),
          const SizedBox(height: 8),
          Text('E-mail envoyé à ${_email.text.trim()}.', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
          const Text('1. Ouvre-le et touche le lien.\n2. Reviens ici et choisis ton nouveau mot de passe.', textAlign: TextAlign.center),
          const SizedBox(height: 16),
          TextField(controller: _p1, obscureText: true, decoration: const InputDecoration(labelText: 'Nouveau mot de passe', helperText: '8 caractères minimum', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _p2, obscureText: true, decoration: const InputDecoration(labelText: 'Encore une fois', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _reset,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: _busy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Changer mon mot de passe'),
            ),
          ),
          TextButton(onPressed: _busy ? null : _send, child: const Text('Renvoyer l\'e-mail')),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ],
      ]),
    );
  }
}
