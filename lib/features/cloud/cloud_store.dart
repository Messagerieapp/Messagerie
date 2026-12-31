import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app.dart';
import '../../core/matrix_api.dart' show MatrixException;

part 'shared_lists.dart';

/// Cloud de la maison : fichiers, photos, vidéos, dossiers et listes (courses…), rangés sur le serveur
/// de la maison (le Raspberry), jamais chez un géant du web.
///
/// Comment c'est rangé : un salon Matrix privé, à soi seul, que l'appli crée la première fois et ne montre
/// jamais dans les conversations. Chaque fichier, dossier ou liste y est un « évènement d'état » (sa fiche :
/// nom, dossier, taille…), et le contenu du fichier est dans la médiathèque du serveur (sur le SSD).
/// La place n'est jamais réservée : seuls les vrais fichiers prennent de la place.
///
/// Module indépendant : si le Cloud a un souci (serveur lent, salon introuvable), seule cette page le dit ;
/// la messagerie continue comme si de rien n'était. La dernière liste connue reste lisible hors connexion.
class CloudItem {
  final String id;
  String kind; // 'file' ou 'folder'
  String name;
  String parent; // '' = racine
  String? mxc;
  String? mime;
  int size;
  int? w, h;
  String? thumb;
  int added;
  int? trashed; // date de mise à la corbeille

  CloudItem({
    required this.id,
    required this.kind,
    required this.name,
    this.parent = '',
    this.mxc,
    this.mime,
    this.size = 0,
    this.w,
    this.h,
    this.thumb,
    int? added,
    this.trashed,
  }) : added = added ?? DateTime.now().millisecondsSinceEpoch;

  bool get isFolder => kind == 'folder';
  bool get isImage => (mime ?? '').startsWith('image/');
  bool get isVideo => (mime ?? '').startsWith('video/');

  static CloudItem? fromJson(String id, Map j) {
    final name = j['name'];
    if (name is! String || j['kind'] is! String) return null;
    int? i(Object? v) => v is num ? v.toInt() : null;
    return CloudItem(
      id: id,
      kind: j['kind'] as String,
      name: name,
      parent: j['parent'] is String ? j['parent'] as String : '',
      mxc: j['mxc'] as String?,
      mime: j['mime'] as String?,
      size: i(j['size']) ?? 0,
      w: i(j['w']),
      h: i(j['h']),
      thumb: j['thumb'] as String?,
      added: i(j['added']),
      trashed: i(j['trashed']),
    );
  }

  Map<String, dynamic> toJson() => {
        'kind': kind,
        'name': name,
        'parent': parent,
        if (mxc != null) 'mxc': mxc,
        if (mime != null) 'mime': mime,
        if (size > 0) 'size': size,
        if (w != null) 'w': w,
        if (h != null) 'h': h,
        if (thumb != null) 'thumb': thumb,
        'added': added,
        if (trashed != null) 'trashed': trashed,
      };
}

class ListEntry {
  String text;
  bool done;
  /// Liste partagée seulement : identifiant de l'article, place (o), et qui a fait quoi.
  String id;
  double o;
  String? by; // ajouté par
  String? dby; // coché par
  int? dat; // coché quand
  String? eby; // texte modifié par
  int? eat;
  ListEntry(this.text, [this.done = false, String? id, this.o = 0]) : id = id ?? CloudStore.newId();
}

class CloudList {
  final String id;
  String title;
  String emoji;
  List<ListEntry> items;
  int updated;
  int? trashed;
  String? photo; // photo d'origine (liste lue sur une photo)
  int? pos; // place choisie à la main (appui long → Déplacer) ; sans place : les plus récentes en haut
  /// Liste partagée : son salon (null = liste privée, dans mon Cloud), les personnes et qui l'a créée.
  String? room;
  final Map<String, String> members = {}; // compte -> nom (a rejoint)
  final Map<String, String> invited = {}; // invité, pas encore arrivé
  String? creator;
  int lastOther = 0; // dernière modification faite par quelqu'un d'autre (pastille « nouveau »)
  bool get isShared => room != null;

