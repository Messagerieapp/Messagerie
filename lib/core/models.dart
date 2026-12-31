import 'package:flutter/material.dart';

/// Les réseaux reliés par les passerelles du serveur.
enum Network { whatsapp, messenger, instagram, sms, telegram, signal, discord, slack, twitter, bluesky, linkedin, snapchat, tiktok, matrix }

/// Couleurs de réseau personnalisées (Réglages → Apparence).
final Map<Network, Color> networkColorOverrides = {};

extension NetworkInfo on Network {
  String get label => switch (this) {
        Network.whatsapp => 'WhatsApp',
        Network.messenger => 'Messenger',
        Network.instagram => 'Instagram',
        Network.sms => 'SMS',
        Network.telegram => 'Telegram',
        Network.signal => 'Signal',
        Network.discord => 'Discord',
        Network.slack => 'Slack',
        Network.twitter => 'X',
        Network.bluesky => 'Bluesky',
        Network.linkedin => 'LinkedIn',
        Network.snapchat => 'Snapchat',
        Network.tiktok => 'TikTok',
        Network.matrix => 'Matrix',
      };
  /// Couleur du réseau : celle choisie dans les Réglages, sinon la couleur officielle.
  Color get color => networkColorOverrides[this] ?? defaultColor;
  Color get defaultColor => switch (this) {
        Network.whatsapp => const Color(0xFF25D366),
        Network.messenger => const Color(0xFF0A7CFF),
        Network.instagram => const Color(0xFFD62976),
        Network.sms => const Color(0xFF8E8E93),
        Network.telegram => const Color(0xFF27A7E7),
        Network.signal => const Color(0xFF3A76F0),
        Network.discord => const Color(0xFF5865F2),
        Network.slack => const Color(0xFF4A154B),
        Network.twitter => const Color(0xFF000000),
        Network.bluesky => const Color(0xFF1185FE),
        Network.linkedin => const Color(0xFF0A66C2),
        Network.snapchat => const Color(0xFFF7D000),
        Network.tiktok => const Color(0xFFFE2C55),
        Network.matrix => const Color(0xFF6B4FBB),
      };
  /// Réseaux sans passerelle possible : lus dans les notifications du téléphone (Android).
  bool get viaPhone => this == Network.snapchat || this == Network.tiktok;
  IconData get icon => switch (this) {
        Network.whatsapp => Icons.phone_in_talk_rounded,
        Network.messenger => Icons.bolt_rounded,
        Network.instagram => Icons.camera_alt_rounded,
        Network.sms => Icons.sms_rounded,
        Network.telegram => Icons.send_rounded,
        Network.signal => Icons.lock_rounded,
        Network.discord => Icons.sports_esports_rounded,
        Network.slack => Icons.tag_rounded,
        Network.twitter => Icons.alternate_email_rounded,
        Network.bluesky => Icons.cloud_rounded,
        Network.linkedin => Icons.work_rounded,
        Network.snapchat => Icons.chat_bubble_rounded,
        Network.tiktok => Icons.music_note_rounded,
        Network.matrix => Icons.forum_rounded,
      };
}

class Msg {
  String eventId;
  final String roomId;
  final String sender;
  final int ts;
  String body;
  final String msgtype; // m.text, m.image, m.audio, m.video, m.file, m.notice...
  String? mxc;
  String? mimetype;
  final int? durationMs;
  final bool voice;
  final String? replyTo;
  final bool mine;
  bool pending;
  bool failed;
  bool deleted;
  bool edited;
  final String? txnId;
  /// SMS écrit sur un autre appareil, que le téléphone doit encore envoyer.
  final bool smsToSend;
  /// Snapchat / TikTok écrit sur le PC : le téléphone doit encore l'envoyer (action « Répondre » de la notification).
  final bool relayPending;
  /// Dimensions de la photo (info.w / info.h), pour réserver la place.
  int? width;
  int? height;
  /// Vidéo : miniature (mxc) et légende envoyées par le réseau.
  String? thumb;
  String? caption;
  /// Aperçu de lien fourni par la passerelle (com.beeper.linkpreviews) : url, title, image, site.
  Map<String, String>? preview;
  /// Taille du fichier joint (info.size), si connue.
  int? size;
  /// Envoyé à plusieurs (section Mailing) : ne fait pas remonter la conversation sur l'accueil.
  bool mailing = false;
  /// Vidéo ou photo en train d'être allégée pour le réseau (avant l'envoi lui-même).
  bool preparing = false;
  /// Envoi en cours d'un gros fichier : avancement de 0 à 1 (null = inconnu).
  double? progress;

  Msg({
    required this.eventId,
    required this.roomId,
    required this.sender,
    required this.ts,
    required this.body,
    required this.msgtype,
    this.mxc,
    this.mimetype,
    this.durationMs,
    this.voice = false,
    this.replyTo,
    required this.mine,
    this.pending = false,
    this.failed = false,
    this.deleted = false,
    this.edited = false,
    this.txnId,
    this.smsToSend = false,
    this.relayPending = false,
    this.width,
    this.height,
    this.thumb,
    this.caption,
    this.preview,
    this.size,
  });

