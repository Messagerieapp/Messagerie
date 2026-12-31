import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Faux serveur Matrix (en mémoire, sur le PC de test) : juste ce qu'il faut pour faire tourner
/// la vraie logique de l'appli (connexion, synchro, lu, recherche, réglages) sans vrai serveur.
/// Aucune donnée réelle : noms et numéros inventés.
class FakeMatrix {
  late HttpServer _server;
  String get url => 'http://127.0.0.1:${_server.port}';

  static const me = '@moi:test.local';
  final rooms = <String, Map<String, dynamic>>{};
  final receipts = <String, String>{}; // salon -> événement lu
  final privateReceipts = <String, String>{}; // salon -> événement lu (accusé privé, m.read.private)
  final latestEvent = <String, String>{}; // salon -> dernier évènement renvoyé par /messages
  /// Ancien historique d'un salon (du plus récent au plus ancien), servi page par page par /messages ;
  /// avec le filtre contains_url, seulement ce qui porte un fichier.
  final history = <String, List<Map<String, dynamic>>>{};
  bool failMessages = false;
  final accountData = <String, Map<String, dynamic>>{};
  final searchResults = <Map<String, dynamic>>[];
  final requests = <String>[];
  final syncSince = <String?>[]; // repère de chaque synchro demandée (null = tout le compte)
  final uploads = <int>[]; // taille de chaque fichier reçu
  /// Salons créés par l'appli (Cloud…) et leur état : salon -> « type|clé » -> contenu.
  final created = <String, Map<String, dynamic>>{};
  final state = <String, Map<String, Map<String, dynamic>>>{};
  /// Réponse de /_cloud/espace (null = service absent : 404).
  Map<String, dynamic>? cloudSpace;

  /// Connexion d'un réseau (provisioning bridgev2) : étapes renvoyées dans l'ordre, réponses reçues.
  final bridgeSteps = <Map<String, dynamic>>[];
  final bridgeAnswers = <Map<String, dynamic>>[];
  final sent = <Map<String, dynamic>>[]; // messages envoyés
  bool failReceipts = false;
  /// Numéros joignables par les passerelles : numéro -> réseaux (« whatsapp », « gmessages »).
  final dmNetworks = <String, Set<String>>{};
  bool failSends = false;
  bool failLinks = false; // service de liens du Cloud en panne
  bool failAccountWrites = false;
  final joined = <String>[]; // invitations acceptées par l'appli
  int failJoins = 0; // nombre de /join refusés avant d'accepter (serveur occupé)
  int _batch = 0;
  final _pending = <Map<String, dynamic>>[];
  Completer<void>? _wake;