  CloudList(
      {required this.id, this.title = '', this.emoji = '', List<ListEntry>? items, int? updated, this.trashed, this.photo, this.pos})
      : items = items ?? [],
        updated = updated ?? DateTime.now().millisecondsSinceEpoch;

  int get doneCount => items.where((e) => e.done).length;

  static CloudList? fromJson(String id, Map j) {
    if (j['title'] is! String) return null;
    return CloudList(
      id: id,
      title: j['title'] as String,
      emoji: j['emoji'] is String ? j['emoji'] as String : '',
      items: [
        for (final e in (j['items'] is List ? j['items'] as List : const []))
          if (e is Map && e['t'] is String) ListEntry(e['t'] as String, e['d'] == true)
      ],
      updated: j['updated'] is num ? (j['updated'] as num).toInt() : null,
      trashed: j['trashed'] is num ? (j['trashed'] as num).toInt() : null,
      photo: j['photo'] is String ? j['photo'] as String : null,
      pos: j['pos'] is num ? (j['pos'] as num).toInt() : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        if (photo != null) 'photo': photo,
        if (pos != null) 'pos': pos,
        if (emoji.isNotEmpty) 'emoji': emoji,
        'items': [
          for (final e in items) {'t': e.text, if (e.done) 'd': true}
        ],
        'updated': updated,
        if (trashed != null) 'trashed': trashed,
      };
}

/// Envoi en cours (barre d'avancement dans la page Cloud).
class CloudUpload {
  final String name;
  double progress = 0;
  String? error;
  CloudUpload(this.name);
}

/// Place : plafond du compte (500 Go administrateur, 100 Go les autres) et marge du disque de la maison.
class CloudSpace {
  final int used; // octets de ce compte dans le Cloud
  final int quota; // plafond du compte (un maximum, rien n'est réservé)
  final int? diskFree; // place libre sur le disque du serveur (null = inconnue)
  final int? diskTotal;
  const CloudSpace(this.used, this.quota, this.diskFree, this.diskTotal);

  /// Le disque garde toujours au moins 15 % de libre (messages, photos des conversations, sauvegardes).
  static const marginRatio = 0.15;
  /// On prévient un peu avant : sous 25 % de libre.
  static const warnRatio = 0.25;

  int? get _reserve => diskTotal == null ? null : (diskTotal! * marginRatio).round();

  /// Ce qu'on peut encore ajouter : le plus petit entre le reste du plafond et la place au-dessus de la marge.
  int get canAdd {
    var left = max(0, quota - used);
    if (diskFree != null && _reserve != null) left = min(left, max(0, diskFree! - _reserve!));
    return left;
  }

  bool get diskLow => diskFree != null && diskTotal != null && diskFree! < diskTotal! * warnRatio;
  bool get diskFull => diskFree != null && _reserve != null && diskFree! <= _reserve!;
}

/// Lien public d'un fichier (service de partage de la maison) : lecture seule, avec une date de fin.
class CloudLink {
  final String token;
  final String item;
  final String url;
  final int expires;
  const CloudLink(this.token, this.item, this.url, this.expires);
  static CloudLink? fromJson(Map j) {
    if (j['token'] is! String || j['url'] is! String || j['expires'] is! num) return null;
    return CloudLink(j['token'] as String, '${j['item'] ?? ''}', j['url'] as String, (j['expires'] as num).toInt());
  }
}

const _itemType = 'fr.louis.messagerie.cloud.item';
const _listType = 'fr.louis.messagerie.cloud.list';

const kGo = 1000 * 1000 * 1000;

String formatSize(int bytes) {
  if (bytes < 1000) return '$bytes o';
  if (bytes < 1000 * 1000) return '${(bytes / 1000).toStringAsFixed(0)} Ko';
  if (bytes < kGo) return '${(bytes / 1000 / 1000).toStringAsFixed(bytes < 10 * 1000 * 1000 ? 1 : 0).replaceAll('.', ',')} Mo';
  final g = bytes / kGo;
  return '${g.toStringAsFixed(g < 10 ? 1 : 0).replaceAll('.', ',')} Go';
}

final cloud = CloudStore();

class CloudStore extends ChangeNotifier with _SharedLists {
  final Map<String, CloudItem> items = {};
  @override
  final Map<String, CloudList> lists = {};
  CloudList? listById(String id) => lists[id] ?? shared[id];
  final List<CloudUpload> uploads = [];
  bool loading = false;
  bool loaded = false;
  @override
  String? error; // dernier souci (affiché discrètement dans la page)
  bool? admin;
  int? diskFree, diskTotal;
  /// Le service de la maison accepte les liens de partage (sinon l'option n'apparaît pas).
  bool linksAvailable = false;
  final List<CloudLink> links = [];
  String? _owner;

