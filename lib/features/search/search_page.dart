import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app.dart';
import '../common/widgets.dart';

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
