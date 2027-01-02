import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../agenda/agenda.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/recovery.dart';
import '../assistant/ok_claude.dart';
import '../notifications/duplicates_page.dart';
import 'permissions_page.dart';
import 'my_apps_page.dart';

import '../../core/app.dart';
import '../../core/models.dart';
import '../../core/settings.dart';
import '../ai/ai_access_page.dart';
import '../common/widgets.dart';
import '../contacts/blocked_page.dart';
import '../contacts/device_contacts.dart';
import '../focus/focus.dart';
import '../home/home_tabs.dart';
import '../help/guide_page.dart';
import '../mail/mail_page.dart';
import '../tidy/regroup_page.dart';
import '../tidy/tidy_page.dart';
import '../media/save.dart';
import '../desktop/desktop.dart';
import '../networks/networks_page.dart';
import '../notifications/notifications.dart';
import '../mail/mail_notify.dart';
import '../notifications/dnd.dart';
import '../update/release_notes.dart';
import '../update/updater.dart';
import '../notifications/quiet_tile.dart';
import '../notifications/watch.dart';
import '../onboarding/members_page.dart';
import '../contacts/tags.dart';
import '../common/scroll_memory.dart';
import 'settings_search.dart';
import '../car/car_mode.dart';
import '../chat/chat_background.dart';
import '../chat/quick_replies.dart';
import '../chat/undo_send.dart';
import '../contacts/unanswered.dart';

/// Réglages, groupés comme sur iPhone. Ils sont enregistrés sur ton serveur :
/// identiques sur le téléphone et le PC.
class SettingsPage extends StatefulWidget {
  /// section à montrer en arrivant (recherche de réglages)
  final String? focusSection;
  const SettingsPage({super.key, this.focusSection});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final _gif = TextEditingController(text: store.settings.gifApiKey ?? '');
  bool? _bg;
  bool? _diag;
  bool _admin = false;
  bool? _contactsOk;
  bool _syncing = false;

  final _search = TextEditingController();
  ScrollController? _sc;

