import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../cloud/cloud_page.dart';
import '../cloud/lists_page.dart';
import '../common/widgets.dart';
import '../home/home_tabs.dart';
import '../mail/mail_page.dart';
import '../settings/settings_page.dart';
import 'home_page.dart';

/// Accueil : les onglets choisis (Réglages → Onglets de l'accueil) avec un sélecteur en haut, façon iPhone.
/// Chaque onglet est indépendant : un souci dans le Cloud ou les e-mails ne touche pas les messages.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  String? _current; // onglet affiché (id)
  // une seule recherche partagée entre Messages et E-mails : changer d'onglet garde le texte et le clavier
  final _search = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _switch(String id) {
    final hadFocus = _focus.hasFocus;
    setState(() => _current = id);
    if (hadFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  Widget build(BuildContext context) {
    final tabs = homeTabs().where((t) => t.on).toList();
    final tab = tabs.where((t) => t.id == _current).firstOrNull ?? tabs.first;
    final selector = tabs.length > 1 ? _Selector(tabs: tabs, current: tab.id, onChanged: _switch) : null;
    final mailTab = tabs.where((t) => t.kind == 'mail').firstOrNull;
    final key = ValueKey('home-${tab.id}-${tab.tag}-${tab.network}-${tab.account}');
    switch (tab.kind) {
      case 'mail':
        return MailPage(
            key: key,
            selector: selector,
            leading: _settingsButton(context),
            onlyAccount: tab.account,
            tabTitle: tab.name,
            searchController: _search,
            searchFocus: _focus);
      case 'cloud':
        return CloudPage(key: key, selector: selector, leading: _settingsButton(context), title: tab.name);
      case 'lists':
        return ListsPage(key: key, selector: selector, leading: _settingsButton(context), title: tab.name);
      default:
        return HomePage(
            key: key,
            selector: selector,
            onShowMail: mailTab == null ? null : () => _switch(mailTab.id),
            searchController: _search,
            searchFocus: _focus,
            presetTag: tab.tag,
            presetNetwork: tab.network,
            tabTitle: tab.name);
    }
  }

  Widget _settingsButton(BuildContext context) {
    final me = (store.myUserId ?? ' ').substring(1).split(':').first;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: IconButton(
        tooltip: 'Réglages',
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
        icon: PlainAvatar(name: me, radius: 17),
      ),
    );
  }
}

/// Sélecteur d'onglets façon iPhone : jusqu'à 4, ils se partagent la largeur ; au-delà, il défile.
class _Selector extends StatelessWidget implements PreferredSizeWidget {
  final List<HomeTab> tabs;
  final String current;
  final ValueChanged<String> onChanged;
  const _Selector({required this.tabs, required this.current, required this.onChanged});
  @override
  Size get preferredSize => const Size.fromHeight(48);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fit = tabs.length <= 4;
    Widget seg(HomeTab t) {
      final on = t.id == current;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(t.id),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.all(2),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? scheme.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            boxShadow: on ? [BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 4, offset: const Offset(0, 1))] : null,
          ),
          child: Text(t.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, fontWeight: on ? FontWeight.w600 : FontWeight.w500, color: scheme.onSurface)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Semantics(
        container: true,
        label: 'Onglets',
        child: Container(
          height: 36,
          decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(11)),
          child: fit
              ? Row(children: [for (final t in tabs) Expanded(child: seg(t))])
              : ListView(scrollDirection: Axis.horizontal, children: [for (final t in tabs) seg(t)]),
        ),
      ),
    );
  }
}
