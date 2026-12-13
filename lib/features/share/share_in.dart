import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../chat/conversation.dart';
import '../cloud/cloud_page.dart' show pickFolder;
import '../cloud/cloud_store.dart';
import '../common/widgets.dart';
import '../notifications/notifications.dart';

/// Un fichier reçu du menu « Partager » d'Android (copié dans le cache de l'appli).
class SharedFile {
  final String path;
  final String name;
  final String mime;
  final int size;
  const SharedFile(this.path, this.name, this.mime, this.size);

  bool get isImage => mime.startsWith('image/') && mime != 'image/heic' && mime != 'image/heif';
  bool get isVideo => mime.startsWith('video/');
}

/// Ce qu'une autre appli partage avec Messagerie : photos, vidéos, fichiers, lien ou texte.
class SharedPayload {
  final List<SharedFile> files;
  final String text;
  final String? contact; // personne choisie directement dans le menu Partager (raccourci)
  final int tooBig;
  final int failed;
  const SharedPayload({this.files = const [], this.text = '', this.contact, this.tooBig = 0, this.failed = 0});

  factory SharedPayload.fromMap(Map m) {
    final text = '${m['text'] ?? ''}'.trim();
    final subject = '${m['subject'] ?? ''}'.trim();
    return SharedPayload(
      files: [
        for (final f in (m['files'] as List? ?? const []))
          if (f is Map && f['path'] is String)
            SharedFile(f['path'], '${f['name'] ?? 'fichier'}', '${f['mime'] ?? 'application/octet-stream'}', (f['size'] as num?)?.toInt() ?? 0),
      ],
      // un article partagé arrive souvent en « titre » + lien : on garde les deux, sans doublon
      text: subject.isNotEmpty && text.isNotEmpty && !text.contains(subject) && text.startsWith('http') ? '$subject\n$text' : text,
      contact: m['contact'] is String && (m['contact'] as String).isNotEmpty ? m['contact'] : null,
      tooBig: (m['tooBig'] as num?)?.toInt() ?? 0,
      failed: (m['failed'] as num?)?.toInt() ?? 0,
    );
  }

  bool get isEmpty => files.isEmpty && text.isEmpty;
}

/// Envoie ce qui a été partagé dans une conversation : chaque fichier (photo, vidéo, document),
/// le message en légende du premier, ou seul s'il n'y a pas de fichier.
Future<void> sendShared(RoomInfo room, SharedPayload p, String message,
    {AppStore? via, Future<Uint8List> Function(SharedFile f)? read}) async {
  final s = via ?? store;
  final msg = message.trim();
  for (var i = 0; i < p.files.length; i++) {
    final f = p.files[i];
    final cap = i == 0 && msg.isNotEmpty ? msg : null;
    if (read == null) {
      // fichier du téléphone : envoyé par morceaux, quelle que soit sa taille
      await s.sendMedia(room, XFile(f.path, name: f.name, mimeType: f.mime), mime: f.mime, name: f.name, caption: cap);
      continue;
    }
    final bytes = await read(f);
    if (f.isImage) {
      await s.sendImage(room, bytes, f.mime, f.name, caption: cap);
    } else {
      await s.sendFile(room, bytes, f.mime, f.name, caption: cap);
    }
  }
  if (p.files.isEmpty && msg.isNotEmpty) await s.sendText(room, msg);
}

/// Les conversations proposées : les plus récentes d'abord (groupes compris), sans les bloqués.
List<Contact> shareCandidates(AppStore s) =>
    s.contacts().where((c) => c.rooms.isNotEmpty).toList()..sort((a, b) => b.lastTs.compareTo(a.lastTs));

/// Réception du menu « Partager » d'Android, et personnes récentes proposées en tête de ce menu.
class ShareIn {
  static const _ch = MethodChannel('fr.louis.messagerie/share');
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static SharedPayload? _waiting;
  static bool _taking = false;
  static bool _showing = false;
  static int _shortcutsAt = 0;
  static String _shortcutsSig = '';

  static void init() {
    if (!supported) return;
    _ch.setMethodCallHandler((c) async {
      if (c.method == 'shared') unawaited(check());
      return null;
    });
    store.addListener(_onStore);
    unawaited(check());
  }

  static void _onStore() {
    if (_waiting != null && store.loggedIn) unawaited(_show());
    final now = DateTime.now().millisecondsSinceEpoch;
    if (store.loggedIn && now - _shortcutsAt > 10 * 60 * 1000) {
      _shortcutsAt = now;
      unawaited(publishShortcuts());
    }
  }

