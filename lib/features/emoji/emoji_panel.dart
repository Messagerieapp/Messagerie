import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/material.dart';

/// Réactions rapides proposées sur un message (comme sur iMessage).
const quickReactions = ['❤️', '😂', '👍', '😮', '😢', '🙏'];

/// Sélecteur d'emojis inspiré de l'iPhone : récents d'abord, catégories en bas, recherche.
class EmojiPanel extends StatelessWidget {
  final TextEditingController controller;
  final Color accent;
  const EmojiPanel({required this.controller, required this.accent});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = scheme.surfaceContainerHigh;
    final wide = MediaQuery.of(context).size.width > 600;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: EmojiPicker(
        textEditingController: controller,
        config: Config(
          height: 300,
          locale: const Locale('fr'),
          checkPlatformCompatibility: true,
          viewOrderConfig: const ViewOrderConfig(
            top: EmojiPickerItem.searchBar,
            middle: EmojiPickerItem.emojiView,
            bottom: EmojiPickerItem.categoryBar,
          ),
          emojiViewConfig: EmojiViewConfig(
            columns: wide ? 12 : 8,
            emojiSizeMax: 30,
            backgroundColor: bg,
            recentsLimit: 32,
            noRecents: Text('Tes emojis récents apparaîtront ici',
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 14)),
          ),
          categoryViewConfig: CategoryViewConfig(
            backgroundColor: bg,
            indicatorColor: accent,
            iconColorSelected: accent,
            iconColor: scheme.onSurfaceVariant,
            backspaceColor: accent,
            extraTab: CategoryExtraTab.BACKSPACE,
          ),
          bottomActionBarConfig: BottomActionBarConfig(
            showBackspaceButton: false,
            showSearchViewButton: true,
            backgroundColor: bg,
            buttonColor: bg,
            buttonIconColor: accent,
          ),
          searchViewConfig: SearchViewConfig(
            backgroundColor: bg,
            buttonIconColor: scheme.onSurfaceVariant,
            hintText: 'Rechercher un emoji',
          ),
          skinToneConfig: SkinToneConfig(dialogBackgroundColor: scheme.surface, indicatorColor: scheme.outline),
        ),
      ),
    );
  }
}
