import 'package:flutter/services.dart';

/// Un appareil Bluetooth connu du téléphone. [car] : Android le reconnaît comme une voiture.
class CarDevice {
  final String address;
  final String name;
  final bool car;
  const CarDevice(this.address, this.name, this.car);
}

/// Mode voiture (Android). Tout se passe dans le module, présent aussi appli fermée.
class ModeVoiture {
  static const _ch = MethodChannel('fr.louis.mode_voiture');

  /// Lit [text] à voix haute si le mode est activé et le téléphone relié à la voiture. Ne fait rien sinon.
  static Future<void> read({
    required String who,
    required String text,
    required String room,
    required String event,
    required int notif,
    bool group = false,
    bool canReply = true,
  }) =>
      _ch.invokeMethod<void>('read', {
        'who': who,
        'text': text,
        'room': room,
        'event': event,
        'notif': notif,
        'group': group,
        'canReply': canReply,
      });

  /// Message d'essai, lu tout de suite, sans voiture et sans rien envoyer.
  static Future<void> test() => _ch.invokeMethod<void>('test');

  /// {on, reply, groups, cars: [adresses], bluetooth, mic, overlay} : réglages et autorisations.
  static Future<Map<String, dynamic>> state() async =>
      Map<String, dynamic>.from(await _ch.invokeMethod<Map>('state') ?? const {});

  static Future<void> save({bool? on, bool? reply, bool? groups, List<String>? cars}) =>
      _ch.invokeMethod<void>('save', {'on': ?on, 'reply': ?reply, 'groups': ?groups, 'cars': ?cars});

  static Future<List<CarDevice>> devices() async => [
        for (final d in await _ch.invokeMethod<List>('devices') ?? const [])
          if (d is Map) CarDevice('${d['address']}', '${d['name']}', d['car'] == true),
      ];

  /// Demande l'autorisation Bluetooth, ou micro ([mic]).
  static Future<bool> ask({bool mic = false}) async => await _ch.invokeMethod<bool>('ask', {'mic': mic}) ?? false;

  /// Ouvre l'écran d'Android « Afficher par-dessus les autres applis ».
  static Future<void> askOverlay() => _ch.invokeMethod<void>('askOverlay');
}
