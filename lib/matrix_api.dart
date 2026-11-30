import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

class MatrixException implements Exception {
  final int status;
  final String errcode;
  final String message;
  MatrixException(this.status, this.errcode, this.message);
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
    Map<String, dynamic> json = {};
    if (res.body.isNotEmpty) {
      try {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) json = decoded;
      } catch (_) {}
    }
    if (res.statusCode >= 400) {
      throw MatrixException(res.statusCode, json['errcode']?.toString() ?? '', json['error']?.toString() ?? '');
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

  Future<void> login(String user, String password) async {
    final res = await _request('POST', '/_matrix/client/v3/login', body: {
      'type': 'm.login.password',
      'identifier': {'type': 'm.id.user', 'user': user.trim()},
      'password': password,
      'initial_device_display_name': 'Appli Messagerie',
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

  Future<Map<String, dynamic>> sync({String? since, int timeoutMs = 30000}) {
    final filter = jsonEncode({
      'room': {
        'timeline': {'limit': since == null ? 15 : 50},
        'state': {'lazy_load_members': true},
        'ephemeral': {'not_types': ['*']},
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

  Future<Map<String, dynamic>> messages(String roomId, {String? from, int limit = 40}) {
    return _request('GET', '/_matrix/client/v3/rooms/${Uri.encodeComponent(roomId)}/messages', query: {
      'dir': 'b',
      'limit': '$limit',
      if (from != null) 'from': from,
      'filter': jsonEncode({'lazy_load_members': true}),
    });
  }

  String _txnId() => '${DateTime.now().millisecondsSinceEpoch}${Random().nextInt(1 << 30)}';

  Future<String> sendText(String roomId, String text, {String? txnId}) async {
    final res = await _request(
        'PUT',
        '/_matrix/client/v3/rooms/${Uri.encodeComponent(roomId)}/send/m.room.message/${txnId ?? _txnId()}',
        body: {'msgtype': 'm.text', 'body': text});
    return res['event_id'] as String;
  }

  Future<void> sendReadReceipt(String roomId, String eventId) async {
    try {
      await _request('POST',
          '/_matrix/client/v3/rooms/${Uri.encodeComponent(roomId)}/receipt/m.read/${Uri.encodeComponent(eventId)}',
          body: {});
    } catch (_) {}
  }

  Future<void> setAccountData(String type, Map<String, dynamic> content) async {
    await _request(
        'PUT', '/_matrix/client/v3/user/${Uri.encodeComponent(userId!)}/account_data/${Uri.encodeComponent(type)}',
        body: content);
  }

  /// URL authentifiée pour un mxc:// (images, avatars). À charger avec [authHeaders].
  String? mediaUrl(String? mxc, {int? thumbSize}) {
    if (mxc == null || !mxc.startsWith('mxc://')) return null;
    final parts = mxc.substring(6).split('/');
    if (parts.length < 2) return null;
    if (thumbSize != null) {
      return _uri('/_matrix/client/v1/media/thumbnail/${parts[0]}/${parts[1]}',
          {'width': '$thumbSize', 'height': '$thumbSize', 'method': 'crop'}).toString();
    }
    return _uri('/_matrix/client/v1/media/download/${parts[0]}/${parts[1]}').toString();
  }

  static String txnId() => '${DateTime.now().millisecondsSinceEpoch}${Random().nextInt(1 << 30)}';
}
