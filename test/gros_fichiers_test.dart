import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:messagerie/core/app.dart';
import 'package:messagerie/features/cloud/cloud_store.dart';
import 'package:messagerie/features/media/fit_media.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_matrix.dart';

/// Fichier plus lourd que ce que le réseau accepte : jamais de refus. Données inventées.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late FakeMatrix hs;
  late Directory dir;
  const fb = '!fb1:test.local', wa = '!wa1:test.local';

  Future<void> until(bool Function() ok, String why) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await Future.delayed(const Duration(milliseconds: 20));
    }
    expect(ok(), true, reason: why);
  }

  Future<XFile> fichier(String name, int size) async {
    final f = File('${dir.path}/$name');
    await f.writeAsBytes(Uint8List(size));
    return XFile(f.path);
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('gros');
    hs = await FakeMatrix().start();
    hs.addRoom(fb, protocol: 'facebookgo', name: 'Copains', people: {'@meta_1:test.local': 'Ana', '@meta_2:test.local': 'Bob'});
    hs.addRoom(wa, protocol: 'whatsapp', people: {'@whatsapp_1:test.local': 'Loïc'});
    // la passerelle annonce sa limite dans le salon (ici 6 Mo, pour un test rapide)
    hs.state[fb] = {
      'com.beeper.room_features|x': {
        'file': {
          for (final k in ['m.video', 'm.image', 'm.file']) k: {'max_size': 6000000}
        }
      }
    };
    await store.login(hs.url, 'moi', 'pw');
    await until(() => store.rooms.containsKey(fb), 'connecté');
  });
  setUp(() {
    hs.sent.clear();
    hs.uploads.clear();
    hs.failLinks = false;
    store.mediaFitter = null;
    store.mediaDiscard = null;
    store.bigFileLinker = cloud.linkForMessage;
  });
  tearDownAll(() async {
    await store.logout();
    await hs.stop();
    await dir.delete(recursive: true);
  });

  test('limite : celle annoncée par la passerelle, sinon celle connue du réseau', () async {
    expect(await store.mediaLimit(store.rooms[fb]!, 'm.video'), 6000000);
    expect(await store.mediaLimit(store.rooms[wa]!, 'm.video'), null);
    final saved = hs.state.remove(fb)!;
    expect(await store.mediaLimit(store.rooms[fb]!, 'm.video'), 25000000);
    hs.state[fb] = saved;
  });

  test('vidéo trop lourde : la version allégée part, en vraie vidéo', () async {
    final light = await fichier('leger.mp4', 5500000);
    int? asked;
    var discarded = false;
    store.mediaFitter = (f, mime, max, onProgress) async {
      asked = max;
      onProgress(0.5);
      return light;
    };
    store.mediaDiscard = (f) async => discarded = f.path == light.path;
    await store.sendMedia(store.rooms[fb]!, await fichier('film.mov', 7000000), mime: 'video/quicktime', name: 'film.mov', caption: 'Regarde');
    expect(asked, 6000000);
    final m = hs.sent.single;
    expect((m['msgtype'], m['body'], m['filename'], m['info']['size'], m['info']['mimetype']),
        ('m.video', 'Regarde', 'film.mp4', 5500000, 'video/mp4'));
    expect(hs.uploads, [5500000], reason: 'l\'original n\'est pas envoyé pour rien');
    expect(discarded, true);
  });

  test('impossible à alléger : lien avec la légende, rangé dans « Envoyés par lien »', () async {
    store.mediaFitter = (f, mime, max, p) async => throw Exception('format');
    await store.sendMedia(store.rooms[fb]!, await fichier('long.mp4', 7000000), mime: 'video/mp4', name: 'long.mp4', caption: 'Regarde');
    final m = hs.sent.single;
    expect(m['msgtype'], 'm.text');
    expect(m['body'], 'Regarde\n🎬 long.mp4 (7 Mo, lien valable 30 jours)\nhttps://maison.test/_cloud/l/jeton-lien');
    final it = cloud.items.values.firstWhere((i) => i.name == 'long.mp4');
    expect(cloud.items[it.parent]?.name, 'Envoyés par lien');
    // retour du serveur : le lien remplace « Envoi de la vidéo… »
    final room = store.rooms[fb]!;
    final local = room.timeline.last;
    hs.pushEvent(fb, {
      'type': 'm.room.message',
      'event_id': local.eventId,
      'sender': FakeMatrix.me,
      'unsigned': {'transaction_id': local.txnId},
      'content': {'msgtype': 'm.text', 'body': m['body']},
    });
    await until(() => room.timeline.last.msgtype == 'm.text', 'bulle remplacée');
    expect(room.timeline.where((x) => x.txnId == local.txnId).length, 1);
  });

  test('service de liens en panne : « Réessayer » ne renvoie pas le fichier une 2e fois', () async {
    final room = store.rooms[fb]!;
    hs.failLinks = true;
    await store.sendMedia(room, await fichier('doc.pdf', 7000000), mime: 'application/pdf', name: 'doc.pdf');
    expect(room.timeline.last.failed, true);
    expect(hs.sent, isEmpty);
    hs.failLinks = false;
    await store.retry(room.timeline.last);
    expect(hs.sent.single['body'], startsWith('📎 doc.pdf (7 Mo'));
    expect(hs.uploads, [7000000]);
    expect(cloud.items.values.where((i) => i.name == 'doc.pdf').length, 1);
  });

  test('ancien message refusé : « Réessayer » l\'envoie en lien', () async {
    final room = store.rooms[fb]!;
    hs.pushEvent(fb, {
      'type': 'm.room.message',
      'event_id': '\$refuse',
      'sender': FakeMatrix.me,
      'content': {
        'msgtype': 'm.video',
        'body': 'vieux.mp4',
        'url': 'mxc://test.local/vieuxfichier',
        'info': {'size': 9000000, 'mimetype': 'video/mp4'}
      },
    });
    await until(() => room.findMsg('\$refuse') != null, 'reçu');
    await store.retry(room.findMsg('\$refuse')!);
    expect(hs.sent.last['body'], contains('https://maison.test/_cloud/l/'));
    expect(hs.uploads, isEmpty);
  });

  test('réseau sans petite limite (WhatsApp) : l\'original part tel quel', () async {
    store.mediaFitter = (f, mime, max, p) async => fail('rien à alléger');
    await store.sendMedia(store.rooms[wa]!, await fichier('wa.mp4', 7000000), mime: 'video/mp4', name: 'wa.mp4');
    expect((hs.sent.single['msgtype'], hs.sent.single['info']['size']), ('m.video', 7000000));
  });

  test('photo : allégée sous la limite, sinon null', () {
    // photo très détaillée : du grain, le pire cas pour un JPEG
    final noise = img.Image(width: 1800, height: 1200);
    var x = 1;
    for (final p in noise) {
      x = (x * 1103515245 + 12345) & 0x7fffffff;
      p.setRgb(x >> 8 & 255, x >> 12 & 255, x >> 16 & 255);
    }
    final png = img.encodePng(noise);
    final full = img.encodeJpg(noise, quality: 90).length;
    final same = lighterPhoto((png, full))!;
    expect(img.decodeJpg(same)!.width, 1800, reason: 'définition gardée quand ça passe');
    final smaller = lighterPhoto((png, full * 6 ~/ 10))!;
    expect(smaller.length, lessThanOrEqualTo(full * 6 ~/ 10));
    expect(lighterPhoto((png, 1000)), null);
  });
}
