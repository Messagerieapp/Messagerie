import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('regroupe les réseaux par personne', () async {
    final url = Platform.environment['FAKE_HS'];
    if (url == null) return; // test manuel avec un faux serveur
    SharedPreferences.setMockInitialValues({});
    final s = AppStore();
    await expectLater(s.login(url, 'louis', 'bad'), throwsA(anything));
    await s.login(url, 'louis', 'pw');
    for (var i = 0; i < 50 && !s.initialSyncDone; i++) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    final cs = s.contacts;
    for (final c in cs) {
      // ignore: avoid_print
      print('${c.key} | ${c.name} | ${c.rooms.map((r) => s.networkOf(r)!.label).join(",")} | ${s.mergedTimeline(c).map((m) => m.body).join(" / ")}');
    }
    expect(cs.length, 2);
    final loic = cs.firstWhere((c) => c.name == 'Loïc Martin');
    expect(loic.rooms.length, 2);
    final tel = cs.firstWhere((c) => c.key.startsWith('tel:'));
    expect(tel.rooms.length, 2);
    // liaison manuelle : le SMS rejoint Loïc
    final smsRoom = tel.rooms.firstWhere((r) => s.networkOf(r) == Network.sms);
    await s.linkRoom(loic.key, smsRoom.id);
    expect(s.contactByKey(loic.key)!.rooms.length, 3);
    expect(s.contacts.length, 2);
    // regroupement de 2 contacts entiers en un contact nommé
    final keys = s.contacts.map((c) => c.key).toList();
    final merged = await s.mergeContacts(keys, 'Loïc');
    expect(s.contacts.length, 1);
    expect(s.contacts.first.key, merged);
    expect(s.contacts.first.name, 'Loïc');
    expect(s.contacts.first.rooms.length, 4);
    // séparer une identité
    await s.unlinkRoom(smsRoom.id);
    expect(s.contacts.length, 2);
    expect(s.contactByKey(merged)!.rooms.length, 3);
    await s.send(smsRoom, 'test');
    expect(smsRoom.timeline.last.pending, false);
    expect(smsRoom.timeline.last.failed, false);
    await s.logout();
  });
}