  /// Plafonds : 500 Go pour l'administrateur, 100 Go pour chacun des autres comptes.
  static const adminQuota = 500 * kGo;
  static const userQuota = 100 * kGo;

  static String newId() {
    final r = Random();
    return '${DateTime.now().millisecondsSinceEpoch.toRadixString(36)}${r.nextInt(1 << 30).toRadixString(36)}';
  }

  /// Catégorie d'un fichier (raccourcis et jauge en couleurs) : photo, video, audio, doc, autre.
  static String categoryOf(CloudItem it) {
    final m = it.mime ?? '';
    final ext = it.name.contains('.') ? it.name.split('.').last.toLowerCase() : '';
    if (m.startsWith('image/') || const {'heic', 'heif', 'jpg', 'jpeg', 'png', 'webp', 'gif'}.contains(ext)) return 'photo';
    if (m.startsWith('video/') || const {'mp4', 'mov', 'mkv', 'avi', 'webm', 'm4v', '3gp'}.contains(ext)) return 'video';
    if (m.startsWith('audio/') || const {'mp3', 'm4a', 'wav', 'ogg', 'flac', 'aac', 'opus'}.contains(ext)) return 'audio';
    if (m.startsWith('text/') ||
        m.contains('pdf') ||
        m.contains('document') ||
        m.contains('sheet') ||
        m.contains('presentation') ||
        m.contains('msword') ||
        m.contains('excel') ||
        m.contains('powerpoint') ||
        const {'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'odt', 'ods', 'odp', 'txt', 'csv', 'rtf', 'pages', 'numbers', 'key', 'epub', 'md'}
            .contains(ext)) {
      return 'doc';
    }
    return 'other';
  }

  /// Place prise par catégorie (jauge en couleurs).
  Map<String, int> usedByCategory() {
    final out = <String, int>{};
    for (final it in items.values.where((i) => !i.isFolder)) {
      final c = categoryOf(it);
      out[c] = (out[c] ?? 0) + it.size;
    }
    return out;
  }

  int get used => items.values.where((i) => !i.isFolder).fold(0, (a, i) => a + i.size);
  CloudSpace get space => CloudSpace(used, admin == true ? adminQuota : userQuota, diskFree, diskTotal);

  List<CloudItem> childrenOf(String parent) {
    final l = items.values.where((i) => i.trashed == null && i.parent == parent).toList()
      ..sort((a, b) {
        if (a.isFolder != b.isFolder) return a.isFolder ? -1 : 1;
        if (a.isFolder) return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return b.added.compareTo(a.added); // plus récents d'abord
      });
    return l;
  }

  List<CloudItem> get trash => items.values.where((i) => i.trashed != null).toList()..sort((a, b) => b.trashed!.compareTo(a.trashed!));
  /// Listes dans l'ordre choisi ; une liste nouvelle (sans place) arrive en haut.
  List<CloudList> get activeLists => [...lists.values.where((l) => l.trashed == null), ...shared.values]
    ..sort((a, b) {
      if (a.pos != null && b.pos != null) return a.pos!.compareTo(b.pos!);
      if (a.pos == null && b.pos == null) return b.updated.compareTo(a.updated);
      return a.pos == null ? -1 : 1;
    });

  /// Nouvel ordre des listes (appui long → Déplacer).
  Future<void> reorderLists(List<CloudList> ordered) async {
    final changed = <CloudList>[];
    for (var i = 0; i < ordered.length; i++) {
      if (ordered[i].pos != i) {
        ordered[i].pos = i;
        changed.add(ordered[i]);
      }
    }
    notifyListeners();
    if (changed.any((l) => l.isShared)) await _saveSharedOrder();
    for (final l in changed.where((l) => !l.isShared)) {
      await _putList(l);
    }
  }
  List<CloudList> get trashedLists => lists.values.where((l) => l.trashed != null).toList();

  /// Ni à la corbeille, ni dans un dossier à la corbeille.
  bool isAlive(CloudItem it) {
    CloudItem? x = it;
    for (var guard = 0; x != null && guard < 30; guard++) {
      if (x.trashed != null) return false;
      x = x.parent.isEmpty ? null : items[x.parent];
    }
    return true;
  }

  /// Chemin d'un dossier (pour le titre et « Déplacer vers »).
  String pathOf(String folderId) {
    final names = <String>[];
    var id = folderId;
    for (var guard = 0; id.isNotEmpty && guard < 30; guard++) {
      final f = items[id];
      if (f == null) break;
      names.insert(0, f.name);
      id = f.parent;
    }
    return names.join(' / ');
  }

  // ---------- Chargement ----------

  Future<void> _reset() async {
    final me = store.myUserId;
    if (_owner != me) {
      items.clear();
      lists.clear();
      shared.clear();
      loaded = false;
      admin = null;
      _owner = me;
      await _loadCache();
      await _loadSharedCache();
    }
    _hookShared();
  }

  Future<void> _loadCache() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('cloudCache');
      if (raw == null) return;
      final j = jsonDecode(raw);
      if (j is! Map || j['owner'] != store.myUserId) return;
      _apply(j['state'] as List? ?? const []);
    } catch (_) {}
  }

