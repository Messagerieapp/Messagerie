import 'package:flutter/foundation.dart';
import '../broadcast/broadcast_page.dart';
import '../chat/starred_page.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../notifications/duplicates_page.dart';

import '../help/guide_page.dart';
import '../mail/mail_page.dart';
import '../tidy/regroup_page.dart';
import '../tidy/analysis.dart';
import '../tidy/tidy_page.dart';
import '../../core/app.dart';
import '../chat/conversation.dart';
import '../common/widgets.dart';
import '../focus/focus.dart';
import '../networks/bridge_health.dart';
import '../networks/networks_page.dart';
import 'birthday_banner.dart';
import '../agenda/agenda.dart';
import '../agenda/agenda_banner.dart';
import '../parcels/parcel_banner.dart';
import 'contact_page.dart';
import 'device_contacts.dart';
import '../snapchat/snap.dart';
import 'directory_page.dart';
import '../update/updater.dart';
import '../search/search_page.dart';
import '../settings/settings_page.dart';
import '../settings/settings_search.dart';
import 'merge.dart';
import 'tags.dart';
import 'pub.dart';
import 'unanswered.dart';
import '../chat/schedule.dart';
import 'mute.dart';
import 'trash_page.dart';

/// Écran principal : la liste des conversations unifiées.
class HomePage extends StatefulWidget {
  final PreferredSizeWidget? selector; // accueil : sélecteur Messages / E-mails sous le titre
  final VoidCallback? onShowMail; // menu ⋮ → E-mails bascule sur l'onglet au lieu d'ouvrir une page
  final TextEditingController? searchController; // recherche partagée avec l'onglet E-mails
  final FocusNode? searchFocus;
  /// Onglet de l'accueil réglé sur une étiquette (ex. famille) ou un réseau (ex. whatsapp), et son nom.
  final String? presetTag;
  final String? presetNetwork;
  final String? tabTitle;
  const HomePage(
      {super.key,
      this.selector,
      this.onShowMail,
      this.searchController,
      this.searchFocus,
      this.presetTag,
      this.presetNetwork,
      this.tabTitle});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _ownSearch = TextEditingController();
  TextEditingController get _sc => widget.searchController ?? _ownSearch;
  String? _selected;
  String _query = '';
  Network? _filter;
  bool _reorderChips = false;
  String? _tag; // « pro » (pro, et pro avec exception) ou « famille » : seulement ces conversations
  bool _favTab = false;
  // filtre « Non lus » (cumulable avec une étiquette ou un réseau) ; une conversation ouverte
  // depuis ce filtre y reste jusqu'à ce qu'on le quitte, pour ne pas sauter sous le doigt
  bool _unreadOnly = false;
  final Set<String> _keptUnread = {};
  final Set<String> _picked = {};
  bool _picking = false;

  bool get _wide => MediaQuery.of(context).size.width >= 820;

  // PC : largeur de la liste des conversations (glissée par l'utilisateur, gardée d'une fois sur l'autre)
  static const double _kListW = 380;
  double _listW = _kListW;
  double _listWidthFor(double total) => _listW.clamp(260.0, (total - 360).clamp(260.0, 2000.0)).toDouble();

  Future<void> _loadListWidth() async {
    final w = (await SharedPreferences.getInstance()).getDouble('pcListWidth');
    if (w != null && mounted) setState(() => _listW = w);
  }

  Future<void> _saveListWidth() async {
    _listW = _listWidthFor(MediaQuery.of(context).size.width);
    await (await SharedPreferences.getInstance()).setDouble('pcListWidth', _listW);
  }

  @override
  void initState() {
    super.initState();
    Agenda.instance.start();
    _query = widget.searchController?.text ?? '';
    if (widget.presetTag == 'unread') {
      _unreadOnly = true;
    } else if (widget.presetTag != null) {
      _tag = widget.presetTag;
    }
    _filter = Network.values.where((n) => n.name == widget.presetNetwork).firstOrNull;
    _loadListWidth();
    PubCardGate.init().then((_) {
      if (mounted && PubCardGate.showThisSession) setState(() {});
    });
    // contacts du téléphone : complètent les fiches (numéros, anniversaires…), accès demandé une seule fois
    Future.delayed(const Duration(seconds: 4), DeviceContacts.autoSync);
    // une fois : proposer de supprimer les notifications en double (SMS, WhatsApp…)
    if (SnapBridge.available) Future.delayed(const Duration(seconds: 10), _suggestDuplicates);
    // Snapchat / TikTok ne sont plus relayés (2.9.95) : on recopie une dernière fois ce qui attendait encore
    Future.delayed(const Duration(seconds: 6), SnapBridge.drain);
  }

