/// Groupe d'envoi (« Nouvel an ») : chaque membre reçoit le message dans sa propre conversation, sans voir
/// les autres. Enregistré à part sur le serveur : une version plus ancienne de l'appli ne peut pas l'effacer.
class SendGroup {
  static const type = 'fr.louis.messagerie.envois';

  final String id;
  final String name;
  final List<SendMember> members;
  final List<MailingLog> log; // envois passés et programmés, le plus récent à la fin
  const SendGroup({required this.id, required this.name, required this.members, this.log = const []});

  SendGroup withLog(List<MailingLog> l) => SendGroup(id: id, name: name, members: members, log: l);

  static List<SendGroup> listFromJson(Object? j) => [
        for (final g in (j is Map && j['groups'] is List ? j['groups'] as List : const []))
          if (g is Map && g['id'] is String)
            SendGroup(id: g['id'], name: '${g['name'] ?? 'Groupe'}', members: [
              for (final m in (g['members'] is List ? g['members'] as List : const []))
                if (m is Map && m['r'] is String)
                  SendMember(m['r'], name: '${m['n'] ?? ''}', fixed: m['f'] == 1),
            ], log: [
              for (final l in (g['log'] is List ? g['log'] as List : const []))
                if (l is Map && l['at'] is num && l['r'] is List)
                  MailingLog((l['at'] as num).toInt(), '${l['t']}', {for (final r in l['r'] as List) '$r'}),
            ]),
      ];

  /// Conversations ouvertes seulement pour un envoi groupé (contact du répertoire) : salon -> heure d'ouverture.
  static Map<String, int> openedFromJson(Object? j) => {
        for (final e in (j is Map && j['opened'] is Map ? j['opened'] as Map : const {}).entries)
          if (e.value is num) '${e.key}': (e.value as num).toInt(),
      };

  static Map<String, dynamic> listToJson(List<SendGroup> l, [Map<String, int> opened = const {}]) => {
        if (opened.isNotEmpty) 'opened': opened,
        'groups': [
          for (final g in l)
            {
              'id': g.id,
              'name': g.name,
              'members': [
                for (final m in g.members) {'r': m.roomId, 'n': m.name, if (m.fixed) 'f': 1},
              ],
              'log': [
                for (final l in g.log) {'at': l.at, 't': l.text, 'r': l.rooms.toList()},
              ],
            },
        ],
      };
}

/// Remplacé par le prénom de chacun dans un message envoyé à plusieurs.
const kFirstName = '{prénom}';

/// Un envoi du groupe : l'heure, le texte écrit (avant de mettre les prénoms) et les conversations visées.
class MailingLog {
  final int at;
  final String text;
  final Set<String> rooms; // début de l'identifiant : la liste reste petite
  MailingLog(this.at, this.text, this.rooms);
  factory MailingLog.of(DateTime at, String text, Iterable<String> roomIds) =>
      MailingLog(at.millisecondsSinceEpoch, text, {for (final r in roomIds) short(r)});

  static String short(String roomId) => roomId.length > 9 ? roomId.substring(0, 9) : roomId;

  late final RegExp _body =
      RegExp('^${text.trim().split(kFirstName).map((p) => RegExp.escape(p.trim())).join(r'[\s\S]{0,60}?')}\$', unicode: true);

  /// Ce message que j'ai envoyé fait-il partie de cet envoi ? (jusqu'à 2 h après : file d'attente, serveur lent)
  bool matches(String roomId, int ts, String body) =>
      ts >= at - 2 * 60000 && ts <= at + 2 * 3600000 && rooms.contains(short(roomId)) && _body.hasMatch(body.trim());
}

/// Une personne du groupe, retenue par l'une de ses conversations : elle reste la bonne même si le contact
/// est renommé ou regroupé avec un autre.
class SendMember {
  final String roomId;
  final String name; // affiché si la conversation n'existe plus
  /// Réseau choisi à la main ; sinon le message part là où la personne a écrit en dernier.
  final bool fixed;
  const SendMember(this.roomId, {this.name = '', this.fixed = false});
}
