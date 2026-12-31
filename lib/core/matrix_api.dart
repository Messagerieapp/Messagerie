import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class MatrixException implements Exception {
  final int status;
  final String errcode;
  final String message;
  final Map<String, dynamic> data; // réponse complète (ex. session d'authentification)
  MatrixException(this.status, this.errcode, this.message, [this.data = const {}]);
  @override
  String toString() => message.isNotEmpty ? message : 'Erreur $status ($errcode)';
}

/// Client Matrix minimal (API REST client-serveur), sans dépendance lourde.
class MatrixApi {
  String homeserver; // ex. https://mon-serveur.exemple
  String? accessToken;
  String? userId;
  String? deviceId;
  final http.Client _http = http.Client();

  MatrixApi(this.homeserver, {this.accessToken, this.userId, this.deviceId});

  Map<String, String> get authHeaders => {
        if (accessToken != null) 'Authorization': 'Bearer $accessToken',
      };

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = homeserver.endsWith('/') ? homeserver.substring(0, homeserver.length - 1) : homeserver;
    return Uri.parse('$base$path').replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> _request(String method, String path,
      {Map<String, String>? query, Object? body, Duration timeout = const Duration(seconds: 30)}) async {
    final req = http.Request(method, _uri(path, query));
    req.headers.addAll(authHeaders);
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final streamed = await _http.send(req).timeout(timeout);
    final res = await http.Response.fromStream(streamed);
    return _decode(res);
  }