  /// Récupère ce qui vient d'être partagé (ou le contact d'un raccourci) et ouvre l'écran d'envoi.
  static Future<void> check() async {
    if (_taking) return;
    _taking = true;
    try {
      final r = await _ch.invokeMethod('take');
      if (r is Map && r['open'] is String) {
        final key = r['open'] as String;
        await _waitReady();
        final nav = appNavigatorKey.currentState;
        if (nav != null && store.contactByKey(key) != null) {
          nav.popUntil((r) => r.isFirst);
          nav.push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: key)));
        }
      } else if (r is Map) {
        final p = SharedPayload.fromMap(r);
        if (p.isEmpty) {
          final ctx = appNavigatorKey.currentContext;
          if (ctx != null && ctx.mounted) {
            toast(ctx, p.tooBig > 0 ? 'Fichier trop lourd' : 'Rien à partager dans ce contenu');
          }
        } else {
          _waiting = p;
          await _show();
        }
      }
    } catch (_) {
    } finally {
      _taking = false;
    }
  }

  static Future<void> _waitReady() async {
    for (var i = 0; i < 60 && (appNavigatorKey.currentState == null || !store.loggedIn || store.rooms.isEmpty); i++) {
      await Future.delayed(const Duration(milliseconds: 250));
    }
  }

  static Future<void> _show() async {
    if (_showing) return;
    _showing = true;
    try {
      await _waitReady();
      final p = _waiting;
      final nav = appNavigatorKey.currentState;
      // pas encore connecté : on garde le partage, il s'ouvrira après la connexion
      if (p == null || nav == null || !store.loggedIn) return;
      _waiting = null;
      nav.push(MaterialPageRoute(builder: (_) => ShareInPage(payload: p)));
    } finally {
      _showing = false;
    }
  }

  /// Les 4 personnes les plus récentes, avec leur photo, en tête du menu « Partager » d'Android.
  static Future<void> publishShortcuts() async {
    if (!supported || !store.loggedIn) return;
    try {
      final top = shareCandidates(store).take(4).toList();
      final sig = top.map((c) => '${c.key}|${c.name}').join(',');
      if (sig == _shortcutsSig || top.isEmpty) return;
      final api = store.api;
      if (api != null) {
        final mxc = {for (final c in top) if (store.avatarOf(c) != null) c.key: store.avatarOf(c)!};
        await loadNotifAvatars(mxc, api.homeserver, api.accessToken ?? '');
      }
      await _ch.invokeMethod('shortcuts', {
        'people': [
          for (final c in top) {'id': c.key, 'name': c.name, if (notifAvatar(c.key) != null) 'icon': notifAvatar(c.key)},
        ],
      });
      _shortcutsSig = sig;
    } catch (_) {}
  }
}

/// Écran « Envoyer à… » : aperçu de ce qui est partagé, un message, une ou plusieurs conversations.
class ShareInPage extends StatefulWidget {
  final SharedPayload payload;
  /// Transférer ce message (appui long → Transférer) au lieu d'un contenu venu d'une autre appli.
  final Msg? forward;
  /// Plusieurs messages choisis (sélection multiple → Transférer), envoyés dans l'ordre.
  final List<Msg> forwardMany;
  const ShareInPage({super.key, this.payload = const SharedPayload(), this.forward, this.forwardMany = const []});
  List<Msg> get forwards => [if (forward != null) forward!, ...forwardMany];
  @override
  State<ShareInPage> createState() => _ShareInPageState();
}

class _ShareInPageState extends State<ShareInPage> {
  final _msg = TextEditingController();
  final _q = TextEditingController();
  final _picked = <String>[];
  bool _sending = false;

  SharedPayload get p => widget.payload;

  @override
  void initState() {
    super.initState();
    // un lien ou un texte seul : il devient le message, modifiable avant l'envoi
    _msg.text = p.text;
    if (p.contact != null && store.contactByKey(p.contact!) != null) _picked.add(p.contact!);
  }

