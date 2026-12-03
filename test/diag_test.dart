import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/diag.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('empreinte courte, stable, sans l\'identifiant', () {
    final t = Diag.tag('!abc:messagerie.local');
    expect(t.length, 6);
    expect(Diag.tag('!abc:messagerie.local'), t);
    expect(Diag.tag('!abd:messagerie.local'), isNot(t));
  });

  test('compteurs et anomalies sans contenu', () async {
    SharedPreferences.setMockInitialValues({});
    Diag.count('notif_affichee');
    Diag.count('notif_affichee');
    Diag.anomaly('notif_restee', {'n': 1});
    Diag.error('test', StateError('texte privé'), StackTrace.current);
    await Future.delayed(const Duration(milliseconds: 50));
    final p = await SharedPreferences.getInstance();
    final raw = p.getString('diag.app')!;
    expect(raw.contains('texte privé'), isFalse);
    final j = jsonDecode(raw) as Map;
    expect((j['c'] as Map).values.reduce((a, b) => a + b), 4);
    expect((j['a'] as List).map((a) => a['e']), ['notif_restee', 'erreur']);
  });

  test('désactivé : rien n\'est noté', () async {
    SharedPreferences.setMockInitialValues({'diagOff': true});
    Diag.count('x');
    await Future.delayed(const Duration(milliseconds: 50));
    final p = await SharedPreferences.getInstance();
    expect(p.getString('diag.app'), isNull);
  });
}
