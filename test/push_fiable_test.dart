import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/store.dart';
import 'package:messagerie/features/notifications/notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const h = 3600 * 1000;
  final t0 = DateTime(2026, 12, 13, 22).millisecondsSinceEpoch;
  // dans l'appli les rattrapages sont espacés de 15 min ; ici on laisse le journal (Diag, reload en parallèle) finir
  Future<void> miss(SharedPreferences p, int now) async {
    await notePushMiss(p, now: now);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await p.reload();
  }

  test('un seul push manqué : le push seul continue', () async {
    SharedPreferences.setMockInitialValues({'pushToken': 'x', 'pushOkAt': t0});
    final p = await SharedPreferences.getInstance();
    await miss(p, t0);
    expect(pushDegraded(p, now: t0), isFalse);
  });

  test('deux pushs manqués en 24 h : encore le push seul (une course avec le rattrapage arrive)', () async {
    SharedPreferences.setMockInitialValues({'pushToken': 'x', 'pushOkAt': t0});
    final p = await SharedPreferences.getInstance();
    await miss(p, t0);
    await miss(p, t0 + 2 * h);
    expect(pushDegraded(p, now: t0 + 3 * h), isFalse);
  });

  test('trois pushs manqués en 24 h : secours pendant 3 jours, puis retour au push seul', () async {
    SharedPreferences.setMockInitialValues({'pushToken': 'x', 'pushOkAt': t0});
    final p = await SharedPreferences.getInstance();
    await miss(p, t0);
    await miss(p, t0 + h);
    await miss(p, t0 + 2 * h);
    expect(pushDegraded(p, now: t0 + 3 * h), isTrue);
    expect(pushDegraded(p, now: t0 + 2 * h + 73 * h), isFalse);
  });

  test('deux manques espacés de plus de 24 h : pas de secours', () async {
    SharedPreferences.setMockInitialValues({});
    final p = await SharedPreferences.getInstance();
    await miss(p, t0);
    await miss(p, t0 + 25 * h);
    expect(pushDegraded(p, now: t0 + 25 * h), isFalse);
  });

  test('push ralenti par Firebase : secours 3 jours', () async {
    SharedPreferences.setMockInitialValues({'pushDowngradeAt2': t0});
    final p = await SharedPreferences.getInstance();
    expect(pushDegraded(p, now: t0 + h), isTrue);
    expect(pushDegraded(p, now: t0 + 73 * h), isFalse);
  });

  test('2.9.96 → 2.9.97 : l\'ancien état « peu fiable » (pushs compteur) est oublié', () async {
    SharedPreferences.setMockInitialValues({'pushDowngradeAt': t0, 'pushDegradedUntil': t0 + 72 * h});
    final p = await SharedPreferences.getInstance();
    expect(pushDegraded(p, now: t0 + h), isFalse);
  });

  test('messages ordinaires et de groupe envoyés en priorité haute', () {
    expect(kHighPriorityDefaults, containsAll(['.m.rule.message', '.m.rule.room_one_to_one']));
  });
}
