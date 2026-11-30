import 'package:flutter/material.dart';

import 'store.dart';

export 'store.dart';

/// L'état de l'appli, partagé par tous les écrans.
final store = AppStore();

/// Couleur de mes bulles et du bouton Envoyer : celle du réseau, ou la couleur perso choisie.
Color myColor(Network n) => store.settings.colorMode == 'custom' ? store.settings.custom : n.color;
