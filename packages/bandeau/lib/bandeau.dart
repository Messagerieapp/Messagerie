import 'package:flutter/services.dart';

const _ch = MethodChannel('fr.louis.bandeau');

/// Canal de la notification une fois son bandeau replié (Bandeau.java, CANAL).
const bannerChannelId = 'messages_suite';

/// Téléphone allumé et déverrouillé : le bandeau de la prochaine notification peut rester plus longtemps.
/// Au moindre doute : non, et la notification s'affiche comme Android le fait d'habitude.
Future<bool> bannerCanStay() async {
  try {
    return await _ch.invokeMethod<bool>('possible').timeout(const Duration(seconds: 2)) ?? false;
  } catch (_) {
    return false;
  }
}

/// Replie le bandeau de la notification [id] au bout de [seconds] ; elle reste dans le volet.
Future<void> endBannerAfter(int id, int seconds) async {
  try {
    await _ch.invokeMethod<void>('finDans', {'id': id, 'ms': seconds * 1000});
  } catch (_) {}
}