  Future<void> _suggestDuplicates() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool('dupSuggested') == true || !mounted) return;
    await p.setBool('dupSuggested', true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 12),
        content: const Text('Deux notifications pour un même SMS ou message ? Garde seulement celle de Messagerie.'),
        action: SnackBarAction(
          label: 'Régler',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DuplicatesPage())),
        ),
      ),
    );
  }

  /// Appui long sur une conversation : lu / non lu, ou sélection pour regrouper.
  Future<void> _rowMenu(Contact c) async {
    final unread = c.isUnread;
    final v = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      // pleine hauteur permise : sinon la feuille est limitée à ~56 % de l'écran et « Supprimer » est coupé
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
         padding: const EdgeInsets.only(bottom: 12),
         child: ListTileTheme(
          data: const ListTileThemeData(visualDensity: VisualDensity(vertical: -2)),
          child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(c.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ),
            ListTile(
              leading: Icon(unread ? Icons.mark_chat_read_outlined : Icons.mark_chat_unread_outlined),
              title: Text(unread ? 'Marquer comme lu' : 'Marquer comme non lu'),
              onTap: () => Navigator.pop(ctx, 'unread'),
            ),
            ListTile(
              leading: Icon(store.isPinned(c.key) ? Icons.push_pin : Icons.push_pin_outlined),
              title: Text(store.isPinned(c.key) ? 'Ne plus épingler' : 'Épingler en haut'),
              onTap: () => Navigator.pop(ctx, 'pin'),
            ),
            ListTile(
              leading: const Icon(Icons.notifications_active_outlined),
              title: Text(store.reminderOf(c.key) != null ? 'Retirer le rappel' : 'Me le rappeler'),
              subtitle: store.reminderOf(c.key) != null
                  ? Text('Prévu ${whenLabel(DateTime.fromMillisecondsSinceEpoch(store.reminderOf(c.key)!))}')
                  : const Text('Pour ne pas oublier de répondre'),
              onTap: () => Navigator.pop(ctx, 'remind'),
            ),
            ListTile(
              leading: Icon(store.mutedUntil(c.key) != null ? Icons.notifications_rounded : Icons.notifications_off_outlined),
              title: Text(store.mutedUntil(c.key) != null ? 'Réactiver les notifications' : 'Couper les notifications'),
              subtitle: store.mutedUntil(c.key) != null
                  ? Text(mutedLabel(store.mutedUntil(c.key)!))
                  : const Text('1 heure, 8 heures, 1 semaine ou toujours'),
              onTap: () => Navigator.pop(ctx, 'mute'),
            ),
            ListTile(
              leading: const Icon(Icons.label_outline),
              title: const Text('Étiquette'),
              subtitle: const Text('Pro, Perso, Famille ou personnalisée'),
              onTap: () => Navigator.pop(ctx, 'tag'),
            ),
            ListTile(
              leading: const Icon(Icons.checklist_rounded),
              title: const Text('Sélectionner'),
              subtitle: const Text('Pour en supprimer ou en regrouper plusieurs'),
              onTap: () => Navigator.pop(ctx, 'pick'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('Supprimer', style: TextStyle(color: Colors.red)),
              subtitle: const Text('Va dans la corbeille, récupérable'),
              onTap: () => Navigator.pop(ctx, 'trash'),
            ),
          ],
          ),
         ),
        ),
      ),
    );
    if (v == 'unread') await store.setMarkedUnread(c, !unread);
    if (v == 'pin') await store.togglePin(c.key);
    if (v == 'mute' && mounted) await muteMenu(context, c);
    if (v == 'remind' && mounted) {
      if (store.reminderOf(c.key) != null) {
        await store.setReminder(c.key, null);
      } else {
        final at = await pickScheduleTime(context);
        if (at != null) {
          await store.setReminder(c.key, at.millisecondsSinceEpoch);
          if (mounted) toast(context, 'Je te le rappelle ${whenLabel(at)}');
        }
      }
    }
    if (v == 'trash') await _trash([c.key]);
    if (v == 'tag' && mounted) {
      final cur = {
        ...store.tagsOf(c.key, rooms: c.rooms),
        if (c.rooms.any((r) => store.isProRoom(r, contactKey: c.key))) 'pro',
      };
      final t = await pickTags(context, current: cur, title: c.name);
      if (t != null) await store.setTags(c.key, t);
    }
    if (v == 'pick' && mounted) {
      if (mounted) setState(() {
        _picking = true;
        _picked.add(c.key);
      });
    }
  }

  void _open(String key) {
    if (_unreadOnly) _keptUnread.add(key);
    if (_wide) {
      if (mounted) setState(() => _selected = key);
    } else {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConversationPage(contactKey: key)));
    }
  }

  void _togglePick(String key) => setState(() {
    if (!_picked.remove(key)) _picked.add(key);
  });

  void _stopPicking() => setState(() {
    _picking = false;
    _picked.clear();
  });

  /// Corbeille (récupérable), avec « Annuler ».
  Future<void> _trash(List<String> keys) async {
    if (keys.isEmpty) return;
    await store.trashAll(keys);
    if (!mounted) return;
    _stopPicking();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          keys.length == 1 ? 'Conversation mise à la corbeille' : '${keys.length} conversations mises à la corbeille',
        ),
        action: SnackBarAction(label: 'Annuler', onPressed: () => store.restoreAll(keys)),
      ),
    );
  }

  /// Tri rapide : coche d'un coup les conversations d'une catégorie (vieilles, pas en français…).
  void _selectCategory(String cat) {
    final r = analyseForTidy(oldMonths: 12);
    final items = switch (cat) {
      'old' => r.old,
      'lang' => r.language,
      'script' => r.script,
      _ => r.weird,
    };
    if (mounted) setState(() => _picked.addAll(items.map((i) => i.contact.key)));
    if (items.isEmpty) toast(context, 'Aucune conversation dans cette catégorie');
  }

  Future<void> _merge(List<Contact> contacts) async {
    if (contacts.length < 2) return;
    final key = await showDialog<String>(
      context: context,
      builder: (_) => MergeDialog(contacts: contacts),
    );
    if (key == null || !mounted) return;
    _stopPicking();
    final c = store.contactByKey(key);
    toast(context, '${c?.name ?? 'Contact'} regroupe maintenant ${c?.rooms.length ?? ''} identités');
    if (_wide) setState(() => _selected = key);
  }

  @override
  Widget build(BuildContext context) {
    // touche retour du téléphone : d'abord effacer la recherche en cours (au lieu de quitter l'appli)
    return ListenableBuilder(
      listenable: _sc,
      builder: (context, child) => PopScope(
        canPop: _sc.text.isEmpty && _query.isEmpty,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _sc.clear();
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => _query = '');
        },
        child: child!,
      ),
      child: _content(context),
    );
  }

  Widget _content(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final list = _buildList(context);
        if (!_wide) return list;
        final sel = _selected == null ? null : store.contactByKey(_selected!);
        return Scaffold(
          body: Row(
            children: [
              // largeur de la liste réglable : glisser la bande verticale (double-clic = largeur d'origine)
              SizedBox(width: _listWidthFor(MediaQuery.of(context).size.width), child: list),
              _SplitHandle(
                onDrag: (dx) => setState(() => _listW = _listWidthFor(MediaQuery.of(context).size.width) + dx),
                onDragEnd: _saveListWidth,
                onReset: () {
                  setState(() => _listW = _kListW);
                  _saveListWidth();
                },
              ),
              Expanded(
                child: sel == null
                    ? const _EmptyPane()
                    : ConversationView(
                        key: ValueKey(sel.key),
                        contactKey: sel.key,
                        onKeyChanged: (k) => setState(() => _selected = k),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  PreferredSizeWidget _appBar(BuildContext context) {
    if (_picking) {
      return AppBar(
        leading: IconButton(icon: const Icon(Icons.close), tooltip: 'Annuler', onPressed: _stopPicking),
        title: Text(_picked.isEmpty ? 'Sélection' : '${_picked.length}'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Trier',
            icon: const Icon(Icons.filter_list),
            onSelected: _selectCategory,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'old',
                child: ListTile(leading: Icon(Icons.history), title: Text('Rien depuis 1 an')),
              ),
              PopupMenuItem(
                value: 'lang',
                child: ListTile(leading: Icon(Icons.language), title: Text('Pas en français')),
              ),
              PopupMenuItem(
                value: 'script',
                child: ListTile(leading: Icon(Icons.translate), title: Text('Autre alphabet')),
              ),
              PopupMenuItem(
                value: 'weird',
                child: ListTile(leading: Icon(Icons.dialpad), title: Text('Numéros inconnus ou bizarres')),
              ),
            ],
          ),
          IconButton(
            tooltip: 'Étiquette (Pro, Perso, Famille)',
            icon: const Icon(Icons.label_outline),
            onPressed: _picked.isEmpty
                ? null
                : () async {
                    final t = await pickTags(
                      context,
                      title: 'Ajouter à ${_picked.length} conversation(s)',
                      done: 'Ajouter',
                    );
                    if (t == null || t.isEmpty) return;
                    await store.addTagsMany(_picked.toList(), t);
                    if (mounted) {
                      toast(context, 'Étiquettes ajoutées : ${t.map(tagName).join(', ')}');
                      _stopPicking();
                    }
                  },
          ),
          IconButton(
            tooltip: 'Mettre à la corbeille',
            icon: const Icon(Icons.delete_outline),
            onPressed: _picked.isEmpty ? null : () => _trash(_picked.toList()),
          ),
          IconButton(
            tooltip: 'Regrouper (même personne)',
            icon: const Icon(Icons.merge_type),
            onPressed: _picked.length >= 2
                ? () => _merge(_picked.map(store.contactByKey).whereType<Contact>().toList())
                : null,
          ),
          const SizedBox(width: 4),
        ],
      );
    }
    final trash = store.trashed.length;
    final me = (store.myUserId ?? ' ').substring(1).split(':').first;
    return AppBar(
      // ta photo en haut à gauche ouvre les Réglages, comme sur iPhone
      leading: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: IconButton(
          tooltip: 'Réglages',
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
          icon: PlainAvatar(name: me, radius: 17),
        ),
      ),
      title: Text(widget.tabTitle ?? 'Messages', style: const TextStyle(fontWeight: FontWeight.w700)),
      bottom: widget.selector,
      actions: [
        if (store.proSplit) const FocusButton(),
        IconButton(
          tooltip: 'Contacts',
          icon: const Icon(Icons.contacts_outlined),
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => DirectoryPage(
                onOpenCard: (k) {
                  if (k.startsWith('chat:')) return _open(k.substring(5));
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => ContactPage(
                        contactKey: k,
                        onKeyChanged: (_) {},
                        onMessage: () {
                          if (_wide)
                            Navigator.of(context).popUntil((r) => r.isFirst); // PC : la conversation s'affiche à droite
                          _open(k);
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
        PopupMenuButton<String>(
          tooltip: 'Plus',
          onSelected: (v) {
            switch (v) {
              case 'merge':
                Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const RegroupPage())).then((r) {
                  if (r == 'manual' && mounted) setState(() => _picking = true);
                });
              case 'mail':
                widget.onShowMail != null ? widget.onShowMail!() : openMail(context);
              case 'tidy':
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TidyPage()));
              case 'pub':
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PubSuggestionsPage()));
              case 'guide':
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GuidePage()));
              case 'broadcast':
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BroadcastPage()));
              case 'stars':
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const StarredPage()));
              case 'trash':
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => TrashPage(onOpen: _open)));
              case 'settings':
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage()));
            }
          },
          itemBuilder: (_) => [
            if (widget.selector == null)
              const PopupMenuItem(
                value: 'mail',
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.mail_outline),
                  title: Text('E-mails'),
                ),
              ),
            const PopupMenuItem(
              value: 'broadcast',
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.forward_to_inbox_outlined),
                title: Text('Mailing (message à plusieurs)'),
              ),
            ),
            PopupMenuItem(
              value: 'stars',
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.star_outline_rounded),
                title: Text(store.data.starred.isEmpty ? 'Messages importants' : 'Messages importants (${store.data.starred.length})'),
              ),
            ),
            const PopupMenuItem(
              value: 'merge',
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.group_add_outlined),
                title: Text('Regrouper mes contacts'),
              ),
            ),
            const PopupMenuItem(
              value: 'tidy',
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.cleaning_services_outlined),
                title: Text('Faire le tri'),
              ),
            ),
            const PopupMenuItem(
              value: 'pub',
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.campaign_outlined),
                title: Text('Suggérer des contacts comme pub'),
              ),
            ),
            PopupMenuItem(
              value: 'trash',
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.delete_outline),
                title: Text(trash > 0 ? 'Corbeille ($trash)' : 'Corbeille'),
              ),
            ),
            const PopupMenuItem(
              value: 'settings',
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.settings_outlined),
                title: Text('Réglages'),
              ),
            ),
            const PopupMenuItem(
              value: 'guide',
              child: ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.help_outline), title: Text('Guide')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildList(BuildContext context) {
    if (!store.proSplit && (_tag == 'pro' || _tag == 'perso')) _tag = null; // séparation pro / perso désactivée
    final favMode = store.settings.favoritesMode;
    var contacts = store.contacts();
    if (favMode == 'tab' && _favTab) contacts = store.favorites;
    if (_filter != null) contacts = contacts.where((c) => store.networksOf(c).contains(_filter)).toList();
    if (_tag != null) contacts = contacts.where((c) => store.hasTag(c, _tag!)).toList();
    if (_unreadOnly) contacts = contacts.where((c) => c.isUnread || _keptUnread.contains(c.key)).toList();
    // « Tout » sans recherche : sans les étiquettes « Masquer dans Tout » (ex. Pub)
    if (_tag == null && _query.isEmpty && !(favMode == 'tab' && _favTab)) {
      contacts = contacts.where((c) => !store.hiddenInAll(c)).toList();
    }
    // ouverte pour un envoi groupé et restée sans réponse : elle n'apparaît que dans Mailing (et la recherche)
    if (_query.isEmpty) contacts = contacts.where((c) => !store.onlyMailing(c)).toList();
    if (_query.isNotEmpty) {
      final q = AppStore.normalize(_query);
      contacts = contacts.where((c) => AppStore.normalize(c.name).contains(q)).toList();
    }
    if (_query.isEmpty) contacts = store.pinnedFirst(contacts);
    final showExtras = !_picking && _query.isEmpty && _filter == null && _tag == null && !_unreadOnly;
    final favs = favMode == 'bubbles' && showExtras ? store.favorites : const <Contact>[];
    final suggestion = showExtras ? store.suggestions.firstOrNull : null;

    final now = DateTime.now();
    final hiddenPro = store.settings.proMuted(now) ? store.contacts(focus: false).length - store.contacts().length : 0;
    final birthdays = _picking
        ? const <Contact>[]
        : store
              .contacts(focus: false)
              .where((c) => isBirthdayToday(store.cardOf(c.key)['birthday'] as String?) && !store.birthdayDismissed(c.key))
              .toList();
    // la recherche reste en haut, même quand on fait défiler la liste
    final search = Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: TextField(
          controller: _sc,
          focusNode: widget.searchFocus,
          decoration: InputDecoration(
            hintText: widget.selector != null
                ? 'Rechercher (contacts, messages)'
                : 'Rechercher (contacts, messages, e-mails)',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: clearSearch(_sc, onCleared: () => setState(() => _query = '')),
            filled: true,
            fillColor: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
            border: const OutlineInputBorder(
              borderRadius: BorderRadius.all(Radius.circular(24)),
              borderSide: BorderSide.none,
            ),
            isDense: true,
          ),
          onChanged: (v) => setState(() => _query = v),
        ),
      );
    final header = <Widget>[
      if (!_picking) const UpdateBanner(),
      if (!_picking) const BridgeHealthBanner(),
      if (store.settings.proMuted(now) && !_picking)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: Material(
            color: const Color(0xFF5856D6).withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(14),
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.work_off_rounded, color: Color(0xFF5856D6)),
              title: Text(
                store.settings.focusMode == 'all_off' ? 'Totalement off' : 'Off travail',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                hiddenPro > 0
                    ? '$hiddenPro conversation${hiddenPro > 1 ? 's' : ''} pro masquée${hiddenPro > 1 ? 's' : ''}'
                    : 'Le pro est en pause',
              ),
              trailing: TextButton(onPressed: () => showFocusSheet(context), child: const Text('Changer')),
            ),
          ),
        ),
      for (final c in birthdays) BirthdayBanner(contact: c, onOpen: () => _open(c.key)),
      if (showExtras) const AgendaBanners(),
      if (showExtras) ParcelBanner(onOpen: _open),
      if (showExtras) UnansweredBanner(onOpen: _open),
      if (store.syncError != null)
        Container(
          width: double.infinity,
          color: Theme.of(context).colorScheme.errorContainer,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.cloud_off_rounded, size: 18, color: Theme.of(context).colorScheme.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Hors ligne : tu vois la copie enregistrée. Reconnexion automatique…',
                  style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      SizedBox(
        height: 44,
        child: _reorderChips
            ? ChipReorderBar(onDone: () => setState(() => _reorderChips = false))
            : ChipCarousel(
                children: [
                  // ordre et puces visibles : appui long sur une puce (ou Réglages → Étiquettes)
                  for (final id in chipOrder())
                    if (!store.data.hiddenChips.contains(id))
                      if (id == 'all') ...[
                        if (favMode == 'tab') ...[
                          _chip(label: 'Tous', selected: !_favTab, onTap: () => setState(() => _favTab = false)),
                          _chip(
                            label: 'Favoris',
                            icon: Icons.star_rounded,
                            selected: _favTab,
                            onTap: () => setState(() => _favTab = true),
                          ),
                        ] else
                          _chip(
                            label: 'Tout',
                            count: store.unreadForChip(tag: 'all'),
                            selected: _filter == null && _tag == null && !_unreadOnly,
                            onTap: () => setState(() {
                              _filter = null;
                              _tag = null;
                              _unreadOnly = false;
                              _keptUnread.clear();
                            }),
                          ),
                      ] else if (id == 'unread')
                        // « Non lus » : seulement les conversations à lire (cumulable avec une étiquette ou un réseau)
                        _chip(
                          label: 'Non lus',
                          icon: Icons.mark_chat_unread_rounded,
                          count: store.unreadForChip(tag: 'all'),
                          selected: _unreadOnly,
                          onTap: () => setState(() {
                            _unreadOnly = !_unreadOnly;
                            _keptUnread.clear();
                          }),
                        )
                      else if (id == 'mailing')
                        // section à part : les envois groupés ne remontent pas dans la liste des conversations
                        _chip(
                          label: 'Mailing',
                          icon: chipIcon(id),
                          selected: false,
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BroadcastPage())),
                        )
                      else
                        _chip(
                          label: tagName(id),
                          icon: tagIcon(id),
                          count: store.unreadForChip(tag: id),
                          selected: _tag == id,
                          onTap: () => setState(() => _tag = _tag == id ? null : id),
                        ),
                  for (final n in store.usedNetworks)
                    _chip(
                      label: n.label,
                      dot: n.color,
                      count: store.unreadForChip(network: n),
                      selected: _filter == n,
                      onTap: () => setState(() => _filter = _filter == n ? null : n),
                    ),
                ],
              ),
      ),
      if (showExtras && PubCardGate.showThisSession && pubCandidates().isNotEmpty) PubSuggestionCard(candidates: pubCandidates()),
      if (suggestion != null)
        _SuggestionCard(suggestion: suggestion, onMerge: () => _merge([suggestion.a, suggestion.b])),
      if (favs.isNotEmpty) _FavoritesRow(favorites: favs, onOpen: _open),
    ];

    return Scaffold(
      appBar: _appBar(context),
      body: Column(
        children: [
          search,
          Expanded(child: _listBody(context, header, contacts)),
        ],
      ),
    );
  }

  Widget _listBody(BuildContext context, List<Widget> header, List<Contact> contacts) {
    return !store.initialSyncDone
          ? Column(
              children: [
                ...header.take(1),
                const Expanded(child: LoadingConversations()),
              ],
            )
          // tirer vers le bas en haut de la liste : actualiser les conversations
          : RefreshIndicator(
              onRefresh: () async {
                await store.refresh();
                unawaited(BridgeHealth.check(force: true));
              },
              child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverList(delegate: SliverChildListDelegate(header)),
                if (contacts.isEmpty && _query.trim().isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: _unreadOnly
                          ? const Column(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.check_circle_outline_rounded, size: 48, color: Colors.green),
                              SizedBox(height: 8),
                              Text('Tout est lu', textAlign: TextAlign.center),
                            ])
                          : _favTab
                          ? const Text(
                              'Pas encore de favoris.\nOuvre une conversation puis touche ☆.',
                              textAlign: TextAlign.center,
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Text('Aucune conversation', textAlign: TextAlign.center),
                                const SizedBox(height: 12),
                                FilledButton.icon(
                                  onPressed: () =>
                                      Navigator.of(context)
                                          .push(MaterialPageRoute(builder: (_) => const NetworksPage(firstRun: true))),
                                  icon: const Icon(Icons.link),
                                  label: const Text('Connecter mes messageries'),
                                ),
                              ],
                            ),
                    ),
                  )
                else
                  SliverList.builder(
                    itemCount: contacts.length,
                    itemBuilder: (context, i) {
                      final c = contacts[i];
                      return ContactTile(
                        contact: c,
                        selected: _wide && c.key == _selected,
                        picking: _picking,
                        picked: _picked.contains(c.key),
                        onLongPress: _picking ? () => _togglePick(c.key) : () => _rowMenu(c),
                        onTap: () => _picking ? _togglePick(c.key) : _open(c.key),
                      );
                    },
                  ),
                // recherche unique : sous les contacts, les messages puis les e-mails
                if (_query.trim().length >= 2 && !_picking)
                  SliverToBoxAdapter(
                    child: GlobalSearchResults(
                      query: _query,
                      network: _filter,
                      onOpen: _open,
                      includeMail: widget.selector == null,
                      tag: _tag,
                    ),
                  ),
                // en bas, discrètement : les réglages qui correspondent (« pub » → Étiquettes)
                if (_query.trim().length >= 2 && !_picking)
                  SliverToBoxAdapter(child: SettingsSearchResults(query: _query)),
              ],
            ));
  }

  Widget _chip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    Color? dot,
    IconData? icon,
    int count = 0,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(4),
      child: GestureDetector(
        // appui long : les puces gigotent et se déplacent du doigt
        onLongPress: dot == null ? () => setState(() => _reorderChips = true) : null,
        child: ChoiceChip(
          avatar: dot != null
              ? CircleAvatar(backgroundColor: dot, radius: 6)
              : icon != null
              ? Icon(icon, size: 18, color: Colors.amber)
              : null,
          showCheckmark: false,
          // nombre de messages non lus de la puce, en pastille
          label: count <= 0
              ? Text(label)
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(label),
                  const SizedBox(width: 6),
                  Container(
                    constraints: const BoxConstraints(minWidth: 18),
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    decoration: BoxDecoration(color: scheme.primary, borderRadius: BorderRadius.circular(9)),
                    child: Text(count > 99 ? '99+' : '$count',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onPrimary, fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
                ]),
          selected: selected,
          onSelected: (_) => onTap(),
        ),
      ),
    );
  }
}

