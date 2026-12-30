import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/app.dart';
import 'package:messagerie/core/settings.dart';
import 'package:messagerie/features/car/car_mode.dart';
import 'package:messagerie/features/chat/chat_background.dart';
import 'package:messagerie/features/notifications/watch.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    store.settings = AppSettings();
    store.data = ContactsData();
  });

  NotifLine l(String who, String text) => NotifLine(who: who, key: who, text: text, ts: 1);

  test('texte lu en voiture', () {
    expect(carText([l('Marie', 'Tu arrives ?'), l('Marie', 'Je suis là')]), 'Tu arrives ? Je suis là.');
    expect(carText([l('Marie', 'Regarde https://exemple.fr/a?b=1')]), 'Regarde un lien.');
    expect(carText([l('Banque', 'Votre code est 482913')]), isNot(contains('482913')));
    expect(carText([l('Marie', 'Oui'), l('Paul', 'Non')], group: true), 'Oui. Paul : Non.');
    expect(carText([l('Marie', 'a' * 900)]).length, lessThan(450));
    expect(carText([l('Marie', '  ')]), '');
  });

  test('fond : lecture, écriture, priorité à la personne', () {
    for (final v in ['c:${0xFF25D366}|40', 'mxc://test.local/abc|60']) {
      expect(ChatBg.parse(v)!.encode(), v);
    }
    for (final v in [null, '', 'none', 'c:x|3', 'http://a|3']) {
      expect(ChatBg.parse(v), isNull);
    }
    expect(ChatBg.parse('c:1|900')!.strength, 100);
    store.settings.chatBackground = 'c:1|50';
    expect(ChatBg.of('a')!.color, 1);
    store.data.backgrounds['a'] = 'none';
    expect(ChatBg.of('a'), isNull);
    store.data.backgrounds['a'] = 'mxc://t/x|50';
    expect(ChatBg.of('a')!.mxc, 'mxc://t/x');
    // réglages synchronisés, contacts regroupés
    expect(AppSettings.fromJson(store.settings.toJson()).chatBackground, 'c:1|50');
    final d = ContactsData.fromJson(store.data.toJson())..renameKey('a', 'b');
    expect(d.backgrounds, {'b': 'mxc://t/x|50'});
  });

  for (final size in const [Size(360, 640), Size(1100, 700)]) {
    testWidgets('page Fond : choisir une couleur (${size.width.round()})', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(home: BackgroundPage()));
      expect(find.text('Aucun fond'), findsNothing);
      await t.tap(find.text('Couleur'));
      await t.pumpAndSettle();
      await t.tap(find.byType(GestureDetector).hitTestable().last);
      await t.pumpAndSettle();
      expect(store.settings.chatBackground, startsWith('c:'));
      expect(find.byType(Slider), findsOneWidget);
      await t.tap(find.text('Aucun fond'));
      await t.pumpAndSettle();
      expect(store.settings.chatBackground, isNull);
      await t.pump(const Duration(seconds: 4)); // enregistrement différé
    });
  }

  testWidgets('page Mode voiture : activer choisit la voiture reconnue', (t) async {
    final saved = <String, dynamic>{'on': false, 'cars': <String>[], 'bluetooth': true, 'mic': false, 'overlay': false};
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('fr.louis.mode_voiture'), (c) async {
      switch (c.method) {
        case 'state':
          return saved;
        case 'devices':
          return [
            {'address': '1', 'name': 'Casque', 'car': false},
            {'address': '2', 'name': 'Ma Clio', 'car': true},
          ];
        case 'ask':
          return (c.arguments as Map)['mic'] != true;
        case 'save':
          saved.addAll(Map<String, dynamic>.from(c.arguments as Map));
      }
      return null;
    });
    await t.pumpWidget(const MaterialApp(home: CarModePage()));
    await t.pumpAndSettle();
    expect(find.text('Ma Clio'), findsNothing);
    await t.tap(find.text('Lire mes messages en voiture'));
    await t.pumpAndSettle();
    expect(saved['on'], true);
    expect(saved['cars'], ['2']);
    expect(find.text('Ma Clio'), findsOneWidget);
    // micro refusé : la réponse à la voix reste désactivée, la lecture continue
    await t.tap(find.text('Répondre à la voix'));
    await t.pumpAndSettle();
    expect(saved['reply'], isNull);
    expect(saved['on'], true);
    await t.pump(const Duration(seconds: 5));
  });
}