  /// Va jusqu'à une section et la fait ressortir un instant.
  void _goToSection(String title) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // la section peut être plus bas, pas encore construite : on descend jusqu'à la trouver
      for (var i = 0; i < 30 && _Header.keys[title]?.currentContext == null; i++) {
        final sc = _sc;
        if (sc == null || !sc.hasClients) break;
        final next = (sc.offset + 500).clamp(0.0, sc.position.maxScrollExtent);
        if (next == sc.offset) break;
        sc.jumpTo(next);
        await Future.delayed(const Duration(milliseconds: 16));
      }
      final ctx = _Header.keys[title]?.currentContext;
      if (ctx == null || !ctx.mounted) return;
      await Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 350), alignment: 0.1);
      _Header.highlight.value = title;
      Future.delayed(const Duration(seconds: 2), () {
        if (_Header.highlight.value == title) _Header.highlight.value = null;
      });
    });
  }

  @override
  void initState() {
    super.initState();
    final f = widget.focusSection;
    if (f != null) _goToSection(f);
    store.api?.isAdmin().then((v) {
      if (mounted) setState(() => _admin = v);
    });
    if (DeviceContacts.available) {
      DeviceContacts.hasPermission().then((v) {
        if (mounted) setState(() => _contactsOk = v);
      });
    }
    if (Notifications.isAndroid) {
      Notifications.instance.backgroundEnabled().then((v) => setState(() => _bg = v));
    }
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _diag = p.getBool('diagOff') != true);
    });
  }

  Future<void> _save() async {
    setState(() {});
    store.notifyListeners(); // le thème change tout de suite
    try {
      await store.saveSettings();
    } catch (_) {
      if (mounted) toast(context, 'Enregistrement impossible, réessaie quand tu seras connecté');
    }
  }

  String _hm(int m) => '${m ~/ 60}h${(m % 60).toString().padLeft(2, '0')}';

  Future<void> _pickTime(bool start) async {
    final s = store.settings;
    final cur = start ? s.workStart : s.workEnd;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60),
      helpText: start ? 'Début de journée pro' : 'Fin de journée pro',
    );
    if (t == null) return;
    final v = t.hour * 60 + t.minute;
    if (start) {
      s.workStart = v;
    } else {
      s.workEnd = v;
    }
    _save();
  }

  Future<void> _syncContacts() async {
    setState(() => _syncing = true);
    var ok = await DeviceContacts.hasPermission();
    if (!ok) ok = await DeviceContacts.requestPermission();
    var n = 0;
    if (ok) n = await DeviceContacts.sync();
    if (!mounted) return;
    setState(() {
      _syncing = false;
      _contactsOk = ok;
    });
    toast(context, ok ? (n == 0 ? 'Fiches à jour' : '$n fiches complétées') : 'Accès aux contacts refusé');
  }

  Future<void> _push(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final s = store.settings;
    final scheme = Theme.of(context).colorScheme;
    final me = store.myUserId ?? '';
    final myName = me.isEmpty ? '' : me.substring(1).split(':').first;
    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      appBar: AppBar(title: const Text('Réglages'), backgroundColor: scheme.surfaceContainerLowest),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: RememberScroll(id: 'reglages', builder: (sc) { _sc = sc; return ListView(controller: sc,
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              // ---------- Recherche ----------
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Rechercher un réglage (ex. pub, thème, batterie)',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: clearSearch(_search, onCleared: () => setState(() {})),
                    isDense: true,
                    filled: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                  ),
                ),
              ),
              if (_search.text.trim().isNotEmpty) ...[
                if (searchSettings(_search.text).isEmpty)
                  const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Aucun réglage trouvé')))
                else
                  _Group(children: [
                    for (final e in searchSettings(_search.text))
                      SettingsResultTile(
                        entry: e,
                        onTap: () {
                          if (e.page != null) {
                            _push(e.page!());
                          } else {
                            if (mounted) setState(() => _search.clear());
                            FocusScope.of(context).unfocus();
                            _goToSection(e.section!);
                          }
                        },
                      ),
                  ]),
              ] else ...[
              // ---------- Profil ----------
              _Group(
                children: [
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    leading: PlainAvatar(name: myName, radius: 28),
                    title: Text(
                      myName.isEmpty ? '' : myName[0].toUpperCase() + myName.substring(1),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text('Identifiant : ${(store.myUserId ?? '').split(':').first.replaceFirst('@', '')}'),
                  ),
                ],
              ),

              // ---------- Apparence ----------
              const SizedBox(height: 8),
              _Group(
                children: [
                  _Row(
                    leading: const _Icon(Icons.devices_outlined, Color(0xFF007AFF)),
                    title: 'Mes applis (version web, lien Android)',
                    onTap: () => _push(const MyAppsPage()),
                  ),
                  _Row(
                    leading: const _Icon(Icons.auto_awesome_outlined, Color(0xFFAF52DE)),
                    title: Updater.current.isEmpty ? 'Notes de version' : 'Notes de version (${Updater.current})',
                    onTap: () => _push(const ReleaseNotesPage()),
                  ),
                ],
              ),
              if (Notifications.isAndroid) ...[
                const SizedBox(height: 8),
                _Group(
                  children: [
                    _Row(
                      leading: const _Icon(Icons.verified_user_outlined, Color(0xFF34C759)),
                      title: 'Autorisations requises pour ta messagerie unifiée',
                      onTap: () => _push(const PermissionsPage()),
                    ),
                  ],
                ),
              ],
              const _Header('Apparence'),
              _Group(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'light', label: Text('Clair'), icon: Icon(Icons.light_mode_outlined)),
                        ButtonSegment(value: 'dark', label: Text('Sombre'), icon: Icon(Icons.dark_mode_outlined)),
                        ButtonSegment(value: 'system', label: Text('Auto'), icon: Icon(Icons.brightness_auto_outlined)),
                      ],
                      selected: {s.themeMode},
                      onSelectionChanged: (v) {
                        s.themeMode = v.first;
                        _save();
                      },
                    ),
                  ),
                  _Row(
                    title: 'Couleur de l\'appli',
                    trailing: _Dot(Color(s.accentColor)),
                    onTap: () async {
                      final c = await pickColor(context, 'Couleur de l\'appli', s.accentColor);
                      if (c == null) return;
                      s.accentColor = c;
                      _save();
                    },
                  ),
                  _Row(
                    title: 'Mes bulles et le bouton Envoyer',
                    value: s.colorMode == 'custom' ? 'Ma couleur' : 'Couleur du réseau',
                    trailing: s.colorMode == 'custom' ? _Dot(s.custom) : null,
                    onTap: () async {
                      final c = await pickColor(
                        context,
                        'Mes bulles',
                        s.customColor,
                        extra: 'Suivre le réseau (vert WhatsApp, bleu Messenger…)',
                        extraSelected: s.colorMode != 'custom',
                      );
                      if (c == null) return;
                      if (c == -1) {
                        s.colorMode = 'network';
                      } else {
                        s.colorMode = 'custom';
                        s.customColor = c;
                      }
                      _save();
                    },
                  ),
                  _Row(
                    title: 'Fond des conversations',
                    value: switch (ChatBg.of(null)) { null => 'Aucun', ChatBg(mxc: String _) => 'Photo', _ => 'Couleur' },
                    onTap: () async {
                      await _push(const BackgroundPage());
                      if (mounted) setState(() {});
                    },
                  ),
                ],
              ),
              const _Header('Couleur de chaque réseau'),
              _Group(
                children: [
                  for (final n in store.usedNetworks)
                    _Row(
                      leading: Icon(n.icon, color: n.color),
                      title: n.label,
                      trailing: _Dot(n.color),
                      onTap: () async {
                        final c = await pickColor(
                          context,
                          n.label,
                          n.color.toARGB32(),
                          extra: 'Couleur d\'origine',
                          extraSelected: !s.networkColors.containsKey(n.name),
                          extraColor: n.defaultColor,
                        );
                        if (c == null) return;
                        if (c == -1) {
                          s.networkColors.remove(n.name);
                        } else {
                          s.networkColors[n.name] = c;
                        }
                        s.applyNetworkColors();
                        _save();
                      },
                    ),
                ],
              ),

              // ---------- Messageries ----------
              const _Header('Messageries'),
              _Group(
                children: [
                  _Row(
                    leading: const _Icon(Icons.link, Color(0xFF34C759)),
                    title: 'Mes réseaux',
                    onTap: () => _push(const NetworksPage()),
                  ),
                  _Row(
                    leading: const _Icon(Icons.mail_outline, Color(0xFFEA4335)),
                    title: 'E-mail',
                    value: store.mailAccounts.isEmpty
                        ? 'À relier'
                        : store.mailAccounts.length == 1
                        ? '${store.mailAccounts.first['email']}'
                        : '${store.mailAccounts.length} boîtes',
                    onTap: () => _push(const MailAccountsPage()).then((_) => mounted ? setState(() {}) : null),
                  ),
                  if (_admin)
                    _Row(
                      leading: const _Icon(Icons.person_add_alt_1, Color(0xFF0A84FF)),
                      title: 'Personnes et comptes',
                      value: 'Voir, créer, gérer',
                      onTap: () => _push(const MembersPage()),
                    ),
                ],
              ),

              // ---------- Conversations ----------
              const _Header('Conversations'),
              _Group(
                children: [
                  _Row(
                    leading: const _Icon(Icons.bolt_rounded, Color(0xFFFF9500)),
                    title: 'Réponses rapides',
                    onTap: () => _push(const QuickRepliesPage()),
                  ),
                  _Row(
                    leading: const _Icon(Icons.tab_outlined, Color(0xFF007AFF)),
                    title: 'Onglets de l\'accueil',
                    value: homeTabs().where((t) => t.on).map((t) => t.name).join(', '),
                    onTap: () => _push(const HomeTabsPage()).then((_) => mounted ? setState(() {}) : null),
                  ),
                  _Row(
                    leading: const _Icon(Icons.star_rounded, Color(0xFFFFCC00)),
                    title: 'Favoris',
                    value: switch (s.favoritesMode) {
                      'tab' => 'Onglet',
                      'off' => 'Masqués',
                      _ => 'En haut',
                    },
                    onTap: () async {
                      final v = await _choose(context, 'Favoris', s.favoritesMode, const {
                        'bubbles': 'En ronds en haut de la liste',
                        'tab': 'Dans un onglet « Favoris »',
                        'off': 'Ne pas afficher',
                      });
                      if (v == null) return;
                      s.favoritesMode = v;
                      _save();
                    },
                  ),
                  SwitchListTile.adaptive(
                    secondary: const _Icon(Icons.event_outlined, Color(0xFFFF3B30)),
                    title: const Text('Agenda dans le bandeau'),
                    subtitle: const Text('Rendez-vous du jour de Google Agenda, comme les anniversaires'),
                    value: s.agendaBanner,
                    onChanged: (v) async {
                      s.agendaBanner = v;
                      _save();
                      if (v && Agenda.isAndroid && Agenda.instance.granted != true) {
                        await Agenda.instance.ask();
                      } else {
                        await Agenda.instance.refresh();
                      }
                    },
                  ),
                  SwitchListTile.adaptive(
                    secondary: const _Icon(Icons.inventory_2_outlined, Color(0xFFA2845E)),
                    title: const Text('Colis dans le bandeau'),
                    subtitle: const Text('Livraisons repérées dans tes SMS et e-mails'),
                    value: s.parcelBanner,
                    onChanged: (v) {
                      s.parcelBanner = v;
                      _save();
                    },
                  ),
                  if (Notifications.isAndroid)
                    SwitchListTile.adaptive(
                      secondary: const _Icon(Icons.translate_rounded, Color(0xFF32ADE6)),
                      title: const Text('Proposer la traduction'),
                      subtitle: const Text('« Traduire » sous un message en langue étrangère'),
                      value: s.translateButton,
                      onChanged: (v) {
                        s.translateButton = v;
                        _save();
                      },
                    ),
                  _Row(
                    leading: const _Icon(Icons.mark_chat_unread_outlined, Color(0xFF34C759)),
                    title: 'Rappel de réponse',
                    value: replyReminderChoices['${s.replyReminderHours}'] ?? 'Après ${s.replyReminderHours} h',
                    onTap: () async {
                      final v = await _choose(
                          context, 'Me rappeler une question sans réponse', '${s.replyReminderHours}', replyReminderChoices);
                      if (v == null) return;
                      s.replyReminderHours = int.parse(v);
                      _save();
                    },
                  ),
                  _Row(
                    leading: const _Icon(Icons.undo_rounded, Color(0xFF5E5CE6)),
                    title: 'Annuler un envoi',
                    value: undoSendChoices['${s.undoSendSeconds}'] ?? '${s.undoSendSeconds} secondes',
                    onTap: () async {
                      final v = await _choose(context, 'Pouvoir annuler pendant', '${s.undoSendSeconds}', undoSendChoices);
                      if (v == null) return;
                      s.undoSendSeconds = int.parse(v);
                      _save();
                    },
                  ),
                  SwitchListTile.adaptive(
                    secondary: const _Icon(Icons.merge_type, Color(0xFFAF52DE)),
                    title: const Text('Proposer des regroupements'),
                    value: s.suggestions,
                    onChanged: (v) {
                      s.suggestions = v;
                      if (v)
                        store.data.dismissed.removeWhere((x) => x.contains('|')); // seulement les suggestions refusées
                      _save();
                    },
                  ),
                  _Row(
                    leading: const _Icon(Icons.block, Color(0xFFFF3B30)),
                    title: 'Conversations bloquées',
                    value: '${store.blocked.length}',
                    onTap: () => _push(const BlockedPage()),
                  ),
                ],
              ),

              // ---------- Pro / perso ----------
              const _Header('Pro / perso'),
              _Group(
                children: [
                  SwitchListTile.adaptive(
                    secondary: const _Icon(Icons.work_outline, Color(0xFF8E8E93)),
                    title: const Text('Séparation pro / perso'),
                    subtitle: const Text(
                      'Valise, puce Pro, mode Off travail et horaires. Désactivée, l\'appli reste simple ; tes réglages pro sont gardés.',
                    ),
                    value: store.proSplit,
                    onChanged: (v) {
                      s.proSplit = v;
                      _save();
                    },
                  ),
                  _Row(
                    leading: const _Icon(Icons.label_outline, Color(0xFFFF9F0A)),
                    title: 'Étiquettes',
                    value: '${(store.proSplit ? 3 : 1) + store.data.customTags.length}',
                    onTap: () => _push(const TagsPage()),
                  ),
                  if (store.proSplit) ...[
                    _Row(
                      leading: const _Icon(Icons.work_outline, Color(0xFF5856D6)),
                      title: 'Mode',
                      value: focusModes[s.focusMode]?.$1 ?? '',
                      onTap: () async {
                        await showFocusSheet(context);
                        if (mounted) setState(() {});
                      },
                    ),
                    _Row(
                      leading: const _Icon(Icons.wb_sunny_outlined, Color(0xFFFF9500)),
                      title: 'Début de journée',
                      value: _hm(s.workStart),
                      onTap: () => _pickTime(true),
                    ),
                    _Row(
                      leading: const _Icon(Icons.nightlight_outlined, Color(0xFF007AFF)),
                      title: 'Fin de journée',
                      value: _hm(s.workEnd),
                      onTap: () => _pickTime(false),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final (i, d) in const ['L', 'M', 'M', 'J', 'V', 'S', 'D'].indexed)
                            FilterChip(
                              label: Text(d),
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              labelPadding: const EdgeInsets.symmetric(horizontal: 2),
                              selected: s.workDays.contains(i + 1),
                              onSelected: (v) {
                                if (v) {
                                  s.workDays.add(i + 1);
                                } else {
                                  s.workDays.remove(i + 1);
                                }
                                s.workDays.sort();
                                _save();
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),

              if (DeviceContacts.available) ...[
                const _Header('Contacts du téléphone'),
                _Group(
                  children: [
                    _Row(
                      leading: const _Icon(Icons.contacts_outlined, Color(0xFF8E8E93)),
                      title: _contactsOk == false ? 'Autoriser l\'accès' : 'Mettre à jour les fiches',
                      value: _contactsOk == true ? 'Google, SIM, téléphone' : null,
                      trailing: _syncing
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : null,
                      onTap: _syncing ? null : _syncContacts,
                    ),
                  ],
                ),
              ],

              // ---------- Stockage ----------
              const _Header('Stockage'),
              _Group(
                children: [
                  SwitchListTile.adaptive(
                    secondary: const _Icon(Icons.phone_android, Color(0xFF34C759)),
                    title: const Text(kIsWeb ? 'Copie des conversations dans ce navigateur' : 'Copie des conversations sur cet appareil'),
                    subtitle: Text(store.localCopy
                        ? (kIsWeb ? 'Ouverture rapide. Effacée quand tu te déconnectes' : 'Ouverture rapide, lecture hors connexion')
                        : (kIsWeb
                            ? 'Coupée : ouverture plus longue. À activer seulement sur ton propre ordinateur'
                            : 'Coupée : chaque ouverture recharge tout, c\'est plus long')),
                    value: store.localCopy,
                    onChanged: (v) async {
                      await store.setLocalCopy(v);
                      if (mounted) setState(() {});
                    },
                  ),
                  if (!kIsWeb)
                    _Row(
                      leading: const _Icon(Icons.photo_library_outlined, Color(0xFFFF2D55)),
                      title: 'Photos et vocaux',
                      value: mediaFolders[s.mediaFolder] ?? '',
                      onTap: () async {
                        final v = await _choose(context, 'Enregistrer dans', s.mediaFolder, mediaFolders);
                        if (v == null) return;
                        s.mediaFolder = v;
                        _save();
                      },
                    ),
                ],
              ),

              if (!kIsWeb && !Notifications.isAndroid) ...[
                const _Header('Notifications'),
                const _Group(children: [DndTile(leading: _Icon(Icons.bedtime_outlined, Color(0xFF5E5CE6)))]),
              ],
              if (Notifications.isAndroid) ...[
                const _Header('Notifications'),
                _Group(
                  children: [
                    const DndTile(leading: _Icon(Icons.bedtime_outlined, Color(0xFF5E5CE6))),
                    SwitchListTile.adaptive(
                      secondary: const _Icon(Icons.notifications_active_outlined, Color(0xFFFF3B30)),
                      title: const Text('Messages appli fermée'),
                      value: _bg ?? false,
                      onChanged: (v) async {
                        setState(() => _bg = v);
                        if (v) {
                          await Notifications.instance.enableBackground();
                        } else {
                          await Notifications.instance.disableBackground();
                        }
                      },
                    ),
                    if (_bg == true) const QuietNotifTile(leading: _Icon(Icons.visibility_off_outlined, Color(0xFF8E8E93))),
                    SwitchListTile.adaptive(
                      secondary: const _Icon(Icons.add_reaction_outlined, Color(0xFFFFCC00)),
                      title: const Text('Réactions'),
                      subtitle: const Text('« Marie a réagi 👍 à ton message »'),
                      value: s.notifyReactions,
                      onChanged: (v) {
                        s.notifyReactions = v;
                        _save();
                      },
                    ),
                    SwitchListTile.adaptive(
                      secondary: const _Icon(Icons.password_rounded, Color(0xFF34C759)),
                      title: const Text('Copier le code'),
                      subtitle: const Text('Un bouton quand un message contient un code'),
                      value: s.copyCodes,
                      onChanged: (v) {
                        s.copyCodes = v;
                        _save();
                      },
                    ),
                    _Row(
                      leading: const _Icon(Icons.timer_outlined, Color(0xFF007AFF)),
                      title: 'Durée du bandeau',
                      value: bannerChoices['${s.bannerSeconds}'] ?? '${s.bannerSeconds} secondes',
                      onTap: () async {
                        final v = await _choose(context, 'Le bandeau reste en haut de l\'écran', '${s.bannerSeconds}', bannerChoices);
                        if (v == null) return;
                        s.bannerSeconds = int.parse(v);
                        _save();
                      },
                    ),
                    _Row(
                      leading: const _Icon(Icons.mail_outline, Color(0xFF007AFF)),
                      title: 'E-mails',
                      value: switch (s.mailNotify) { 'all' => 'Tous', 'important' => 'Importants', _ => 'Aucune' },
                      onTap: () => _push(const MailNotifyPage()),
                    ),
                    _Row(
                      leading: const _Icon(Icons.notifications_off_outlined, Color(0xFFFF9500)),
                      title: 'Une seule notification',
                      onTap: () => _push(const DuplicatesPage()),
                    ),
                    _Row(
                      leading: const _Icon(Icons.directions_car_outlined, Color(0xFF5856D6)),
                      title: 'Mode voiture',
                      onTap: () => _push(const CarModePage()),
                    ),
                    _Row(
                      leading: const _Icon(Icons.watch_outlined, Color(0xFF30B0C7)),
                      title: 'Montre connectée',
                      onTap: () => _push(const WatchPage()),
                    ),
                  ],
                ),
                const _Header('Mises à jour'),
                const _Group(children: [AutoUpdateMobileTile(leading: _Icon(Icons.system_update_rounded, Color(0xFF34C759)))]),
                const _Header('Assistant vocal'),
                const _Group(
                  children: [OkClaudeTile(leading: _Icon(Icons.record_voice_over_outlined, Color(0xFFD97757)))],
                ),
              ],

              // ---------- Plus ----------
              const _Header('Plus'),
              _Group(
                children: [
                  _Row(
                    leading: const _Icon(Icons.help_outline, Color(0xFF007AFF)),
                    title: 'Guide',
                    onTap: () => _push(const GuidePage()),
                  ),
                  _Row(
                    leading: const _Icon(Icons.group_add_outlined, Color(0xFFAF52DE)),
                    title: 'Regrouper mes contacts',
                    onTap: () => _push(const RegroupPage()),
                  ),
                  _Row(
                    leading: const _Icon(Icons.cleaning_services_outlined, Color(0xFFFF3B30)),
                    title: 'Faire le tri',
                    onTap: () => _push(const TidyPage()),
                  ),
                  _Row(
                    leading: const _Icon(Icons.gif_box_outlined, Color(0xFFFF9500)),
                    title: 'GIF',
                    value: (s.gifApiKey ?? '').isEmpty ? 'À activer' : 'Activés',
                    onTap: _editGifKey,
                  ),
                  _Row(
                    leading: const _Icon(Icons.auto_awesome_outlined, Color(0xFF5856D6)),
                    title: 'Connexion IA',
                    onTap: () => _push(const AiAccessPage()),
                  ),
                  if (!kIsWeb)
                    SwitchListTile.adaptive(
                      secondary: const _Icon(Icons.bug_report_outlined, Color(0xFF8E8E93)),
                      title: const Text('Aider à corriger les bugs'),
                      subtitle: const Text('Journal technique sans contenu, envoyé à ton serveur'),
                      value: _diag ?? true,
                      onChanged: (v) async {
                        setState(() => _diag = v);
                        final p = await SharedPreferences.getInstance();
                        await p.setBool('diagOff', !v);
                      },
                    ),
                ],
              ),

              const SizedBox(height: 24),
              _Group(
                children: [
                  _Row(
                    leading: const _Icon(Icons.key_rounded, Color(0xFF8E8E93)),
                    title: 'Changer mon mot de passe',
                    onTap: () => changePasswordDialog(context),
                  ),
                  _Row(
                    leading: const _Icon(Icons.mark_email_read_outlined, Color(0xFF8E8E93)),
                    title: 'E-mail de secours',
                    onTap: () => _push(const RecoveryEmailPage()),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _Group(
                children: [
                  if (Desktop.isWindows)
                    ListTile(
                      title: const Text('Quitter complètement', textAlign: TextAlign.center),
                      onTap: () => Desktop.instance.quit(),
                    ),
                  ListTile(
                    title: Text(
                      'Se déconnecter',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.error),
                    ),
                    onTap: () async {
                      final ok = await confirm(
                        context,
                        'Se déconnecter ?',
                        'Tes messages restent sur ton serveur. Il faudra juste te reconnecter.',
                        ok: 'Se déconnecter',
                      );
                      if (!ok) return;
                      await Notifications.instance.disableBackground();
                      await store.logout();
                      if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
                    },
                  ),
                ],
              ),
              if (Desktop.isWindows)
                const Padding(
                  padding: EdgeInsets.fromLTRB(32, 8, 32, 0),
                  child: Text(
                    'Fermer la fenêtre range Messagerie près de l\'horloge (icône en bas à droite) pour recevoir tes notifications. Clic droit sur l\'icône : Quitter.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
              ],
            ],
          );}),
        ),
      ),
    );
  }

  Future<void> _editGifKey() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Activer les GIF'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Colle ta clé GIPHY (gratuite sur developers.giphy.com).'),
            const SizedBox(height: 12),
            TextField(
              controller: _gif,
              autofocus: true,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Clé GIPHY', border: OutlineInputBorder(), isDense: true),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true) return;
    store.settings.gifApiKey = _gif.text.trim();
    await _save();
    if (mounted) toast(context, 'GIF activés');
  }
}

