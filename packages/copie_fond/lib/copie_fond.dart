import 'package:flutter/services.dart';

const _ch = MethodChannel('fr.louis.copie_fond');

/// Copie [text] (marqué « sensible » : Android ne l'affiche pas en clair). Le presse-papiers habituel de
/// Flutter a besoin de l'appli ouverte ; ce module marche aussi depuis une notification, appli fermée.
Future<void> copyInBackground(String text) => _ch.invokeMethod<void>('copy', {'text': text});