  bool get isImage => msgtype == 'm.image';
  bool get isAudio => msgtype == 'm.audio';

  Map<String, dynamic> toJson() => {
        'e': eventId,
        'r': roomId,
        's': sender,
        't': ts,
        'b': body,
        'm': msgtype,
        if (mxc != null) 'x': mxc,
        if (mimetype != null) 'mt': mimetype,
        if (durationMs != null) 'd': durationMs,
        if (voice) 'v': 1,
        if (replyTo != null) 'rt': replyTo,
        'me': mine ? 1 : 0,
        if (deleted) 'del': 1,
        if (edited) 'ed': 1,
        if (relayPending) 'rp': 1,
        if (mailing) 'gm': 1,
        if (thumb != null) 'th': thumb,
        if (size != null) 'sz': size,
        if (caption != null) 'ca': caption,
        if (preview != null) 'pv': preview,
      };

  static Msg fromJson(Map<String, dynamic> j) => Msg(
        eventId: j['e'],
        roomId: j['r'],
        sender: j['s'],
        ts: j['t'],
        body: j['b'],
        msgtype: j['m'],
        mxc: j['x'],
        mimetype: j['mt'],
        durationMs: j['d'],
        voice: j['v'] == 1,
        replyTo: j['rt'],
        mine: j['me'] == 1,
        deleted: j['del'] == 1,
        edited: j['ed'] == 1,
        relayPending: j['rp'] == 1,
        thumb: j['th'],
        size: j['sz'],
        caption: j['ca'],
        preview: j['pv'] is Map ? Map<String, String>.from((j['pv'] as Map).map((k, v) => MapEntry('$k', '$v'))) : null,
      )..mailing = j['gm'] == 1;
}

/// Une réaction (emoji) posée sur un message.
class Reaction {
  final String targetId;
  final String key;
  final String sender;
  Reaction(this.targetId, this.key, this.sender);
}

class RoomInfo {
  final String id;
  String? explicitName;
  String? canonicalAlias;
  String? avatarMxc;
  List<String> heroes = [];
  int joinedCount = 0;
  final Map<String, String> displayNames = {};
  final Map<String, String> memberAvatars = {};
  final Set<String> knownMembers = {};
  String? bridgeProtocol;
  String? bridgeChannelName; // ex. numéro complet
  String? bridgeChannel; // id de la conversation côté réseau (ex. numéro pour les SMS du téléphone)
  /// Type donné au salon à sa création (m.room.create) : '' = conversation ordinaire,
  /// 'fr.louis.messagerie.sharedlist' = liste partagée… null = pas encore connu (copie d'une ancienne version).
  String? createType;
  int unread = 0;
  /// Lu par l'autre personne : heure du dernier message lu (côté serveur) et heure de lecture.
  int othersReadMsgTs = 0;
  /// heure du dernier message que j'ai lu (ici ou sur le réseau d'origine) : rien avant ne notifie
  int myReadMsgTs = 0;
  int othersReadAt = 0;
  /// Lu par chaque personne (groupes) : identifiant -> [heure du dernier message lu, heure de lecture]
  final Map<String, List<int>> readBy = {};
  /// Qui écrit en ce moment (pas gardé sur le téléphone) et depuis quand on le sait
  List<String> typing = const [];
  int typingAt = 0;
  bool markedUnread = false; // « marquer comme non lu » (m.marked_unread, partagé entre appareils)
  /// Dernier évènement reçu dans la conversation, de n'importe quel type (réaction, modification,
  /// vote, avis…). Le serveur compte les non lus jusqu'à lui : « lu » doit aller jusque-là.
  String? lastEventId;
  List<Msg> timeline = [];
  String? prevBatch;
  bool hasMoreHistory = true;
  bool loadingHistory = false;

  /// id de l'évènement réaction -> réaction ; sert aussi à retirer une réaction supprimée.
  final Map<String, Reaction> reactions = {};

  RoomInfo(this.id);

  int get lastTs => timeline.isEmpty ? 0 : timeline.last.ts;

  /// Dernier message pour l'accueil : un envoi groupé (Mailing) resté sans réponse ne compte pas.
  Msg? get homeMsg {
    for (var i = timeline.length - 1; i >= 0; i--) {
      if (!timeline[i].mailing) return timeline[i];
    }
    return null;
  }

  /// Réactions d'un message : emoji -> {expéditeur -> id de la réaction}.
  Map<String, Map<String, String>> reactionsFor(String eventId) {
    final out = <String, Map<String, String>>{};
    reactions.forEach((rid, r) {
      if (r.targetId == eventId && !r.key.startsWith('poll:')) (out[r.key] ??= {})[r.sender] = rid;
    });
    return out;
  }

  /// Votes d'un sondage : réponse -> personnes qui l'ont cochée (gardés avec les réactions, clé « poll:<réponse> »).
  Map<String, Set<String>> pollVotes(String pollId) {
    final out = <String, Set<String>>{};
    reactions.forEach((_, r) {
      if (r.targetId == pollId && r.key.startsWith('poll:')) (out[r.key.substring(5)] ??= {}).add(r.sender);
    });
    return out;
  }

