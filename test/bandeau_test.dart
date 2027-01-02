import 'package:bandeau/bandeau.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/settings.dart';
import 'package:messagerie/features/notifications/notifications.dart';


/// Réglages → Notifications → Durée du bandeau.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ch = MethodChannel('fr.louis.bandeau');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(ch, null));

  test('10 secondes par défaut, et le choix est gardé', () {
    expect(AppSettings.fromJson({}).bannerSeconds, 10);
    expect(AppSettings.fromJson((AppSettings()..bannerSeconds = 30).toJson()).bannerSeconds, 30);
    expect(bannerChoices.keys.map(int.parse).every((s) => s == 0 || (s > 5 && s <= 60)), true);
  });

  test('module absent ou en panne : durée habituelle, sans erreur', () async {
    expect(await bannerCanStay(), false);
    await endBannerAfter(1, 10);
    messenger.setMockMethodCallHandler(ch, (c) async => throw PlatformException(code: 'x'));
    expect(await bannerCanStay(), false);
    await endBannerAfter(1, 10);
  });

  test('la durée part en millisecondes au téléphone', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(ch, (c) async {
      calls.add(c);
      return c.method == 'possible' ? true : null;
    });
    expect(await bannerCanStay(), true);
    await endBannerAfter(7, 15);
    expect(calls.last.method, 'finDans');
    expect(calls.last.arguments, {'id': 7, 'ms': 15000});
  });
}