class _EmptyPane extends StatelessWidget {
  const _EmptyPane();
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const NetworkDotsLogo(size: 36),
          const SizedBox(height: 16),
          Text('Choisis une conversation', style: Theme.of(context).textTheme.titleMedium),
        ],
      ),
    );
  }
}

/// Favoris en ronds, comme des stories.
class _FavoritesRow extends StatelessWidget {
  final List<Contact> favorites;
  final ValueChanged<String> onOpen;
  const _FavoritesRow({required this.favorites, required this.onOpen});
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 96,
      child: ChipCarousel(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          for (final c in favorites)
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => onOpen(c.key),
              child: SizedBox(
                width: 76,
                child: Column(
                  children: [
                    const SizedBox(height: 6),
                    Badge(
                      isLabelVisible: c.unread > 0,
                      label: Text('${c.unread}'),
                      child: ContactAvatar(contact: c, radius: 27),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      c.name.split(' ').first,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// « Ces deux contacts semblent être la même personne. »
class _SuggestionCard extends StatelessWidget {
  final MergeSuggestion suggestion;
  final VoidCallback onMerge;
  const _SuggestionCard({required this.suggestion, required this.onMerge});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String who(Contact c) => '${c.name} (${store.networksOf(c).map((n) => n.label).join(', ')})';
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      color: scheme.secondaryContainer.withValues(alpha: 0.6),
      elevation: 0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ContactAvatar(contact: suggestion.a, radius: 16),
                ContactAvatar(contact: suggestion.b, radius: 16),
                const SizedBox(width: 8),
                Expanded(child: Text('Même personne ?', style: Theme.of(context).textTheme.titleSmall)),
                IconButton(
                  tooltip: 'Ne plus proposer de regroupements',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () async {
                    final off = await confirm(
                      context,
                      'Suggestions de regroupement',
                      'Ne plus proposer de regroupements automatiquement ? Tu peux les réactiver dans les Réglages.',
                      ok: 'Désactiver',
                    );
                    if (off) {
                      store.settings.suggestions = false;
                      await store.saveSettings();
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text('${who(suggestion.a)} et ${who(suggestion.b)}'),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: () => store.dismissSuggestion(suggestion), child: const Text('Non')),
                FilledButton.tonal(onPressed: onMerge, child: const Text('Regrouper')),
                const SizedBox(width: 8),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class ContactTile extends StatelessWidget {
  final Contact contact;
  final bool selected;
  final bool picking;
  final bool picked;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;
  const ContactTile({
    super.key,
    required this.contact,
    required this.onTap,
    this.onLongPress,
    this.selected = false,
    this.picking = false,
    this.picked = false,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final last = contact.lastMsg;
    final lastRoom = last == null ? null : store.rooms[last.roomId];
    final lastNet = lastRoom == null ? null : store.networkOf(lastRoom);
    final unread = contact.unread;
    final isUnread = contact.isUnread;
    final fav = store.isFavorite(contact.key);
    final draft = store.draftFor(contact.key);
    final accent = lastNet?.color ?? Theme.of(context).colorScheme.primary;
    // groupe : qui est dedans, à côté du nom (sauf si le nom est déjà la liste)
    final members = store.membersLabel(contact);
    final showMembers = members.isNotEmpty && AppStore.normalize(members) != AppStore.normalize(contact.name);
    return ListTile(
      selected: selected || picked,
      // non lu : toute la ligne ressort, teintée de la couleur du réseau
      tileColor: isUnread
          ? accent.withValues(alpha: Theme.of(context).brightness == Brightness.dark ? 0.22 : 0.12)
          : null,
      onTap: onTap,
      onLongPress: onLongPress,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12),
      leading: picking
          ? SizedBox(
              width: 52,
              child: Checkbox(value: picked, onChanged: (_) => onTap()),
            )
          : ContactAvatar(contact: contact),
      title: Row(
        children: [
          Flexible(
            child: Text(
              contact.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: isUnread ? FontWeight.w700 : FontWeight.w500),
            ),
          ),
          if (fav)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(Icons.star_rounded, size: 16, color: Colors.amber),
            ),
          if (store.isPinned(contact.key))
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(Icons.push_pin, size: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          if (store.mutedUntil(contact.key) != null)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(Icons.notifications_off_rounded, size: 14, color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          if (store.reminderOf(contact.key) != null)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(Icons.notifications_active,
                  size: 15,
                  color: store.reminderDue(contact.key)
                      ? Colors.orange
                      : Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          if (showMembers)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(members,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
            ),
        ],
      ),
      subtitle: store.typingIn(contact).isNotEmpty
          // « écrit… » en direct dans la liste, comme WhatsApp
          ? Text(
              store.typingIn(contact).length == 1 && !contact.rooms.any(store.isGroup)
                  ? 'écrit…'
                  : '${store.typingIn(contact).map((n) => n.split(' ').first).join(', ')} écrit…',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Theme.of(context).colorScheme.primary, fontStyle: FontStyle.italic),
            )
          : draft.isNotEmpty
          ? Text.rich(
              TextSpan(children: [
                const TextSpan(text: 'Brouillon : ', style: TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
                TextSpan(text: draft.replaceAll('\n', ' ')),
              ]),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )
          : last == null
          ? null
          : Row(
              children: [
                if (lastNet != null) ...[Icon(Icons.circle, size: 8, color: lastNet.color), const SizedBox(width: 6)],
                Expanded(
                  child: Text(
                    '${last.mine ? 'Toi : ' : (lastRoom != null && store.isGroup(lastRoom) ? '${store.senderName(lastRoom, last.sender)} : ' : '')}${last.body}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: isUnread ? FontWeight.w600 : FontWeight.normal),
                  ),
                ),
              ],
            ),
      trailing:
          trailing ??
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (last != null) Text(formatShortTime(last.ts), style: Theme.of(context).textTheme.bodySmall),
              if (isUnread) ...[
                const SizedBox(height: 4),
                // « non lu » sans nombre (marqué à la main) : une pastille de taille fixe. Sans enfant ni
                // taille, un Container prend toute la largeur et écrasait le nom et l'aperçu (barre grise).
                unread > 0
                    ? Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(10)),
                        child: Text('$unread', style: const TextStyle(color: Colors.white, fontSize: 12)),
                      )
                    : Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                      ),
              ],
            ],
          ),
    );
  }
}

/// PC : la bande verticale entre la liste et la conversation, à attraper pour élargir ou rétrécir la liste.
class _SplitHandle extends StatefulWidget {
  final ValueChanged<double> onDrag;
  final VoidCallback onDragEnd;
  final VoidCallback onReset;
  const _SplitHandle({required this.onDrag, required this.onDragEnd, required this.onReset});

  @override
  State<_SplitHandle> createState() => _SplitHandleState();
}

class _SplitHandleState extends State<_SplitHandle> {
  bool _hover = false;
  bool _drag = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final on = _hover || _drag;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Tooltip(
        message: 'Glisser pour élargir · double-clic : largeur d\'origine',
        waitDuration: const Duration(milliseconds: 900),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => setState(() => _drag = true),
          onHorizontalDragUpdate: (d) => widget.onDrag(d.delta.dx),
          onHorizontalDragEnd: (_) {
            setState(() => _drag = false);
            widget.onDragEnd();
          },
          onDoubleTap: widget.onReset,
          child: SizedBox(
            width: 9,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: on ? 3 : 1,
                color: on ? scheme.primary : Theme.of(context).dividerColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Premier chargement depuis le serveur. Si la copie locale est coupée ici, ce chargement revient à chaque
/// ouverture : on l'explique, et une touche suffit pour l'éviter la prochaine fois.
class LoadingConversations extends StatelessWidget {
  const LoadingConversations({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: store,
        builder: (context, _) => Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 12),
                const Text('Chargement de tes conversations…'),
                if (!store.localCopy) ...[
                  const SizedBox(height: 24),
                  const Text(
                    kIsWeb
                        ? 'C\'est long à chaque ouverture, car rien n\'est gardé dans ce navigateur. '
                            'Sur ton propre ordinateur, garde une copie : elle est effacée quand tu te déconnectes.'
                        : 'C\'est long à chaque ouverture, car aucune copie n\'est gardée sur cet appareil.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: () => store.setLocalCopy(true),
                    child: const Text(kIsWeb ? 'C\'est mon ordinateur, garder une copie' : 'Garder une copie ici'),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
}