  /// Une personne revote : son vote précédent est remplacé (liste vide = vote retiré).
  void setPollVote(String pollId, String sender, List<String> answers, String eventId) {
    reactions.removeWhere((_, r) => r.targetId == pollId && r.sender == sender && r.key.startsWith('poll:'));
    for (var i = 0; i < answers.length; i++) {
      reactions['$eventId#$i'] = Reaction(pollId, 'poll:${answers[i]}', sender);
    }
  }

  Msg? findMsg(String eventId) {
    for (final m in timeline) {
      if (m.eventId == eventId) return m;
    }
    return null;
  }

  Map<String, dynamic> toJson() {
    final kept = timeline.where((m) => !m.pending && !m.failed).toList();
    // copie raccourcie : le repère d'historique ne vaut plus (il pointe avant les messages retirés) ;
    // sans repère, l'historique se recharge depuis le dernier message, sans trou
    final cropped = kept.length > 60;
    return {
        'id': id,
        if (explicitName != null) 'n': explicitName,
        if (canonicalAlias != null) 'a': canonicalAlias,
        if (avatarMxc != null) 'av': avatarMxc,
        'h': heroes,
        'j': joinedCount,
        'dn': displayNames,
        'ma': memberAvatars,
        'km': knownMembers.toList(),
        if (bridgeProtocol != null) 'bp': bridgeProtocol,
        if (bridgeChannel != null) 'bc': bridgeChannel,
        if (bridgeChannelName != null) 'bn': bridgeChannelName,
        if (createType != null) 'ct': createType,
        'u': unread,
        if (markedUnread) 'mu': 1,
        if (myReadMsgTs > 0) 'mr': myReadMsgTs,
        if (lastEventId != null) 'le': lastEventId,
        if (othersReadMsgTs > 0) 'or': othersReadMsgTs,
        if (othersReadAt > 0) 'oa': othersReadAt,
        if (readBy.isNotEmpty) 'rb': readBy,
        if (prevBatch != null && !cropped) 'pb': prevBatch,
        if (!hasMoreHistory && !cropped) 'nm': 1,
        'tl': kept.reversed.take(60).toList().reversed.map((m) => m.toJson()).toList(),
        're': {for (final e in reactions.entries) e.key: [e.value.targetId, e.value.key, e.value.sender]},
      };
  }

  static RoomInfo fromJson(Map<String, dynamic> j) {
    final r = RoomInfo(j['id'])
      ..explicitName = j['n']
      ..canonicalAlias = j['a']
      ..avatarMxc = j['av']
      ..heroes = List<String>.from(j['h'] ?? const [])
      ..joinedCount = j['j'] ?? 0
      ..bridgeProtocol = j['bp']
      ..unread = j['u'] ?? 0
      ..bridgeChannel = j['bc']
      ..bridgeChannelName = j['bn']
      ..createType = j['ct'] is String ? j['ct'] as String : null
      ..markedUnread = j['mu'] == 1
      ..myReadMsgTs = j['mr'] ?? 0
      ..lastEventId = j['le'] is String ? j['le'] as String : null
      ..othersReadMsgTs = j['or'] ?? 0
      ..othersReadAt = j['oa'] ?? 0
      ..hasMoreHistory = j['nm'] != 1
      ..prevBatch = j['pb'];
    (j['rb'] as Map? ?? const {}).forEach((k, v) {
      if (k is String && v is List && v.length == 2 && v[0] is int && v[1] is int) r.readBy[k] = [v[0] as int, v[1] as int];
    });
    r.displayNames.addAll(Map<String, String>.from(j['dn'] ?? const {}));
    r.memberAvatars.addAll(Map<String, String>.from(j['ma'] ?? const {}));
    r.knownMembers.addAll(List<String>.from(j['km'] ?? const []));
    r.timeline = [for (final m in (j['tl'] as List? ?? const [])) Msg.fromJson(Map<String, dynamic>.from(m))];
    (j['re'] as Map? ?? const {}).forEach((k, v) {
      final l = List<String>.from(v);
      r.reactions[k] = Reaction(l[0], l[1], l[2]);
    });
    return r;
  }
}

/// Une personne (ou un groupe) qui regroupe plusieurs identités (une par réseau).
class Contact {
  final String key;
  String name;
  final List<RoomInfo> rooms = [];
  Contact(this.key, this.name);

  int get lastTs => lastMsg?.ts ?? 0;
  int get unread => rooms.fold(0, (s, r) => s + r.unread);
  bool get markedUnread => rooms.any((r) => r.markedUnread);
  bool get isUnread => unread > 0 || markedUnread;
  Msg? get lastMsg {
    Msg? best;
    for (final r in rooms) {
      final m = r.homeMsg;
      if (m != null && (best == null || m.ts > best.ts)) best = m;
    }
    return best;
  }
}

/// Suggestion « ces deux contacts semblent être la même personne ».
class MergeSuggestion {
  final Contact a;
  final Contact b;
  MergeSuggestion(this.a, this.b);
  String get id => ([a.key, b.key]..sort()).join('|');
}
