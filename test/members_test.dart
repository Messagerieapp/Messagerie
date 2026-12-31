import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/matrix_api.dart';

/// Gestion des comptes par l'administrateur, contre un faux serveur. Noms inventés.
void main() {
  late HttpServer srv;
  late MatrixApi api;
  final calls = <String>[];
  Map<String, dynamic> user(String l, {bool locked = false}) =>
      {'name': '@$l:test.local', 'displayname': l, 'admin': false, 'is_guest': false, 'user_type': null, 'locked': locked};

  // comme le vrai serveur : tri par identifiant, plus d'un millier de contacts de passerelles
  final all = [
    user('bluesky_1'),
    user('alice'),
    for (var i = 0; i < 700; i++) user('gmessages_1.$i'),
    user('gmessagesbot'),
    user('marie', locked: true),
    user('talbot'),
    for (var i = 0; i < 700; i++) user('whatsapp_33$i'),
    user('zoe'),
  ];

  setUp(() async {
    calls.clear();
    srv = await HttpServer.bind('127.0.0.1', 0);
    api = MatrixApi('http://127.0.0.1:${srv.port}', accessToken: 'x', userId: '@alice:test.local');
    srv.listen((req) async {
      final body = await utf8.decodeStream(req);
      final q = req.uri.queryParameters;
      Object out = {};
      if (req.uri.path == '/_synapse/admin/v2/users') {
        final seen = all.where((u) => q['locked'] == 'true' || u['locked'] != true).toList();
        final from = int.parse(q['from'] ?? '0'), to = from + int.parse(q['limit'] ?? '100');
        out = {
          'users': seen.sublist(from, to.clamp(0, seen.length)),
          'total': seen.length,
          if (to < seen.length) 'next_token': '$to',
        };
      } else {
        calls.add('${req.method} ${Uri.decodeComponent(req.uri.path)} $body');
        if (req.uri.path.endsWith('/devices')) {
          out = {
            'devices': [
              {'device_id': 'TEL'},
              {'device_id': 'PC'}
            ]
          };
        }
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(out));
      await req.response.close();
    });
  });
  tearDown(() => srv.close(force: true));

  test('tous les comptes sont lus, même après des centaines de contacts de passerelles', () async {
    final names = [for (final u in await api.listUsers()) u['displayname']];
    expect(names, ['alice', 'marie', 'talbot', 'zoe']);
  });

  test('gérer un compte : nom, blocage, appareils, suppression', () async {
    const id = '@marie:test.local';
    await api.renameUser(id, ' Marie D ');
    await api.lockUser(id, false);
    expect(await api.disconnectUser(id), 2);
    await api.deleteUser(id);
    expect(calls, [
      'PUT /_synapse/admin/v2/users/$id {"displayname":"Marie D"}',
      'PUT /_synapse/admin/v2/users/$id {"locked":false}',
      'GET /_synapse/admin/v2/users/$id/devices ',
      'POST /_synapse/admin/v2/users/$id/delete_devices {"devices":["TEL","PC"]}',
      'POST /_synapse/admin/v1/deactivate/$id {"erase":false}',
    ]);
  });
}