/// Choix de couleur : une rangée de pastilles. Retourne -1 pour l'option « extra ».
Future<int?> pickColor(
  BuildContext context,
  String title,
  int current, {
  String? extra,
  bool extraSelected = false,
  Color? extraColor,
}) {
  return showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              if (extra != null) ...[
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  tileColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  leading: extraColor != null ? _Dot(extraColor) : const Icon(Icons.auto_awesome),
                  title: Text(extra),
                  trailing: extraSelected ? Icon(Icons.check, color: scheme.primary) : null,
                  onTap: () => Navigator.pop(ctx, -1),
                ),
                const SizedBox(height: 16),
              ],
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 14,
                runSpacing: 14,
                children: [
                  for (final c in AppSettings.palette)
                    GestureDetector(
                      onTap: () => Navigator.pop(ctx, c),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Color(c),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: !extraSelected && current == c ? scheme.onSurface : Colors.transparent,
                            width: 3,
                          ),
                        ),
                        child: !extraSelected && current == c ? const Icon(Icons.check, color: Colors.white) : null,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<String?> _choose(BuildContext context, String title, String current, Map<String, String> options) {
  return showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (final e in options.entries)
            ListTile(
              title: Text(e.value),
              trailing: e.key == current ? Icon(Icons.check, color: Theme.of(ctx).colorScheme.primary) : null,
              onTap: () => Navigator.pop(ctx, e.key),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

/// Bloc arrondi blanc sur fond gris, comme les Réglages de l'iPhone.
class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) items.add(Divider(height: 1, indent: 60, color: scheme.outlineVariant.withValues(alpha: 0.5)));
      items.add(children[i]);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(children: items),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  const _Header(this.title);
  static final Map<String, GlobalKey> keys = {};
  static final highlight = ValueNotifier<String?>(null);
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    key: keys.putIfAbsent(title, () => GlobalKey()),
    valueListenable: highlight,
    builder: (context, h, _) => AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      margin: const EdgeInsets.fromLTRB(16, 18, 16, 0),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      decoration: BoxDecoration(
        color: h == title ? Theme.of(context).colorScheme.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(fontSize: 12.5, letterSpacing: 0.4, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

class _Row extends StatelessWidget {
  final Widget? leading;
  final String title;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  const _Row({this.leading, required this.title, this.value, this.trailing, this.onTap});
  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    // valeur longue (ex. « Téléchargements / Messagerie ») : sous le titre, sinon le titre est écrasé lettre par lettre
    final long = value != null && value!.length > 16;
    return ListTile(
      leading: leading,
      title: Text(title),
      subtitle: long ? Text(value!, style: TextStyle(color: muted)) : null,
      onTap: onTap,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null && !long)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.35),
              child: Text(value!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: muted, fontSize: 15)),
            ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          if (onTap != null) Icon(Icons.chevron_right, color: muted.withValues(alpha: 0.6)),
        ],
      ),
    );
  }
}