  @override
  void dispose() {
    _msg.dispose();
    _q.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_picked.isEmpty || _sending) return;
    setState(() => _sending = true);
    final names = <String>[];
    var failed = 0;
    for (final key in _picked) {
      final c = store.contactByKey(key);
      if (c == null || c.rooms.isEmpty) continue;
      final room = ([...c.rooms]..sort((a, b) => b.lastTs.compareTo(a.lastTs))).first;
      try {
        final fw = widget.forwards;
        if (fw.isNotEmpty) {
          for (final f in fw) {
            await store.forwardMsg(room, f);
          }
          if (_msg.text.trim().isNotEmpty) await store.sendText(room, _msg.text.trim());
        } else {
          await sendShared(room, p, _msg.text);
        }
        names.add(c.name);
      } catch (_) {
        failed++;
      }
    }
    if (!mounted) return;
    setState(() => _sending = false);
    if (names.isEmpty) {
      toast(context, 'Envoi impossible, réessaie');
      return;
    }
    final verb = widget.forwards.isNotEmpty ? 'Transféré' : 'Envoyé';
    toast(context, failed > 0 ? '$verb à ${names.join(', ')} ($failed échec)' : '$verb à ${names.join(', ')}');
    if (_picked.length == 1 && widget.forwards.isEmpty) {
      // comme WhatsApp : on arrive dans la conversation
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: _picked.first)));
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _toCloud() async {
    final folder = cloud.items.values.any((i) => i.isFolder && i.trashed == null) ? await pickFolder(context) : '';
    if (folder == null || !mounted) return;
    setState(() => _sending = true);
    final err = await cloud.addFiles([for (final f in p.files) XFile(f.path, name: f.name, mimeType: f.mime)], folder,
        mimeOf: (f) => f.mimeType ?? 'application/octet-stream');
    if (!mounted) return;
    setState(() => _sending = false);
    if (err != null) {
      toast(context, err);
      return;
    }
    toast(context, p.files.length == 1 ? 'Rangé dans le Cloud' : '${p.files.length} fichiers rangés dans le Cloud');
    Navigator.of(context).pop();
  }

  void _toggle(Contact c) => setState(() => _picked.contains(c.key) ? _picked.remove(c.key) : _picked.add(c.key));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = AppStore.normalize(_q.text);
    final all = shareCandidates(store);
    final list = q.isEmpty ? all : all.where((c) => AppStore.normalize(c.name).contains(q)).toList();
    final chosen = [for (final k in _picked) if (store.contactByKey(k) != null) store.contactByKey(k)!];
    return Scaffold(
      appBar: AppBar(title: Text(widget.forwards.isNotEmpty ? 'Transférer à…' : 'Envoyer à…')),
      body: Column(children: [
        if (widget.forwards.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(14),
                border: Border(left: BorderSide(color: scheme.primary, width: 3)),
              ),
              child: Text(
                widget.forwards.length > 1
                    ? '${widget.forwards.length} messages\n${widget.forwards.map((f) => f.caption ?? f.body).join('\n')}'
                    : [widget.forwards.first.body, if (widget.forwards.first.caption != null) widget.forwards.first.caption!].join('\n'),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        if (p.files.isNotEmpty) _Preview(files: p.files),
        // comme « Enregistrer dans Drive » : ranger dans le Cloud de la maison, sans l'envoyer à personne
        if (p.files.isNotEmpty && widget.forwards.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              onPressed: _sending ? null : _toCloud,
              icon: const Icon(Icons.cloud_upload_outlined),
              label: const Text('Ranger dans le Cloud'),
            ),
          ),
        if (p.tooBig > 0 || p.failed > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              [
                if (p.tooBig > 0) '${p.tooBig} fichier${p.tooBig > 1 ? 's' : ''} trop lourd${p.tooBig > 1 ? 's' : ''}',
                if (p.failed > 0) '${p.failed} fichier${p.failed > 1 ? 's' : ''} illisible${p.failed > 1 ? 's' : ''}',
              ].join(' · '),
              style: TextStyle(color: scheme.error, fontSize: 13),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            controller: _msg,
            minLines: 1,
            maxLines: 4,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: p.files.isEmpty && widget.forwards.isEmpty ? 'Message' : 'Ajouter un message…',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
              isDense: true,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: TextField(
            controller: _q,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: 'Rechercher',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _q.text.isEmpty
                  ? null
                  : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_q.clear)),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: list.length + (q.isEmpty ? 1 : 0),
            itemBuilder: (_, i) {
              if (q.isEmpty && i == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                  child: Text('RÉCENTS', style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, letterSpacing: 0.5)),
                );
              }
              final c = list[q.isEmpty ? i - 1 : i];
              final on = _picked.contains(c.key);
              return ListTile(
                leading: ContactAvatar(contact: c, radius: 20),
                title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Icon(on ? Icons.check_circle_rounded : Icons.circle_outlined,
                    color: on ? scheme.primary : scheme.outlineVariant),
                onTap: () => _toggle(c),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: AnimatedSize(
            duration: const Duration(milliseconds: 180),
            child: chosen.isEmpty
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                    child: Row(children: [
                      Expanded(
                        child: Text(chosen.map((c) => c.name).join(', '),
                            maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(width: 12),
                      FloatingActionButton(
                        heroTag: 'partager',
                        onPressed: _sending ? null : _send,
                        tooltip: 'Envoyer',
                        child: _sending
                            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                            : const Icon(Icons.send_rounded),
                      ),
                    ]),
                  ),
          ),
        ),
      ]),
    );
  }
}

class _Preview extends StatelessWidget {
  final List<SharedFile> files;
  const _Preview({required this.files});

  static String _size(int b) => b >= 1024 * 1024 ? '${(b / 1024 / 1024).toStringAsFixed(1)} Mo' : '${(b / 1024).ceil()} Ko';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 112,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        itemCount: files.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final f = files[i];
          if (f.isImage) {
            return ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.file(File(f.path), width: 100, height: 100, fit: BoxFit.cover, cacheWidth: 240,
                  errorBuilder: (_, _, _) => _tile(scheme, f)),
            );
          }
          return _tile(scheme, f);
        },
      ),
    );
  }

  Widget _tile(ColorScheme scheme, SharedFile f) => Container(
        width: 100,
        height: 100,
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(14)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(f.isVideo ? Icons.movie_outlined : Icons.insert_drive_file_outlined, color: scheme.primary),
          const SizedBox(height: 4),
          Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11)),
          Text(_size(f.size), style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant)),
        ]),
      );
}