  Future<FakeMatrix> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
    return this;
  }

  Future<void> stop() => _server.close(force: true);

  /// Ajoute un salon 1:1 ou de groupe passant par un pont.
  void addRoom(String id,
      {required String protocol,
      required Map<String, String> people,
      String? name,
      List<(String, String)> messages = const [],
      int unread = 0}) {
    var ts = 1700000000000 + rooms.length * 100000;
    rooms[id] = {
      'state': {
        'events': [
          {'type': 'm.bridge', 'state_key': protocol, 'content': {'protocol': {'id': protocol}}},
          if (name != null) {'type': 'm.room.name', 'state_key': '', 'content': {'name': name}},
          {'type': 'm.room.member', 'state_key': me, 'content': {'membership': 'join', 'displayname': 'Moi'}},
          for (final p in people.entries)
            {'type': 'm.room.member', 'state_key': p.key, 'content': {'membership': 'join', 'displayname': p.value}},
        ]
      },
      'summary': {'m.heroes': people.keys.toList(), 'm.joined_member_count': people.length + 1},
      'timeline': {
        'limited': false,
        'prev_batch': 'debut',
        'events': [
          for (final (i, m) in messages.indexed)
            {
              'type': 'm.room.message',
              'event_id': '\$$id-$i',
              'sender': m.$1,
              'origin_server_ts': ts += 1000,
              'content': {'msgtype': 'm.text', 'body': m.$2},
            }
        ],
      },
      'unread_notifications': {'notification_count': unread},
    };
  }

  /// Salon ajouté après la connexion : livré tel quel à la prochaine synchro.
  void addRoomLive(String id,
      {required String protocol, required Map<String, String> people, String? name, List<(String, String)> messages = const []}) {
    addRoom(id, protocol: protocol, people: people, name: name, messages: messages);
    _pending.add({
      'rooms': {
        'join': {id: rooms[id]}
      }
    });
    _wake?.complete();
    _wake = null;
  }

  /// Prochaine synchro : un nouveau message (et son compteur de non lus).
  void push(String roomId, String sender, String body, {int unread = 1, String? eventId}) {
    _pending.add({
      'rooms': {
        'join': {
          roomId: {
            'timeline': {
              'limited': false,
              'events': [
                {
                  'type': 'm.room.message',
                  'event_id': eventId ?? '\$p${_pending.length}-${DateTime.now().microsecondsSinceEpoch}',
                  'sender': sender,
                  'origin_server_ts': DateTime.now().millisecondsSinceEpoch,
                  'content': {'msgtype': 'm.text', 'body': body},
                }
              ]
            },
            'unread_notifications': {'notification_count': unread},
          }
        }
      }
    });
    _wake?.complete();
    _wake = null;
  }

  /// Saisies en cours (« en train d'écrire ») et envois de l'appli.
  final Map<String, bool> typingSent = {};

  /// Prochaine synchro : accusé de lecture d'une personne sur un message.
  void pushReceipt(String roomId, String eventId, String user, int ts) {
    _pending.add({
      'rooms': {
        'join': {
          roomId: {
            'ephemeral': {
              'events': [
                {
                  'type': 'm.receipt',
                  'content': {
                    eventId: {
                      'm.read': {
                        user: {'ts': ts}
                      }
                    }
                  }
                }
              ]
            },
          }
        }
      }
    });
    _wake?.complete();
    _wake = null;
  }

  /// Prochaine synchro : qui écrit dans ce salon.
  void pushTyping(String roomId, List<String> userIds) {
    _pending.add({
      'rooms': {
        'join': {
          roomId: {
            'ephemeral': {
              'events': [
                {'type': 'm.typing', 'content': {'user_ids': userIds}}
              ]
            },
          }
        }
      }
    });
    _wake?.complete();
    _wake = null;
  }

  /// Prochaine synchro : un évènement brut (ex. une modification m.replace).
  void pushEvent(String roomId, Map<String, dynamic> event, {int? unread}) {
    _pending.add({
      'rooms': {
        'join': {
          roomId: {
            'timeline': {
              'limited': false,
              'events': [
                {'origin_server_ts': DateTime.now().millisecondsSinceEpoch, ...event}
              ]
            },
            if (unread != null) 'unread_notifications': {'notification_count': unread},
          }
        }
      }
    });
    _wake?.complete();
    _wake = null;
  }

  /// Prochaine synchro : une invitation (salon créé par une passerelle, pas encore rejoint).
  /// Une fois acceptée, le salon et ses messages arrivent à la synchro suivante.
  void invite(String roomId,
      {required String protocol, required Map<String, String> people, List<(String, String)> messages = const []}) {
    addRoom(roomId, protocol: protocol, people: people, messages: messages, unread: messages.length);
    _invited[roomId] = rooms.remove(roomId)!;
    _pending.add({
      'rooms': {
        'invite': {
          roomId: {
            'invite_state': {
              'events': [
                {'type': 'm.room.member', 'state_key': me, 'sender': people.keys.first, 'content': {'membership': 'invite'}}
              ]
            }
          }
        }
      }
    });
    _wake?.complete();
    _wake = null;
  }

  final _invited = <String, Map<String, dynamic>>{};

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;
    requests.add('${req.method} $path');
    final raw = await req.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
    final body = const Utf8Decoder(allowMalformed: true).convert(raw);
    Object? out = {};
    var status = 200;
    // comme Synapse : un nombre à virgule dans un évènement est refusé (M_BAD_JSON)
    if (req.method != 'GET' && body.isNotEmpty && _hasFloat(_tryJson(body))) {
      req.response.statusCode = 400;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({'errcode': 'M_BAD_JSON', 'error': 'Bad JSON value: float'}));
      await req.response.close();
      return;
    }
    if (path == '/_matrix/client/v3/createRoom') {
      final id = '!cree${created.length + 1}:test.local';
      created[id] = Map<String, dynamic>.from(jsonDecode(body) as Map);
      state[id] = {};
      // liste partagée : son état de départ (titre, articles) est posé à la création
      if (created[id]!['creation_content']?['type'] == 'fr.louis.messagerie.sharedlist') {
        for (final e in (created[id]!['initial_state'] as List? ?? const [])) {
          state[id]!['${e['type']}|${e['state_key']}'] = Map<String, dynamic>.from(e['content'] as Map);
        }
        state[id]!['m.room.create|'] = {'type': 'fr.louis.messagerie.sharedlist', 'creator': me};
        state[id]!['m.room.member|$me'] = {'membership': 'join', 'displayname': 'Moi'};
        for (final u in (created[id]!['invite'] as List? ?? const [])) {
          state[id]!['m.room.member|$u'] = {'membership': 'invite'};
        }
      }
      out = {'room_id': id};
    } else if (path == '/_cloud/espace') {
      if (cloudSpace == null) {
        status = 404;
      } else {
        out = cloudSpace;
      }
    } else if (path == '/_cloud/liens' && req.method == 'POST') {
      if (failLinks) {
        status = 502;
      } else {
        final j = jsonDecode(body) as Map;
        out = {
          'token': 'jeton-lien',
          'item': j['item'],
          'url': 'https://maison.test/_cloud/l/jeton-lien',
          'expires': DateTime.now().add(Duration(days: j['days'] as int)).millisecondsSinceEpoch,
        };
      }
    } else if (path.startsWith('/_matrix/client/v3/rooms/') && path.contains('/state')) {
      final parts = path.split('/');
      final id = Uri.decodeComponent(parts[5]);
      final st = state[id];
      if (st == null) {
        status = 404;
        out = {'errcode': 'M_FORBIDDEN'};
      } else if (req.method == 'PUT') {
        st['${Uri.decodeComponent(parts[7])}|${Uri.decodeComponent(parts[8])}'] = Map<String, dynamic>.from(jsonDecode(body) as Map);
        out = {'event_id': '\$etat${requests.length}'};
      } else {
        out = [
          for (final e in st.entries)
            {'type': e.key.split('|').first, 'state_key': e.key.split('|').last, 'content': e.value}
        ];
      }
    } else if (path.startsWith('/_synapse/admin/')) {
      status = 404;
      out = {'errcode': 'M_UNRECOGNIZED'};
    } else if (path == '/_matrix/media/v3/upload') {
      uploads.add(raw.length);
      out = {'content_uri': 'mxc://test.local/envoi${requests.length}'};
    } else if (path.startsWith('/_bridge/') && path.contains('/v3/create_dm/')) {
      final net = path.split('/')[2], number = Uri.decodeComponent(path.split('/').last);
      if (dmNetworks[number]?.contains(net) ?? false) {
        final id = '!$net${number.substring(1)}:test.local';
        invite(id, protocol: net, people: {'@${net}_${number.substring(1)}:test.local': number});
        out = {'dm_room_mxid': id};
      } else {
        status = 404;
        out = {'errcode': 'M_NOT_FOUND', 'error': 'inconnu'};
      }
    } else if (path.startsWith('/_bridge/') && path.contains('/v3/login/')) {
      if (path.endsWith('/v3/login/flows')) {
        out = {
          'flows': [
            {'id': 'messenger', 'name': 'Messenger'}
          ]
        };
      } else {
        if (path.contains('/v3/login/step/') && body.isNotEmpty) bridgeAnswers.add(Map<String, dynamic>.from(jsonDecode(body) as Map));
        out = bridgeSteps.isEmpty ? {'type': 'complete'} : bridgeSteps.removeAt(0);
      }
    } else if (path == '/_matrix/client/v3/login') {
      final j = jsonDecode(body) as Map;
      if (j['password'] != 'pw') {
        status = 403;
        out = {'errcode': 'M_FORBIDDEN', 'error': 'mauvais mot de passe'};
      } else {
        out = {'access_token': 'jeton', 'user_id': me, 'device_id': 'TEST'};
      }
    } else if (path == '/_matrix/client/v3/sync') {
      syncSince.add(req.uri.queryParameters['since']);
      out = await _sync(req.uri.queryParameters['since']);
    } else if (path.contains('/typing/')) {
      final parts = path.split('/');
      typingSent[Uri.decodeComponent(parts[5])] = (jsonDecode(body) as Map)['typing'] == true;
    } else if (path.contains('/receipt/m.read/') || path.contains('/receipt/m.read.private/')) {
      if (failReceipts) {
        status = 502;
      } else {
        final parts = path.split('/');
        (path.contains('.private/') ? privateReceipts : receipts)[Uri.decodeComponent(parts[5])] =
            Uri.decodeComponent(parts.last);
      }
    } else if (path.contains('/account_data/')) {
      final type = Uri.decodeComponent(path.split('/').last);
      if (req.method == 'PUT' && failAccountWrites) {
        status = 502;
      } else if (req.method == 'PUT') {
        accountData[type] = Map<String, dynamic>.from(jsonDecode(body));
      } else if (accountData[type] != null) {
        out = accountData[type];
      } else {
        status = 404;
        out = {'errcode': 'M_NOT_FOUND'};
      }
    } else if (path == '/_matrix/client/v3/search') {
      out = {
        'search_categories': {
          'room_events': {
            'results': [for (final r in searchResults) {'result': r}]
          }
        }
      };
    } else if (path.contains('/send/') && failSends) {
      status = 502;
    } else if (path.contains('/send/')) {
      sent.add({...Map<String, dynamic>.from(jsonDecode(body)), '_path': path});
      out = {'event_id': '\$envoye${DateTime.now().microsecondsSinceEpoch}'};
    } else if (path.startsWith('/_matrix/client/v3/join/')) {
      final id = Uri.decodeComponent(path.split('/').last);
      if (failJoins > 0) {
        failJoins--;
        status = 502;
      } else if (_invited.containsKey(id)) {
        joined.add(id);
        final room = _invited.remove(id)!;
        rooms[id] = room;
        _pending.add({
          'rooms': {
            'join': {id: room}
          }
        });
        _wake?.complete();
        _wake = null;
        out = {'room_id': id};
      } else {
        status = 404;
        out = {'errcode': 'M_NOT_FOUND'};
      }
    } else if (path.endsWith('/messages')) {
      final id = Uri.decodeComponent(path.split('/')[5]);
      final last = latestEvent[id];
      final q = req.uri.queryParameters;
      if (failMessages) {
        status = 502;
      } else if (history[id] != null) {
        final media = (jsonDecode(q['filter'] ?? '{}') as Map)['contains_url'] == true;
        final all = [for (final e in history[id]!) if (!media || (e['content'] as Map)['url'] != null) e];
        final from = int.tryParse(q['from'] ?? '') ?? 0;
        final to = (from + 5).clamp(0, all.length); // petites pages : plusieurs allers-retours
        out = {'chunk': all.sublist(from, to), 'start': '$from', if (to < all.length) 'end': '$to'};
      } else {
        out = {
        'chunk': [
          if (last != null) {'type': 'm.reaction', 'event_id': last, 'sender': '@x:test.local', 'content': {}}
        ],
        'start': 'debut'
        };
      }
    }
    req.response.statusCode = status;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(out));
    await req.response.close();
  }

  static Object? _tryJson(String s) {
    try {
      return jsonDecode(s);
    } catch (_) {
      return null;
    }
  }

  static bool _hasFloat(Object? v) {
    if (v is double) return true;
    if (v is Map) return v.values.any(_hasFloat);
    if (v is List) return v.any(_hasFloat);
    return false;
  }

  /// Le serveur renvoie un salon dans la synchro (ex. le salon du Cloud vu depuis un autre appareil).
  void pushRoom(String id, Map<String, dynamic> room) {
    _pending.add({
      'rooms': {
        'join': {id: room}
      }
    });
    _wake?.complete();
    _wake = null;
  }

  Future<Map<String, dynamic>> _sync(String? since) async {
    if (since == null) {
      return {
        'next_batch': 's${++_batch}',
        'rooms': {'join': rooms},
      };
    }
    if (_pending.isEmpty) {
      _wake = Completer<void>();
      await Future.any([_wake!.future, Future.delayed(const Duration(milliseconds: 60))]);
    }
    final next = _pending.isEmpty ? <String, dynamic>{} : _pending.removeAt(0);
    return {'next_batch': 's${++_batch}', ...next};
  }
}