/// Petite icône blanche sur carré coloré, comme sur iPhone.
class _Icon extends StatelessWidget {
  final IconData icon;
  final Color color;
  const _Icon(this.icon, this.color);
  @override
  Widget build(BuildContext context) => Container(
    width: 30,
    height: 30,
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(7)),
    child: Icon(icon, color: Colors.white, size: 19),
  );
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot(this.color);
  @override
  Widget build(BuildContext context) => Container(
    width: 22,
    height: 22,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// Changer le mot de passe du compte Messagerie (ancien + nouveau, deux fois).
Future<void> changePasswordDialog(BuildContext context) async {
  final oldP = TextEditingController();
  final newP = TextEditingController();
  final again = TextEditingController();
  String? error;
  bool busy = false;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Changer mon mot de passe'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: oldP,
              obscureText: true,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Mot de passe actuel'),
            ),
            TextField(
              controller: newP,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Nouveau mot de passe', helperText: '8 caractères minimum'),
            ),
            TextField(
              controller: again,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'Nouveau, encore une fois'),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(error!, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(ctx), child: const Text('Annuler')),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if (newP.text.length < 8)
                      return set(() => error = 'Le nouveau mot de passe doit faire au moins 8 caractères.');
                    if (newP.text != again.text)
                      return set(() => error = 'Les deux nouveaux mots de passe ne sont pas identiques.');
                    set(() {
                      busy = true;
                      error = null;
                    });
                    try {
                      await store.api!.changePassword(oldP.text, newP.text);
                      if (ctx.mounted) Navigator.pop(ctx);
                      if (context.mounted)
                        toast(context, 'Mot de passe changé. Tes autres appareils restent connectés.');
                    } catch (e) {
                      set(() {
                        busy = false;
                        error =
                            '$e'.contains('403') ||
                                '$e'.toLowerCase().contains('invalid') ||
                                '$e'.toLowerCase().contains('forbidden')
                            ? 'Le mot de passe actuel n\'est pas le bon.'
                            : 'Changement impossible pour l\'instant ($e).';
                      });
                    }
                  },
            child: busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Changer'),
          ),
        ],
      ),
    ),
  );
}
