import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/notifications/watch.dart';

NotifLine l(int ts) => NotifLine(who: 'A', key: '@a', text: 'm$ts', ts: ts);

void main() {
  test('historique des notifications : limité aux non lus et à 6 lignes', () {
    forgetNotifHistory(null);
    expect(rememberNotifLines(1, [l(1), l(2)]).length, 2);
    expect(rememberNotifLines(1, [l(2)]).length, 2); // doublon ignoré
    for (var i = 3; i < 10; i++) {
      rememberNotifLines(1, [l(i)]);
    }
    expect(rememberNotifLines(1, [l(10)]).map((e) => e.ts), [5, 6, 7, 8, 9, 10]);
    // lu ailleurs entre-temps : il ne reste qu'un non lu
    expect(rememberNotifLines(1, [l(11)], unread: 1).map((e) => e.ts), [11]);
    forgetNotifHistory(1);
    expect(rememberNotifLines(1, [l(12)]).map((e) => e.ts), [12]);
  });
}
