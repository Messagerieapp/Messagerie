import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/core/models.dart';
import 'package:messagerie/features/contacts/pub.dart';

void main() {
  test('Pub : jamais un contact déjà étiqueté pub ni refusé', () {
    final dominos = Contact('a', 'DOMINOS');
    final deja = Contact('b', 'PROMO-SHOP'); // déjà dans Pub
    final refuse = Contact('c', '36123'); // « Non »
    final nouveau = Contact('d', 'SOLDES');
    final out = keepUntaggedPub(
      [dominos, deja, refuse, nouveau],
      alreadyPub: (c) => c.key == 'b',
      dismissed: {'pub:c'},
    );
    expect(out.map((c) => c.key), ['a', 'd']);
    // tout est déjà rangé : plus rien à proposer
    expect(keepUntaggedPub([deja], alreadyPub: (_) => true, dismissed: const {}), isEmpty);
  });
}