  Map<String, dynamic> _decode(http.Response res) {
    Map<String, dynamic> json = {};
    if (res.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        if (decoded is Map<String, dynamic>) json = decoded;
      } catch (_) {}
    }
    if (res.statusCode >= 400) {
      throw MatrixException(res.statusCode, json['errcode']?.toString() ?? '', json['error']?.toString() ?? '', json);
    }
    return json;
  }

  static String normalizeHomeserver(String input) {
    var s = input.trim();
    if (s.isEmpty) return s;
    if (!s.startsWith('http://') && !s.startsWith('https://')) s = 'https://$s';
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  static String _enc(String s) => Uri.encodeComponent(s);

  // ---------- Compte ----------

  /// Connexion par mot de passe. [deviceName] sert à reconnaître la session (ex. l'accès IA).
  Future<void> login(String user, String password, {String deviceName = 'Appli Messagerie'}) async {
    final res = await _request('POST', '/_matrix/client/v3/login', body: {
      'type': 'm.login.password',
      'identifier': {'type': 'm.id.user', 'user': user.trim()},
      'password': password,
      'initial_device_display_name': deviceName,
    });
    accessToken = res['access_token'] as String?;
    userId = res['user_id'] as String?;
    deviceId = res['device_id'] as String?;
  }

  Future<void> logout() async {
    try {
      await _request('POST', '/_matrix/client/v3/logout', body: {});
    } catch (_) {}
    accessToken = null;
  }

  Future<List<Map<String, dynamic>>> devices() async {
    final res = await _request('GET', '/_matrix/client/v3/devices');
    return List<Map<String, dynamic>>.from(res['devices'] ?? const []);
  }

  /// Change mon mot de passe (l'ancien est exigé). Les autres appareils restent connectés.
  Future<void> changePassword(String oldPassword, String newPassword) async {
    final body = <String, dynamic>{'new_password': newPassword, 'logout_devices': false};
    String? session;
    try {
      await _request('POST', '/_matrix/client/v3/account/password', body: body);
      return;
    } on MatrixException catch (e) {
      if (e.status != 401) rethrow;
      session = e.data['session'] as String?;
    }
    await _request('POST', '/_matrix/client/v3/account/password', body: {
      ...body,
      'auth': {
        'type': 'm.login.password',
        'identifier': {'type': 'm.id.user', 'user': userId},
        'password': oldPassword,
        if (session != null) 'session': session,
      },
    });
  }

  // ---------- E-mail de secours (mot de passe oublié) ----------

  /// 128 bits de hasard, octet par octet : sur le web, `1 << 32` vaut 0 et nextInt(0) plante (écran gris).
  static String clientSecret() {
    final r = Random.secure();
    return 'cs${[for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
  }

  /// Le serveur envoie un e-mail avec un lien à ouvrir. [kind] : 'add' (relier un e-mail) ou 'reset' (mot de passe oublié).
  Future<String> requestEmailLink(String kind, String email, String secret, {int attempt = 1}) async {
    final path = kind == 'reset' ? '/_matrix/client/v3/account/password/email/requestToken' : '/_matrix/client/v3/account/3pid/email/requestToken';
    final r = await _request('POST', path, body: {'client_secret': secret, 'email': email.trim(), 'send_attempt': attempt});
    return r['sid'] as String;
  }

  Future<List<String>> myEmails() async {
    final r = await _request('GET', '/_matrix/client/v3/account/3pid');
    return [
      for (final t in (r['threepids'] as List? ?? const []))
        if (t is Map && t['medium'] == 'email') '${t['address']}'
    ];
  }

  /// Relie l'e-mail une fois le lien ouvert (le mot de passe est exigé par le serveur).
  Future<void> addEmail(String sid, String secret, String password) async {
    final body = <String, dynamic>{'sid': sid, 'client_secret': secret};
    String? session;
    try {
      await _request('POST', '/_matrix/client/v3/account/3pid/add', body: body);
      return;
    } on MatrixException catch (e) {
      if (e.status != 401 || e.data['flows'] == null) rethrow;
      session = e.data['session'] as String?;
    }
    await _request('POST', '/_matrix/client/v3/account/3pid/add', body: {
      ...body,
      'auth': {
        'type': 'm.login.password',
        'identifier': {'type': 'm.id.user', 'user': userId},
        'password': password,
        if (session != null) 'session': session,
      },
    });
  }

  Future<void> removeEmail(String email) async {
    await _request('POST', '/_matrix/client/v3/account/3pid/delete', body: {'medium': 'email', 'address': email});
  }

  /// Nouveau mot de passe après avoir ouvert le lien reçu par e-mail (sans être connecté).
  Future<void> resetPasswordByEmail(String sid, String secret, String newPassword) async {
    await _request('POST', '/_matrix/client/v3/account/password', body: {
      'new_password': newPassword,
      'logout_devices': false,
      'auth': {
        'type': 'm.login.email.identity',
        'threepid_creds': {'sid': sid, 'client_secret': secret},
        'threepidCreds': {'sid': sid, 'client_secret': secret},
      },
    });
  }

  /// Supprime une session (demande le mot de passe, exigé par le serveur).
  Future<void> deleteDevice(String deviceId, String password) async {
    try {
      await _request('DELETE', '/_matrix/client/v3/devices/${_enc(deviceId)}', body: {});
    } on MatrixException catch (e) {
      if (e.status != 401) rethrow;
      await _request('DELETE', '/_matrix/client/v3/devices/${_enc(deviceId)}', body: {
        'auth': {
          'type': 'm.login.password',
          'identifier': {'type': 'm.id.user', 'user': userId},
          'password': password,
        }
      });
    }
  }

  /// Inscription avec un jeton d'invitation (aucun compte externe, aucune adresse e-mail).
  Future<void> register(String username, String password, String inviteToken,
      {String deviceName = 'Appli Messagerie'}) async {
    final body = <String, dynamic>{
      'username': username.trim().toLowerCase(),
      'password': password,
      'initial_device_display_name': deviceName,
    };
    Map<String, dynamic>? res;
    String? session;
    for (var i = 0; i < 4; i++) {
      final req = http.Request('POST', _uri('/_matrix/client/v3/register'));
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
      final r = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 30)));
      final j = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      if (r.statusCode == 200) {
        res = j;
        break;
      }
      if (r.statusCode != 401 || j['flows'] == null) {
        throw MatrixException(r.statusCode, j['errcode']?.toString() ?? '', j['error']?.toString() ?? '');
      }
      session = j['session'] as String? ?? session;
      final done = List<String>.from(j['completed'] ?? const []);
      final flows = List<Map>.from(j['flows']);
      final flow = flows.firstWhere(
          (f) => List<String>.from(f['stages']).every((st) => const ['m.login.registration_token', 'm.login.dummy'].contains(st)),
          orElse: () => flows.first);
      final next = List<String>.from(flow['stages']).firstWhere((st) => !done.contains(st), orElse: () => 'm.login.dummy');
      body['auth'] = {
        'type': next,
        'session': session,
        if (next == 'm.login.registration_token') 'token': inviteToken.trim(),
      };
    }
    if (res == null) throw MatrixException(400, 'M_UNKNOWN', 'Inscription impossible');
    accessToken = res['access_token'] as String?;
    userId = res['user_id'] as String?;
    deviceId = res['device_id'] as String?;
  }

  Future<bool> usernameAvailable(String username) async {
    try {
      final r = await _request('GET', '/_matrix/client/v3/register/available', query: {'username': username.trim().toLowerCase()});
      return r['available'] == true;
    } on MatrixException catch (e) {
      if (e.errcode == 'M_USER_IN_USE') return false;
      rethrow;
    }
  }

  Future<void> setDisplayName(String name) async {
    await _request('PUT', '/_matrix/client/v3/profile/${_enc(userId!)}/displayname', body: {'displayname': name});
  }

  // ---------- Administration (compte administrateur seulement) ----------

  Future<bool> isAdmin() async {
    try {
      final r = await _request('GET', '/_synapse/admin/v1/users/${_enc(userId!)}/admin');
      return r['admin'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Crée une invitation à usage unique, valable 7 jours.
  Future<String> createInvite() async {
    final r = await _request('POST', '/_synapse/admin/v1/registration_tokens/new', body: {
      'uses_allowed': 1,
      'expiry_time': DateTime.now().add(const Duration(days: 7)).millisecondsSinceEpoch,
      'length': 8,
    });
    return r['token'] as String;
  }

  static final _bridgeAccount = RegExp(
      r'^(whatsapp|gmessages|meta|facebook|messenger|instagram|signal|telegram|slack|twitter|bluesky|linkedin|discord|googlechat|gvoice)(_|bot$)');

  /// Compte créé par une passerelle (un contact WhatsApp, un robot de réseau…) : pas une personne inscrite.
  static bool isBridgeAccount(Map<String, dynamic> u) {
    final id = '${u['name']}';
    final local = id.split(':').first;
    return u['appservice_id'] != null || _bridgeAccount.hasMatch(local.startsWith('@') ? local.substring(1) : local);
  }

  /// Toutes les personnes inscrites sur le serveur, comptes bloqués compris.
  /// Les passerelles créent un compte par contact (plus d'un millier) : on lit donc toutes les pages.
  Future<List<Map<String, dynamic>>> listUsers() async {
    final out = <String, Map<String, dynamic>>{};
    String? from;
    do {
      final r = await _request('GET', '/_synapse/admin/v2/users', query: {
        'guests': 'false',
        'deactivated': 'false',
        'locked': 'true', // sans quoi le serveur cache les comptes bloqués
        'limit': '500',
        if (from != null) 'from': from,
      });
      for (final u in List<Map<String, dynamic>>.from(r['users'] ?? const [])) {
        if (u['name'] is! String || u['is_guest'] == true || u['is_guest'] == 1 || u['user_type'] != null) continue;
        if (!isBridgeAccount(u)) out[u['name'] as String] = u;
      }
      final next = r['next_token']?.toString();
      if (next == from) break;
      from = next;
    } while (from != null);
    return out.values.toList();
  }

  Future<void> _editUser(String user, Map<String, dynamic> change) =>
      _request('PUT', '/_synapse/admin/v2/users/${_enc(user)}', body: change);

  Future<void> renameUser(String user, String name) => _editUser(user, {'displayname': name.trim()});

  /// Bloque ou débloque un compte : rien n'est effacé, la personne ne peut simplement plus s'en servir.
  Future<void> lockUser(String user, bool locked) => _editUser(user, {'locked': locked});

  /// Déconnecte tous les appareils d'une personne. Renvoie leur nombre.
  Future<int> disconnectUser(String user) async {
    final r = await _request('GET', '/_synapse/admin/v2/users/${_enc(user)}/devices');
    final ids = [
      for (final d in List<Map<String, dynamic>>.from(r['devices'] ?? const [])) d['device_id'] as String
    ];
    if (ids.isNotEmpty) {
      await _request('POST', '/_synapse/admin/v2/users/${_enc(user)}/delete_devices', body: {'devices': ids});
    }
    return ids.length;
  }

  /// Ferme définitivement un compte (l'identifiant ne pourra plus servir).
  Future<void> deleteUser(String user) =>
      _request('POST', '/_synapse/admin/v1/deactivate/${_enc(user)}', body: {'erase': false});

  /// Crée directement le compte d'une personne (administrateur seulement), jamais administrateur.
  /// Refuse si l'identifiant existe déjà (un compte existant n'est jamais modifié ici).
  Future<String> createUser(String localpart, String password, {String? displayName}) async {
    final domain = userId!.split(':').skip(1).join(':');
    final id = '@$localpart:$domain';
    var exists = true;
    try {
      await _request('GET', '/_synapse/admin/v2/users/${_enc(id)}');
    } on MatrixException catch (e) {
      if (e.status == 404) exists = false;
      if (e.status != 404) rethrow;
    }
    if (exists) throw MatrixException(409, 'M_USER_IN_USE', 'Identifiant déjà pris');
    await _request('PUT', '/_synapse/admin/v2/users/${_enc(id)}', body: {
      'password': password,
      'admin': false,
      'deactivated': false,
      if (displayName != null && displayName.trim().isNotEmpty) 'displayname': displayName.trim(),
    });
    return id;
  }

  Future<void> resetPassword(String user, String newPassword) async {
    await _request('POST', '/_synapse/admin/v1/reset_password/${_enc(user)}',
        body: {'new_password': newPassword, 'logout_devices': false});
  }

  // ---------- Passerelles (API de connexion des réseaux) ----------

  /// Appel à l'API de connexion d'une passerelle (WhatsApp, Messenger…), exposée sous /_bridge/<nom>/.
  Future<Map<String, dynamic>> bridge(String bridge, String method, String path,
      {Object? body, Duration timeout = const Duration(seconds: 40)}) {
    // mautrix bridgev2 : avec un jeton Matrix, le paramètre user_id est obligatoire (sinon 401)
    final q = path.contains('?') ? Uri.parse(path).queryParameters : <String, String>{};
    final clean = path.split('?').first;
    return _request(method, '/_bridge/$bridge/_matrix/provision$clean',
        query: {...q, if (userId != null) 'user_id': userId!}, body: body, timeout: timeout);
  }

  // ---------- Synchronisation et lecture ----------

  Future<Map<String, dynamic>> sync({String? since, int timeoutMs = 30000}) {
    final filter = jsonEncode({
      'room': {
        'timeline': {'limit': since == null ? 20 : 50},
        'state': {'lazy_load_members': true},
        'ephemeral': {'types': ['m.receipt', 'm.typing']}, // accusés de lecture (« Lu ») et « écrit… »
      },
      'presence': {'not_types': ['*']},
    });
    return _request('GET', '/_matrix/client/v3/sync',
        query: {
          'filter': filter,
          if (since != null) 'since': since,
          'timeout': since == null ? '0' : '$timeoutMs',
        },
        timeout: Duration(milliseconds: timeoutMs + 30000));
  }

  Future<Map<String, dynamic>> messages(String roomId, {String? from, int limit = 40, bool mediaOnly = false}) {
    return _request('GET', '/_matrix/client/v3/rooms/${_enc(roomId)}/messages', query: {
      'dir': 'b',
      'limit': '$limit',
      if (from != null) 'from': from,
      'filter': jsonEncode({
        'lazy_load_members': true,
        // seulement ce qui porte un fichier (photos…) : le serveur saute tous les messages de texte
        if (mediaOnly) ...{
          'types': ['m.room.message', 'm.sticker'],
          'contains_url': true,
        },
      }),
    });
  }

  /// Modifications (m.replace) d'un message, la plus récente en premier.
  Future<Map<String, dynamic>> edits(String roomId, String eventId) => _request(
      'GET', '/_matrix/client/v1/rooms/${_enc(roomId)}/relations/${_enc(eventId)}/m.replace',
      query: {'dir': 'b', 'limit': '5'});

  /// Recherche plein texte côté serveur, dans toutes les conversations.
  Future<List<Map<String, dynamic>>> search(String term) async {
    final res = await _request('POST', '/_matrix/client/v3/search', body: {
      'search_categories': {
        'room_events': {
          'search_term': term,
          'order_by': 'recent',
          'filter': {'limit': 60},
        }
      }
    });
    final results = res['search_categories']?['room_events']?['results'];
    if (results is! List) return const [];
    return [
      for (final r in results)
        if (r is Map && r['result'] is Map) Map<String, dynamic>.from(r['result'])
    ];
  }

  // ---------- Envoi ----------

  static String txnId() => '${DateTime.now().millisecondsSinceEpoch}${Random().nextInt(1 << 30)}';

  /// Nom du salon (les ponts le reportent sur le groupe d'origine quand le réseau l'accepte).
  Future<void> setRoomName(String roomId, String name) async {
    await _request('PUT', '/_matrix/client/v3/rooms/${_enc(roomId)}/state/m.room.name', body: {'name': name});
  }

  /// « En train d'écrire » (les passerelles le relaient à WhatsApp, Signal, Messenger…).
  Future<void> setTyping(String roomId, bool typing, {int timeoutMs = 8000}) async {
    await _request('PUT', '/_matrix/client/v3/rooms/${_enc(roomId)}/typing/${_enc(userId ?? '')}',
        body: {'typing': typing, if (typing) 'timeout': timeoutMs});
  }

  /// Un évènement précis (contenu d'origine d'un message, pour le transférer tel quel).
  Future<Map<String, dynamic>> getEvent(String roomId, String eventId) =>
      _request('GET', '/_matrix/client/v3/rooms/${_enc(roomId)}/event/${_enc(eventId)}');

  Future<String> sendEvent(String roomId, String type, Map<String, dynamic> content, {String? txnId}) async {
    final res = await _request(
        'PUT', '/_matrix/client/v3/rooms/${_enc(roomId)}/send/${_enc(type)}/${txnId ?? MatrixApi.txnId()}',
        body: content);
    return res['event_id'] as String;
  }

  /// Tout l'état d'un salon (Cloud : fichiers, dossiers et listes y sont rangés en évènements d'état).
  Future<List<Map<String, dynamic>>> roomState(String roomId) async {
    final req = http.Request('GET', _uri('/_matrix/client/v3/rooms/${_enc(roomId)}/state'));
    req.headers.addAll(authHeaders);
    final res = await http.Response.fromStream(await _http.send(req).timeout(const Duration(seconds: 30)));
    if (res.statusCode >= 400) _decode(res);
    final list = jsonDecode(utf8.decode(res.bodyBytes));
    return [for (final e in (list is List ? list : const [])) if (e is Map<String, dynamic>) e];
  }

  Future<void> putState(String roomId, String type, String stateKey, Map<String, dynamic> content) async {
    await _request('PUT', '/_matrix/client/v3/rooms/${_enc(roomId)}/state/${_enc(type)}/${_enc(stateKey)}', body: content);
  }

  /// Réponse JSON d'un petit service de la maison (ex. /_cloud/espace), avec le jeton du compte.
  Future<Map<String, dynamic>> getJson(String path, {Map<String, String>? query}) =>
      _request('GET', path, query: query, timeout: const Duration(seconds: 10));
  Future<Map<String, dynamic>> postJson(String path, Map<String, dynamic> body, {Duration timeout = const Duration(seconds: 20)}) =>
      _request('POST', path, body: body, timeout: timeout);
  Future<Map<String, dynamic>> deleteJson(String path) => _request('DELETE', path, timeout: const Duration(seconds: 20));

  /// Supprime un fichier du disque du serveur (administrateur seulement).
  Future<void> adminDeleteMedia(String mxc) async {
    final parts = mxc.replaceFirst('mxc://', '').split('/');
    if (parts.length < 2) return;
    await _request('DELETE', '/_synapse/admin/v1/media/${_enc(parts[0])}/${_enc(parts[1])}');
  }

  Future<String> createRoom(Map<String, dynamic> body) async {
    final r = await _request('POST', '/_matrix/client/v3/createRoom', body: body);
    return r['room_id'] as String;
  }

  Future<void> redact(String roomId, String eventId, {String? reason}) async {
    await _request('PUT',
        '/_matrix/client/v3/rooms/${_enc(roomId)}/redact/${_enc(eventId)}/${MatrixApi.txnId()}',
        body: {if (reason != null) 'reason': reason});
  }

  /// Accusé de lecture. Renvoie faux en cas d'échec (hors ligne…) : l'appli réessaie à la synchro suivante.
  Future<bool> sendReadReceipt(String roomId, String eventId) async {
    try {
      await _request('POST', '/_matrix/client/v3/rooms/${_enc(roomId)}/receipt/m.read/${_enc(eventId)}', body: {});
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Accusé de lecture privé (non transmis aux réseaux) : remet le compteur de la conversation à zéro
  /// sans prévenir l'autre personne. Sert pour une réaction, qui ne doit pas laisser la conversation en non lu.
  Future<bool> sendPrivateReceipt(String roomId, String eventId) async {
    try {
      await _request('POST', '/_matrix/client/v3/rooms/${_enc(roomId)}/receipt/m.read.private/${_enc(eventId)}', body: {});
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Accepte une invitation (salon créé par une passerelle, un proche…).
  Future<void> joinRoom(String roomId) async {
    await _request('POST', '/_matrix/client/v3/join/${_enc(roomId)}', body: {});
  }

  Future<void> inviteUser(String roomId, String userId) async {
    await _request('POST', '/_matrix/client/v3/rooms/${_enc(roomId)}/invite', body: {'user_id': userId});
  }

  Future<void> kickUser(String roomId, String userId, {String? reason}) async {
    await _request('POST', '/_matrix/client/v3/rooms/${_enc(roomId)}/kick',
        body: {'user_id': userId, if (reason != null) 'reason': reason});
  }

  /// Profil public d'un compte (nom affiché) ; erreur 404 si le compte n'existe pas.
  Future<Map<String, dynamic>> profile(String userId) => _request('GET', '/_matrix/client/v3/profile/${_enc(userId)}');

  /// Annuaire du serveur (comptes avec qui je partage un salon, ou tous selon le serveur).
  Future<List<Map<String, dynamic>>> searchUsers(String term) async {
    final r = await _request('POST', '/_matrix/client/v3/user_directory/search', body: {'search_term': term, 'limit': 30});
    return [for (final u in (r['results'] is List ? r['results'] as List : const [])) if (u is Map<String, dynamic>) u];
  }

  Future<void> leaveAndForget(String roomId) async {
    await _request('POST', '/_matrix/client/v3/rooms/${_enc(roomId)}/leave', body: {});
    try {
      await _request('POST', '/_matrix/client/v3/rooms/${_enc(roomId)}/forget', body: {});
    } catch (_) {}
  }

  // ---------- Données de compte (réglages partagés entre appareils) ----------

  Future<void> setRoomAccountData(String roomId, String type, Map<String, dynamic> content) async {
    await _request('PUT', '/_matrix/client/v3/user/${_enc(userId!)}/rooms/${_enc(roomId)}/account_data/${_enc(type)}',
        body: content);
  }

  Future<void> setAccountData(String type, Map<String, dynamic> content) async {
    await _request('PUT', '/_matrix/client/v3/user/${_enc(userId!)}/account_data/${_enc(type)}', body: content);
  }

  /// Aperçu d'un lien (titre, image) calculé par le serveur Matrix, si l'aperçu y est activé.
  Future<Map<String, dynamic>> previewUrl(String url) async {
    try {
      return await _request('GET', '/_matrix/client/v1/media/preview_url', query: {'url': url}, timeout: const Duration(seconds: 15));
    } on MatrixException catch (e) {
      if (e.status != 404 && e.status != 400) rethrow;
      return await _request('GET', '/_matrix/media/v3/preview_url', query: {'url': url}, timeout: const Duration(seconds: 15));
    }
  }

  /// GET JSON sans authentification (oEmbed YouTube, TikTok…).
  Future<Map<String, dynamic>?> getPublicJson(Uri uri) async {
    try {
      final res = await _http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final d = jsonDecode(utf8.decode(res.bodyBytes));
      return d is Map<String, dynamic> ? d : null;
    } catch (_) {
      return null;
    }
  }

  /// Page HTML brute (hors web : pas de restriction CORS), pour lire les balises og:.
  Future<String?> getPublicHtml(Uri uri, {String? userAgent}) async {
    try {
      final res = await _http.get(uri, headers: {
        'User-Agent': userAgent ?? 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130 Mobile Safari/537.36',
        'Accept-Language': 'fr-FR,fr;q=0.9',
      }).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final bytes = res.bodyBytes.length > 400000 ? res.bodyBytes.sublist(0, 400000) : res.bodyBytes;
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> getAccountData(String type) async {
    try {
      return await _request('GET', '/_matrix/client/v3/user/${_enc(userId!)}/account_data/${_enc(type)}');
    } on MatrixException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  // ---------- Médias ----------

  Future<String> upload(Uint8List bytes, String contentType, String filename) async {
    final res = await _http
        .post(_uri('/_matrix/media/v3/upload', {'filename': filename}),
            headers: {...authHeaders, 'Content-Type': contentType}, body: bytes)
        .timeout(Duration(seconds: max(180, bytes.length ~/ (50 * 1024))));
    return _decode(res)['content_uri'] as String;
  }

  /// Envoi d'un gros fichier (vidéo, photo d'origine…) sans le charger en mémoire : lu morceau par morceau,
  /// avec l'avancement. Pas de limite de taille côté appli ; le délai grandit avec la taille.
  Future<String> uploadStream(Stream<List<int>> data, int length, String contentType, String filename,
      {void Function(double)? onProgress}) async {
    var sent = 0;
    var last = -1;
    // Le fichier est lu au rythme où il part sur le réseau (contre-pression) : jamais en entier en mémoire,
    // et l'avancement suit le vrai envoi. (Avant : tout le fichier était lu d'un coup dans un tampon →
    // mémoire saturée pour une grosse vidéo, et 100 % affiché tout de suite.)
    final body = data.map((chunk) {
      sent += chunk.length;
      final pct = length == 0 ? 100 : (sent * 100 ~/ length);
      if (pct != last) {
        last = pct;
        onProgress?.call(pct / 100);
      }
      return chunk;
    });
    final req = _UploadRequest('POST', _uri('/_matrix/media/v3/upload', {'filename': filename}), body);
    req.headers.addAll({...authHeaders, 'Content-Type': contentType});
    req.contentLength = length;
    // au moins 3 min, et de quoi passer à 50 Ko/s (connexion mobile faible)
    final timeout = Duration(seconds: max(180, length ~/ (50 * 1024)));
    final streamed = await _http.send(req).timeout(timeout);
    final res = await http.Response.fromStream(streamed).timeout(timeout);
    return _decode(res)['content_uri'] as String;
  }

  /// Taille maximale d'un envoi acceptée par le serveur (null = inconnue).
  Future<int?> maxUploadSize() async {
    try {
      final r = await _request('GET', '/_matrix/client/v1/media/config');
      return (r['m.upload.size'] as num?)?.toInt();
    } catch (_) {
      try {
        final r = await _request('GET', '/_matrix/media/v3/config');
        return (r['m.upload.size'] as num?)?.toInt();
      } catch (_) {
        return null;
      }
    }
  }

  Future<Uint8List> download(String mxc) async {
    final url = mediaUrl(mxc);
    if (url == null) throw MatrixException(400, 'M_INVALID', 'Média invalide');
    final res = await _http.get(Uri.parse(url), headers: authHeaders).timeout(const Duration(minutes: 30));
    if (res.statusCode >= 400) throw MatrixException(res.statusCode, '', 'Téléchargement impossible');
    return res.bodyBytes;
  }

  /// Téléchargement en flux (gros fichiers : vidéo…) : jamais tout en mémoire. Taille annoncée si connue.
  Future<(Stream<List<int>>, int?)> downloadStream(String mxc) async {
    final url = mediaUrl(mxc);
    if (url == null) throw MatrixException(400, 'M_INVALID', 'Média invalide');
    final req = http.Request('GET', Uri.parse(url))..headers.addAll(authHeaders);
    final res = await _http.send(req).timeout(const Duration(minutes: 2));
    if (res.statusCode >= 400) {
      await res.stream.drain<void>();
      throw MatrixException(res.statusCode, '', 'Téléchargement impossible');
    }
    return (res.stream, res.contentLength);
  }

  /// URL authentifiée pour un mxc:// (images, avatars). À charger avec [authHeaders].
  String? mediaUrl(String? mxc, {int? thumbSize, bool scale = false}) {
    if (mxc == null || !mxc.startsWith('mxc://')) return null;
    final parts = mxc.substring(6).split('/');
    if (parts.length < 2) return null;
    if (scale) {
      // miniature proportionnée (pas recadrée), pré-générée par le serveur
      return _uri('/_matrix/client/v1/media/thumbnail/${parts[0]}/${parts[1]}',
          {'width': '800', 'height': '600', 'method': 'scale'}).toString();
    }
    if (thumbSize != null) {
      return _uri('/_matrix/client/v1/media/thumbnail/${parts[0]}/${parts[1]}',
          {'width': '$thumbSize', 'height': '$thumbSize', 'method': 'crop', 'animated': 'true'}).toString();
    }
    return _uri('/_matrix/client/v1/media/download/${parts[0]}/${parts[1]}').toString();
  }

  // ---------- Notifications (pusher HTTP vers une passerelle UnifiedPush) ----------

  Future<void> setPusher({
    required String pushkey,
    required String gatewayUrl,
    required String deviceName,
    bool remove = false,
    String? format,
  }) async {
    await _request('POST', '/_matrix/client/v3/pushers/set', body: {
      'kind': remove ? null : 'http',
      'app_id': 'fr.louis.messagerie',
      'pushkey': pushkey,
      'app_display_name': 'Messagerie',
      'device_display_name': deviceName,
      'lang': 'fr',
      'data': {'url': gatewayUrl, if (format != null) 'format': format},
      'append': false,
    });
  }

  /// Règle de notification du compte (ex. photos MMS annoncées par la passerelle SMS).
  Future<void> setPushRule(String kind, String ruleId, Map<String, dynamic> rule, {String? before}) async {
    await _request('PUT', '/_matrix/client/v3/pushrules/global/$kind/${Uri.encodeComponent(ruleId)}',
        query: {if (before != null) 'before': before}, body: rule);
  }

  /// Change seulement les actions d'une règle (y compris une règle par défaut du serveur, « .m.rule.… »).
  Future<void> setPushRuleActions(String kind, String ruleId, List<dynamic> actions) async {
    await _request('PUT', '/_matrix/client/v3/pushrules/global/$kind/${Uri.encodeComponent(ruleId)}/actions',
        body: {'actions': actions});
  }

  Future<void> deletePushRule(String kind, String ruleId) async {
    await _request('DELETE', '/_matrix/client/v3/pushrules/global/$kind/${Uri.encodeComponent(ruleId)}');
  }
}

/// Requête d'envoi dont le corps est un flux lu à la demande (contre-pression respectée).
class _UploadRequest extends http.BaseRequest {
  final Stream<List<int>> _body;
  _UploadRequest(super.method, super.url, this._body);

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_body);
  }
}
