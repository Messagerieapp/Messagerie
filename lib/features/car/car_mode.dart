import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mode_voiture/mode_voiture.dart';

import '../common/widgets.dart';
import '../notifications/codes.dart';
import '../notifications/watch.dart';

// ---------------------------------------------------------------------------
// Mode voiture (Android) : le module packages/mode_voiture décide (voiture reliée ? réglage activé ?),
// lit et écoute. Ici : ce qui est dit, et la page de réglage.
// ---------------------------------------------------------------------------

/// Texte à dire : adresses web remplacées, code de sécurité jamais dit à voix haute, longueur limitée.
/// Vide = rien à dire.
String carText(List<NotifLine> lines, {bool group = false}) {
  final out = <String>[];
  String? who;
  for (final l in lines) {
    if (codeIn(l.text) != null) {
      out.add('Il contient un code, à lire plus tard.');
      continue;
    }
    var t = l.text.replaceAll(RegExp(r'(?:https?://|www\.)\S+'), 'un lien').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (t.length > 400) t = '${t.substring(0, 400)}… La suite est dans l\'appli.';
    if (t.isEmpty) continue;
    if (group && who != null && who != l.who) t = '${l.who} : $t';
    who = l.who;
    out.add(t);
  }
  return out.map((t) => RegExp(r'[.!?…]$').hasMatch(t) ? t : '$t.').join(' ');
}

/// Appelé après chaque notification affichée. Ne lève jamais d'erreur.
Future<void> readInCar({
  required int id,
  required String room,
  required String event,
  required List<NotifLine> lines,
  String? group,
  bool canReply = true,
}) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    final text = carText(lines, group: group != null);
    if (text.isEmpty) return;
    final who = lines.first.who;
    await ModeVoiture.read(
      who: group == null ? who : '$who, dans $group',
      text: text,
      room: room,
      event: event,
      notif: id,
      group: group != null,
      canReply: canReply,
    );
  } catch (_) {}
}

class CarModePage extends StatefulWidget {
  const CarModePage({super.key});
  @override
  State<CarModePage> createState() => _CarModePageState();
}

class _CarModePageState extends State<CarModePage> with WidgetsBindingObserver {
  Map<String, dynamic> _s = const {};
  List<CarDevice> _devices = const [];
  bool _askedOverlay = false;

  bool get _on => _s['on'] == true;
  List<String> get _cars => [for (final a in _s['cars'] as List? ?? const []) '$a'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // retour de l'écran d'Android « par-dessus les autres applis »
    if (_askedOverlay) {
      _askedOverlay = false;
      _finishReply();
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final s = await ModeVoiture.state();
      final d = s['bluetooth'] == true ? await ModeVoiture.devices() : const <CarDevice>[];
      if (!mounted) return;
      setState(() {
        _s = s;
        _devices = [...d.where((x) => x.car), ...d.where((x) => !x.car)];
      });
    } catch (_) {}
  }

  Future<void> _save({bool? on, bool? reply, bool? groups, List<String>? cars}) async {
    try {
      await ModeVoiture.save(on: on, reply: reply, groups: groups, cars: cars);
    } catch (_) {
      if (mounted) toast(context, 'Enregistrement impossible, réessaie');
    }
    await _load();
  }

  Future<void> _toggle(bool on) async {
    if (!on) return _save(on: false);
    if (!await ModeVoiture.ask()) {
      if (mounted) toast(context, 'Sans l\'autorisation « Appareils à proximité », l\'appli ne sait pas quand tu es en voiture');
      return;
    }
    await _load();
    // une seule voiture reconnue : choisie d'office
    final found = _devices.where((d) => d.car).toList();
    await _save(on: true, cars: _cars.isEmpty && found.length == 1 ? [found.first.address] : null);
  }

  Future<void> _toggleReply(bool on) async {
    if (!on) return _save(reply: false);
    if (!await ModeVoiture.ask(mic: true)) {
      if (mounted) toast(context, 'Autorise le micro pour répondre à la voix');
      return;
    }
    await _load();
    if (!mounted) return;
    if (_s['overlay'] != true) {
      final go = await confirm(
          context,
          'Répondre sans toucher l\'écran',
          'Un petit bandeau s\'affiche en bas de l\'écran le temps de ta réponse. '
              'Android demande une autorisation : sur l\'écran suivant, active « Messagerie ».',
          ok: 'Continuer');
      if (!go) return;
      _askedOverlay = true;
      await ModeVoiture.askOverlay();
      return;
    }
    await _save(reply: true);
  }

  Future<void> _finishReply() async {
    await _load();
    if (_s['overlay'] == true) {
      await _save(reply: true);
    } else if (mounted) {
      toast(context, 'Autorisation non donnée : les messages sont lus, sans réponse à la voix');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cars = _cars;
    final small = Theme.of(context).textTheme.bodySmall;
    Widget title(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
          child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Mode voiture')),
      body: ListView(
        children: [
          SwitchListTile.adaptive(
            title: const Text('Lire mes messages en voiture'),
            subtitle: const Text('Dès que le téléphone est relié à la voiture en Bluetooth'),
            value: _on,
            onChanged: _toggle,
          ),
          if (_on) ...[
            title('Ma voiture'),
            if (_devices.isEmpty)
              const ListTile(
                leading: Icon(Icons.bluetooth_disabled_rounded),
                title: Text('Aucun appareil Bluetooth connu'),
                subtitle: Text('Relie d\'abord le téléphone à la voiture, puis reviens ici.'),
              ),
            for (final d in _devices)
              CheckboxListTile(
                secondary: Icon(d.car ? Icons.directions_car_outlined : Icons.bluetooth_rounded),
                title: Text(d.name),
                value: cars.contains(d.address),
                onChanged: (v) => _save(cars: [
                  for (final a in cars)
                    if (a != d.address) a,
                  if (v == true) d.address,
                ]),
              ),
            if (_devices.isNotEmpty && cars.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Text('Coche ta voiture pour que la lecture démarre.',
                    style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            title('Options'),
            SwitchListTile.adaptive(
              title: const Text('Répondre à la voix'),
              subtitle: const Text('L\'appli relit ta réponse et attend ton « oui » avant de l\'envoyer'),
              value: _s['reply'] == true && _s['mic'] == true && _s['overlay'] == true,
              onChanged: _toggleReply,
            ),
            SwitchListTile.adaptive(
              title: const Text('Lire aussi les groupes'),
              value: _s['groups'] != false,
              onChanged: (v) => _save(groups: v),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: FilledButton.tonalIcon(
                onPressed: () => ModeVoiture.test().catchError((_) {}),
                icon: const Icon(Icons.volume_up_outlined),
                label: const Text('Essayer maintenant'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              child: Text(
                'L\'essai lit un faux message, rien n\'est envoyé. En voiture, les conversations coupées et '
                '« Ne pas déranger » restent silencieux, et rien n\'est lu pendant un appel.',
                style: small,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