  Future<void> _saveCache(List state) async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('cloudCache', jsonEncode({'owner': store.myUserId, 'state': state}));
    } catch (_) {}
  }

  void _apply(List state) {
    items.clear();
    lists.clear();
    for (final e in state) {
      if (e is! Map || e['content'] is! Map || e['state_key'] is! String) continue;
      final key = e['state_key'] as String;
      final c = e['content'] as Map;
      if (c.isEmpty) continue; // supprimé pour de bon
      if (e['type'] == _itemType) {
        final it = CloudItem.fromJson(key, c);
        if (it != null) items[key] = it;
      } else if (e['type'] == _listType) {
        final l = CloudList.fromJson(key, c);
        if (l != null) lists[key] = l;
      }
    }
  }

  /// Salon du Cloud : retrouvé (données du compte), sinon créé la première fois.
  @override
  Future<String> _room({bool create = true}) async {
    final api = store.api;
    if (api == null) throw StateError('pas connecté');
    if (store.cloudRoomId != null) return store.cloudRoomId!;
    final saved = await api.getAccountData(AppStore.cloudType);
    final r = saved?['room'];
    if (r is String && r.isNotEmpty) return store.cloudRoomId = r;
    if (!create) throw StateError('pas encore de Cloud');
    final id = await api.createRoom({
      'name': 'Cloud',
      'topic': 'Fichiers et listes rangés par l\'appli Messagerie (ne pas quitter ce salon)',
      'preset': 'private_chat',
      'visibility': 'private',
      'creation_content': {'type': AppStore.cloudRoomType},
      'initial_state': [
        {'type': 'm.room.history_visibility', 'state_key': '', 'content': {'history_visibility': 'joined'}},
      ],
    });
    store.cloudRoomId = id;
    await api.setAccountData(AppStore.cloudType, {'room': id});
    return id;
  }

  /// Recharge depuis le serveur. Erreur = message dans la page, rien d'autre n'est touché.
  Future<void> refresh() async {
    await _reset();
    if (loading) return;
    loading = true;
    notifyListeners();
    try {
      final api = store.api!;
      admin ??= await api.isAdmin();
      unawaited(_refreshDisk());
      unawaited(refreshShared());
      String room;
      try {
        room = await _room(create: false);
      } on StateError {
        loaded = true;
        error = null;
        return; // pas encore de Cloud : il sera créé au premier ajout
      }
      final state = await api.roomState(room);
      final mine = [
        for (final e in state)
          if (e['type'] == _itemType || e['type'] == _listType) e
      ];
      _apply(mine);
      loaded = true;
      error = null;
      unawaited(_saveCache(mine));
    } catch (e) {
      error = 'Cloud injoignable pour l\'instant. Ce qui est affiché est la dernière version connue.';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Place libre sur le disque de la maison (petit service à part ; absent = on se fie au plafond seul).
  Future<void> _refreshDisk() async {
    try {
      final j = await store.api!.getJson('/_cloud/espace');
      final free = j['free'], total = j['total'];
      if (free is num && total is num && total > 0) {
        diskFree = free.toInt();
        diskTotal = total.toInt();
      }
      linksAvailable = j['links'] == true;
      if (linksAvailable) unawaited(_refreshLinks());
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _putItem(CloudItem it) async {
    items[it.id] = it;
    notifyListeners();
    final room = await _room();
    await store.api!.putState(room, _itemType, it.id, it.toJson());
  }

  Future<void> _putList(CloudList l) async {
    lists[l.id] = l;
    notifyListeners();
    final room = await _room();
    await store.api!.putState(room, _listType, l.id, l.toJson());
  }

  // ---------- Fichiers ----------

  /// Ajoute des fichiers (photos, vidéos, documents) dans un dossier. Renvoie un message d'erreur, sinon null.
  Future<String?> addFiles(List<XFile> files, String parent, {String Function(XFile)? mimeOf}) async {
    await _reset();
    admin ??= await store.api?.isAdmin();
    await _refreshDisk();
    var total = 0;
    for (final f in files) {
      total += await f.length();
    }
    final sp = space;
    if (total > sp.canAdd) {
      if (sp.diskFull || (sp.diskFree != null && total > sp.canAdd && sp.quota - sp.used > total)) {
        return 'Le disque de la maison garde une marge de sécurité : plus assez de place pour ajouter ça '
            '(${formatSize(total)}). Libère de la place ou vide la corbeille du Cloud.';
      }
      return 'Ton espace Cloud est limité à ${formatSize(sp.quota)} (${formatSize(sp.used)} utilisés). '
          'Il reste ${formatSize(sp.canAdd)} : libère de la place ou vide la corbeille du Cloud.';
    }
    String? firstError;
    for (final f in files) {
      final name = f.name.isNotEmpty ? f.name : 'fichier';
      final up = CloudUpload(name);
      uploads.add(up);
      notifyListeners();
      try {
        final size = await f.length();
        final mime = mimeOf?.call(f) ?? f.mimeType ?? 'application/octet-stream';
        var shown = 0.0;
        final mxc = await store.api!.uploadStream(f.openRead(), size, mime, name, onProgress: (p) {
          if (p - shown >= 0.01 || p >= 1) {
            shown = p;
            up.progress = p;
            notifyListeners();
          }
        });
        String? thumb;
        if (mime.startsWith('video/') && store.videoThumbnailer != null && f.path.isNotEmpty) {
          try {
            final t = await store.videoThumbnailer!(f.path);
            if (t != null) thumb = await store.api!.upload(t.$1, 'image/jpeg', 'vignette.jpg');
          } catch (_) {}
        }
        await _putItem(CloudItem(id: newId(), kind: 'file', name: name, parent: parent, mxc: mxc, mime: mime, size: size, thumb: thumb));
        uploads.remove(up);
      } catch (e) {
        up.error = 'Envoi impossible';
        firstError ??= '$name n\'a pas pu être ajouté (connexion ?). Réessaie.';
        Timer(const Duration(seconds: 8), () {
          uploads.remove(up);
          notifyListeners();
        });
      }
      notifyListeners();
    }
    unawaited(_refreshDisk());
    return firstError;
  }

  Future<void> newFolder(String name, String parent) =>
      _putItem(CloudItem(id: newId(), kind: 'folder', name: name.trim().isEmpty ? 'Nouveau dossier' : name.trim(), parent: parent));

  Future<void> rename(CloudItem it, String name) async {
    if (name.trim().isEmpty) return;
    it.name = name.trim();
    await _putItem(it);
  }

  Future<void> move(CloudItem it, String parent) async {
    if (it.id == parent || _isInside(parent, it.id)) return; // pas un dossier dans lui-même
    it.parent = parent;
    await _putItem(it);
  }

  bool _isInside(String folder, String ancestor) {
    var id = folder;
    for (var guard = 0; id.isNotEmpty && guard < 30; guard++) {
      if (id == ancestor) return true;
      id = items[id]?.parent ?? '';
    }
    return false;
  }

  /// Corbeille : un dossier y part avec tout ce qu'il contient (récupérable).
  Future<void> toTrash(CloudItem it) async {
    it.trashed = DateTime.now().millisecondsSinceEpoch;
    await _putItem(it);
    for (final x in _withDescendants(it)) {
      _revokeAllOf(x);
    }
  }

  List<CloudItem> _withDescendants(CloudItem it) {
    final all = <CloudItem>[it];
    for (var i = 0; i < all.length; i++) {
      if (all[i].isFolder) all.addAll(items.values.where((x) => x.parent == all[i].id && !all.contains(x)));
    }
    return all;
  }

  /// Un fichier qui part à la corbeille n'est plus partagé : ses liens s'arrêtent.
  void _revokeAllOf(CloudItem it) {
    for (final l in links.where((l) => l.item == it.id).toList()) {
      unawaited(revokeLink(l).catchError((_) {}));
    }
  }

  Future<void> restore(CloudItem it) async {
    it.trashed = null;
    if (it.parent.isNotEmpty && (items[it.parent] == null || items[it.parent]!.trashed != null)) it.parent = '';
    await _putItem(it);
  }

  /// Supprime pour de bon (avec le contenu d'un dossier). Le fichier quitte aussi le disque quand le compte
  /// est administrateur ; sinon sa fiche disparaît et il ne compte plus dans l'espace utilisé.
  Future<void> deleteForever(CloudItem it) async {
    final all = _withDescendants(it);
    final room = await _room();
    for (final x in all) {
      await store.api!.putState(room, _itemType, x.id, {});
      items.remove(x.id);
      _revokeAllOf(x);
      if (admin == true) {
        for (final m in [x.mxc, x.thumb]) {
          if (m != null) unawaited(store.api!.adminDeleteMedia(m).catchError((_) {}));
        }
      }
    }
    notifyListeners();
    unawaited(_refreshDisk());
  }

  Future<void> emptyTrash() async {
    for (final it in trash) {
      await deleteForever(it);
    }
    for (final l in trashedLists) {
      await deleteListForever(l);
    }
  }

  /// Fichiers d'un dossier et de ses sous-dossiers (taille d'un dossier).
  int folderSize(String id) {
    var n = 0;
    for (final x in items.values.where((x) => x.parent == id && x.trashed == null)) {
      n += x.isFolder ? folderSize(x.id) : x.size;
    }
    return n;
  }

  // ---------- Liens de partage ----------

  Future<void> _refreshLinks() async {
    try {
      final j = await store.api!.getJson('/_cloud/liens');
      links
        ..clear()
        ..addAll([
          for (final l in (j['links'] is List ? j['links'] as List : const []))
            if (l is Map) CloudLink.fromJson(l)
        ].whereType<CloudLink>());
      notifyListeners();
    } catch (_) {}
  }

  List<CloudLink> linksOf(CloudItem it) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return links.where((l) => l.item == it.id && l.expires > now).toList();
  }

  /// Crée un lien (le service vérifie que le fichier est bien dans MON Cloud avant de l'ouvrir au public).
  Future<CloudLink> createLink(CloudItem it, int days) async {
    final room = await _room();
    final j = await store.api!.postJson('/_cloud/liens', {'room': room, 'item': it.id, 'days': days});
    final l = CloudLink.fromJson(j);
    if (l == null) throw StateError('réponse inattendue');
    links.add(l);
    notifyListeners();
    return l;
  }

  static const _sentFolder = 'envois-par-lien';

  /// Fichier trop lourd pour un réseau, déjà sur le serveur : rangé dans mon Cloud (dossier « Envoyés par lien »)
  /// et partagé par un lien de 30 jours, annulable comme les autres. Renvoie l'adresse du lien.
  Future<String> linkForMessage({required String mxc, required String name, required String mime, required int size, String? thumb}) async {
    await _reset();
    final folder = items[_sentFolder];
    if (folder == null || folder.trashed != null) {
      await _putItem(CloudItem(id: _sentFolder, kind: 'folder', name: 'Envoyés par lien'));
    }
    // nouvel essai : le fichier est déjà rangé, on ne le range pas deux fois
    var it = items.values.where((i) => i.mxc == mxc && i.trashed == null).firstOrNull;
    if (it == null) {
      it = CloudItem(id: newId(), kind: 'file', name: name, parent: _sentFolder, mxc: mxc, mime: mime, size: size, thumb: thumb);
      await _putItem(it);
    }
    return (await createLink(it, 30)).url;
  }

  Future<void> revokeLink(CloudLink l) async {
    await store.api!.deleteJson('/_cloud/liens/${Uri.encodeComponent(l.token)}');
    links.remove(l);
    notifyListeners();
  }

  // ---------- Listes ----------

  Future<CloudList> newList(String title, {String emoji = '', List<String> items = const [], XFile? photo}) async {
    final l = CloudList(
        id: newId(),
        title: title.trim().isEmpty ? 'Nouvelle liste' : title.trim(),
        emoji: emoji,
        items: [for (final t in items) ListEntry(t)]);
    if (photo != null) {
      // la photo d'origine reste à côté de la liste (pour comparer) ; si elle ne part pas, la liste est créée quand même
      try {
        l.photo = await store.api!.uploadStream(photo.openRead(), await photo.length(), 'image/jpeg', 'liste.jpg');
      } catch (_) {}
    }
    await _putList(l);
    return l;
  }

  final Map<String, Timer> _listTimers = {};

  /// Modification d'une liste : affichée tout de suite, enregistrée sur le serveur un instant après
  /// (plusieurs coches d'affilée = un seul envoi). Échec = nouvel essai à la prochaine modification.
  @override
  void listChanged(CloudList l) {
    if (l.isShared) return metaChanged(l);
    l.updated = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    _listTimers[l.id]?.cancel();
    _listTimers[l.id] = Timer(const Duration(milliseconds: 700), () async {
      _listTimers.remove(l.id);
      try {
        await _putList(l);
        error = null;
      } catch (_) {
        error = 'Liste pas encore enregistrée sur le serveur (connexion ?). Elle le sera à la prochaine modification.';
        notifyListeners();
      }
    });
  }

  Future<void> flushLists() async {
    await _flushEntries();
    final pending = _listTimers.keys.toList();
    for (final id in pending) {
      _listTimers.remove(id)?.cancel();
      final l = lists[id];
      if (l != null) {
        try {
          await _putList(l);
        } catch (_) {}
      }
    }
  }

  Future<void> trashList(CloudList l) async {
    if (l.isShared) return leaveShared(l);
    l.trashed = DateTime.now().millisecondsSinceEpoch;
    await _putList(l);
  }

  Future<void> restoreList(CloudList l) async {
    l.trashed = null;
    await _putList(l);
  }

  Future<void> deleteListForever(CloudList l) async {
    lists.remove(l.id);
    if (admin == true && l.photo != null) unawaited(store.api!.adminDeleteMedia(l.photo!).catchError((_) {}));
    notifyListeners();
    final room = await _room();
    await store.api!.putState(room, _listType, l.id, {});
  }

  @visibleForTesting
  void applyForTest(List state) => _apply(state);
}
