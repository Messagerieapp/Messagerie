import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// PC : Flutter associe Alt (ou Alt Gr) + Effacer à « supprimer toute la ligne ». Sur un clavier français, Alt Gr sert
/// à taper @, €, #… : encore enfoncée au moment d'effacer, elle vidait le message entier.
/// Ici, avec Alt, Effacer et Suppr n'enlèvent qu'un caractère, dans tous les champs. Ctrl + Effacer = un mot.
class SafeBackspace extends StatelessWidget {
  final Widget child;
  const SafeBackspace({super.key, required this.child});

  static final Map<ShortcutActivator, Intent> _keys = {
    for (final shift in const [false, true]) ...{
      SingleActivator(LogicalKeyboardKey.backspace, alt: true, shift: shift): const DeleteCharacterIntent(forward: false),
      SingleActivator(LogicalKeyboardKey.delete, alt: true, shift: shift): const DeleteCharacterIntent(forward: true),
    },
  };

  @override
  Widget build(BuildContext context) {
    // navigateur : c'est lui qui gère l'effacement ; Mac : Option + Effacer = un mot
    final applies = !kIsWeb && const {TargetPlatform.windows, TargetPlatform.linux}.contains(defaultTargetPlatform);
    return Shortcuts(shortcuts: applies ? _keys : const {}, child: child);
  }
}
