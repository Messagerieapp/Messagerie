import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

/// 2.9.49 : TikTok lu dans les notifications du téléphone (comme Snapchat), et réponse écrite sur le PC
/// marquée « à envoyer par le téléphone ».
void main() {
  late FakeMatrix hs;
  late AppStore s;
  const zoe = '@tiktok_zoe:test.local';

  Future<void> until(bool Function() ok, [String what = '']) async {
    for (var i = 0; i < 100 && !ok(); i++) {
      await Future.delayed(const Duration(milliseconds: 30));
    }
    expect(ok(), true, reason: what);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    hs = await FakeMatrix().start();
    hs.addRoom('!tt1:test.local', protocol: 'tiktok', name: 'Zoé', people: {zoe: 'Zoé'}, messages: [(zoe, 'Coucou')]);
    s = AppStore();
    await s.login(hs.url, 'moi', 'pw');
    await until(() => s.initialSyncDone);
  });

  tearDown(() async {
    await s.logout();
    await hs.stop();
  });

  test('salon TikTok reconnu, réseau « par le téléphone »', () {
    final room = s.rooms['!tt1:test.local']!;
    expect(s.networkOf(room), Network.tiktok);
    expect(Network.tiktok.viaPhone, true);
    expect(Network.snapchat.viaPhone, true);
    expect(Network.whatsapp.viaPhone, false);
    expect(Network.tiktok.label, 'TikTok');
  });

  test('réponse écrite sur le PC : marquée pour le téléphone, et relue comme telle', () async {
    final room = s.rooms['!tt1:test.local']!;
    await s.recordSnapReply(room, 'Salut du PC', viaPhone: true);
    await until(() => hs.sent.isNotEmpty);
    expect(hs.sent.single['fr.louis.relay.pending'], true);
    hs.pushEvent('!tt1:test.local', {
      'type': 'm.room.message',
      'event_id': r'$relai',
      'sender': FakeMatrix.me,
      'content': {'msgtype': 'm.text', 'body': 'Depuis le PC', 'fr.louis.relay.pending': true},
    });
    await until(() => room.timeline.any((m) => m.eventId == r'$relai'));
    final m = room.timeline.firstWhere((m) => m.eventId == r'$relai');
    expect(m.relayPending, true);
    expect(m.mine, true);
    expect(Msg.fromJson(m.toJson()).relayPending, true);
  });

  test('réponse envoyée par le téléphone : pas de marque', () async {
    final room = s.rooms['!tt1:test.local']!;
    await s.recordSnapReply(room, 'Du téléphone');
    await until(() => hs.sent.isNotEmpty);
    expect(hs.sent.single.containsKey('fr.louis.relay.pending'), false);
  });
}
