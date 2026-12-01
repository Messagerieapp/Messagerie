import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../mail/mail_page.dart';
import '../settings/settings_page.dart';
import 'home_page.dart';

/// Accueil : messages, e-mails, ou les deux avec un sélecteur en haut (Réglages → Accueil).
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  bool? _mail; // onglet choisi (mode sélecteur)
  // une seule recherche partagée : changer d'onglet garde le texte et le clavier, seule la source change
  final _search = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _switch(bool mail) {
    final hadFocus = _focus.hasFocus;
    setState(() => _mail = mail);
    if (hadFocus) WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  Widget build(BuildContext context) {
    final mode = store.settings.homeMode;
    if (mode == 'mails') {
      // e-mails par défaut, les messages restent à un geste (bouton en haut)
      return MailPage(
        key: const ValueKey('home-mail'),
        leading: _settingsButton(context),
        extraActions: [
          IconButton(
            tooltip: 'Messages',
            icon: const Icon(Icons.chat_bubble_outline),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HomePage())),
          ),
        ],
      );
    }
    if (mode == 'messages') return const HomePage(key: ValueKey('home-msg'));
    final mail = _mail ?? false;
    final selector = _Selector(mail: mail, onChanged: _switch);
    return mail
        ? MailPage(
            key: const ValueKey('home-mail'),
            selector: selector,
            leading: _settingsButton(context),
            searchController: _search,
            searchFocus: _focus)
        : HomePage(
            key: const ValueKey('home-msg'),
            selector: selector,
            onShowMail: () => _switch(true),
            searchController: _search,
            searchFocus: _focus);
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

/// Messages | E-mails, façon iPhone.
class _Selector extends StatelessWidget implements PreferredSizeWidget {
  final bool mail;
  final ValueChanged<bool> onChanged;
  const _Selector({required this.mail, required this.onChanged});
  @override
  Size get preferredSize => const Size.fromHeight(48);
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: SizedBox(width: double.infinity, child: _segments()),
    );
  }

  Widget _segments() {
    return SegmentedButton<bool>(
      showSelectedIcon: false,
      style: const ButtonStyle(visualDensity: VisualDensity.compact, tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      segments: const [
        ButtonSegment(value: false, label: Text('Messages')),
        ButtonSegment(value: true, label: Text('E-mails')),
      ],
      selected: {mail},
      onSelectionChanged: (v) => onChanged(v.first),
    );
  }
}
