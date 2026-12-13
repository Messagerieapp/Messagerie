import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/presence.dart';

void main() {
  test('absent depuis plus de 2 min : idle, et le retour est signalé', () {
    final t = DateTime(2026, 12, 13, 22).millisecondsSinceEpoch;
    Presence.touch(now: t);
    expect(Presence.idle(now: t + 60 * 1000), isFalse);
    expect(Presence.idle(now: t + 3 * 60 * 1000), isTrue);
    final before = Presence.back.value;
    Presence.touch(now: t + 3 * 60 * 1000);
    expect(Presence.back.value, before + 1);
    Presence.touch(now: t + 3 * 60 * 1000 + 500);
    expect(Presence.back.value, before + 1);
  });
}
