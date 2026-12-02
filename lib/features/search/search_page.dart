import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../mail/mail_models.dart';
import '../mail/mail_page.dart';

/// Recherche dans tous les messages, tous réseaux confondus.
class SearchPage extends StatefulWidget {
  final ValueChanged<String> onOpen;
  const SearchPage({super.key, required this.onOpen});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _q = TextEditingController();
  Timer? _debounce;
  List<(Contact, Msg)> _results = [];
  bool _loading = false;
  String _done = '';

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _changed(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () => _run(v));
  }

  Future<void> _run(String v) async {
    final term = v.trim();
    if (term.length < 2) {
      setState(() {
        _results = [];
        _done = '';
      });
      return;
    }
    setState(() => _loading = true);
    final r = await store.searchMessages(term);
    if (!mounted || _q.text.trim() != term) return;
    setState(() {
      _results = r;
      _loading = false;
      _done = term;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _q,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Rechercher dans tous les messages', border: InputBorder.none),
          onChanged: _changed,
          onSubmitted: _run,
        ),
        bottom: _loading
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2))
            : null,
      ),
      body: _results.isEmpty
          ? Center(
              child: Text(
                _done.isEmpty ? 'Tape au moins 2 lettres' : 'Aucun message ne contient « $_done »',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          : ListView.builder(
              itemCount: _results.length,
              itemBuilder: (context, i) {
                final (c, m) = _results[i];
                final room = store.rooms[m.roomId];
                final net = room == null ? Network.matrix : (store.networkOf(room) ?? Network.matrix);
                return ListTile(
                  leading: ContactAvatar(contact: c, radius: 20),
                  title: Row(children: [
                    Flexible(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 8),
                    NetworkBadge(net, small: true),
                  ]),
                  subtitle: _Highlight(text: '${m.mine ? 'Toi : ' : ''}${m.body}', term: _done),
                  trailing: Text(formatShortTime(m.ts), style: Theme.of(context).textTheme.bodySmall),
                  onTap: () {
                    Navigator.pop(context);
                    widget.onOpen(c.key);
                  },
                );
              },
            ),
    );
  }
}

class _Highlight extends StatelessWidget {
  final String text;
  final String term;
  const _Highlight({required this.text, required this.term});
  @override
  Widget build(BuildContext context) {
    final lower = text.toLowerCase();
    final i = lower.indexOf(term.toLowerCase());
    if (i < 0 || term.isEmpty) return Text(text, maxLines: 2, overflow: TextOverflow.ellipsis);
    final start = i > 40 ? i - 30 : 0;
    final style = TextStyle(
        fontWeight: FontWeight.bold, backgroundColor: Theme.of(context).colorScheme.primaryContainer);
    return Text.rich(
      TextSpan(children: [
        TextSpan(text: '${start > 0 ? '…' : ''}${text.substring(start, i)}'),
        TextSpan(text: text.substring(i, i + term.length), style: style),
        TextSpan(text: text.substring(i + term.length)),
      ]),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}


/// Recherche unique de l'accueil : sous les contacts, les messages de tous les réseaux, puis les e-mails.
class GlobalSearchResults extends StatefulWidget {
  final String query;
  final Network? network; // puce de réseau choisie : filtre aussi les messages
  final ValueChanged<String> onOpen;
  final bool includeMail; // faux quand l'onglet E-mails a sa propre recherche
  final bool proOnly; // « Pro » : seulement les conversations pro (avec ou sans exception)
  const GlobalSearchResults(
      {super.key, required this.query, required this.onOpen, this.network, this.includeMail = true, this.proOnly = false});
  @override
  State<GlobalSearchResults> createState() => _GlobalSearchResultsState();
}

class _GlobalSearchResultsState extends State<GlobalSearchResults> {
  Timer? _debounce;
  String _term = '';
  List<(Contact, Msg)>? _msgs;
  List<MailItem>? _mails;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(GlobalSearchResults old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query) _schedule();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _run);
  }

  Future<void> _run() async {
    final term = widget.query.trim();
    if (term.length < 2) {
      setState(() {
        _term = '';
        _msgs = null;
        _mails = null;
      });
      return;
    }
    setState(() {
      _term = term;
      _msgs = null;
      _mails = null;
    });
    final msgs = await store.searchMessages(term);
    if (!mounted || _term != term) return;
    setState(() => _msgs = msgs);
    final mails = store.mailAccounts.isEmpty || !widget.includeMail ? <MailItem>[] : await searchAllMail(term);
    if (!mounted || _term != term) return;
    setState(() => _mails = mails);
  }

  Widget _header(BuildContext context, String t, {bool loading = false}) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
        child: Row(children: [
          Text(t.toUpperCase(),
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          if (loading) ...[
            const SizedBox(width: 10),
            const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2)),
          ],
        ]),
      );

  @override
  Widget build(BuildContext context) {
    if (_term.isEmpty) return const SizedBox.shrink();
    final net = widget.network;
    final msgs = (_msgs ?? const <(Contact, Msg)>[]).where((r) {
      final room = store.rooms[r.$2.roomId];
      if (widget.proOnly && (room == null || !store.isProRoom(room, contactKey: r.$1.key))) return false;
      if (net == null) return true;
      return room != null && store.networkOf(room) == net;
    }).toList();
    final mails = net == null && !widget.proOnly ? (_mails ?? const <MailItem>[]) : const <MailItem>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header(context, 'Messages', loading: _msgs == null),
      if (_msgs != null && msgs.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('Aucun message ne contient « $_term »', style: Theme.of(context).textTheme.bodySmall),
        ),
      for (final (c, m) in msgs.take(30))
        ListTile(
          leading: ContactAvatar(contact: c, radius: 20),
          title: Row(children: [
            Flexible(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 8),
            NetworkBadge(store.rooms[m.roomId] == null ? Network.matrix : (store.networkOf(store.rooms[m.roomId]!) ?? Network.matrix),
                small: true),
          ]),
          subtitle: _Highlight(text: '${m.mine ? 'Toi : ' : ''}${m.body}', term: _term),
          trailing: Text(formatShortTime(m.ts), style: Theme.of(context).textTheme.bodySmall),
          onTap: () => widget.onOpen(c.key),
        ),
      if (net == null && widget.includeMail && store.mailAccounts.isNotEmpty) ...[
        _header(context, 'E-mails', loading: _mails == null),
        if (_mails != null && mails.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('Aucun e-mail pour « $_term »', style: Theme.of(context).textTheme.bodySmall),
          ),
        for (final m in mails.take(20))
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.mail_outline)),
            title: Text(m.fromName, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: _Highlight(text: m.subject, term: _term),
            trailing: Text(formatShortTime(m.date.millisecondsSinceEpoch), style: Theme.of(context).textTheme.bodySmall),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MailReadPage(item: m))),
          ),
      ],
      const SizedBox(height: 40),
    ]);
  }
}
