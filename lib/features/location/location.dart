import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app.dart';
import '../common/widgets.dart';
import '../contacts/reach.dart';
import 'web_geo.dart';

/// Ma position actuelle : GPS du téléphone, localisation Windows, ou navigateur.
/// Renvoie null avec un message clair si elle n'est pas disponible.
Future<(double, double)?> currentPosition(BuildContext context) async {
  try {
    if (kIsWeb) {
      final p = await webPosition();
      if (p == null && context.mounted) toast(context, 'Position refusée ou indisponible dans le navigateur');
      return p;
    }
    if (Platform.isAndroid) {
      final r = await const MethodChannel('fr.louis.messagerie/snap').invokeMethod<Map>('position');
      final lat = (r?['lat'] as num?)?.toDouble(), lon = (r?['lon'] as num?)?.toDouble();
      if (lat != null && lon != null) return (lat, lon);
    } else if (Platform.isWindows) {
      // service de localisation de Windows (Paramètres → Confidentialité → Emplacement)
      const script = r'''
Add-Type -AssemblyName System.Device
$w = New-Object System.Device.Location.GeoCoordinateWatcher
$w.Start()
$t = 0
while ($w.Status -ne 'Ready' -and $t -lt 150) { Start-Sleep -Milliseconds 100; $t++ }
$c = $w.Position.Location
if ($c.IsUnknown) { 'X' } else { [string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0} {1}', $c.Latitude, $c.Longitude) }
''';
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ], stdoutEncoding: utf8).timeout(const Duration(seconds: 25));
      final parts = '${r.stdout}'.trim().split(' ');
      if (parts.length == 2) {
        final lat = double.tryParse(parts[0]), lon = double.tryParse(parts[1]);
        if (lat != null && lon != null) return (lat, lon);
      }
      if (context.mounted) {
        toast(context, 'Position indisponible : active « Emplacement » dans les paramètres de Windows');
      }
      return null;
    }
  } on PlatformException catch (e) {
    if (context.mounted) {
      toast(context, switch (e.code) {
        'denied' => 'Autorise la position pour l\'envoyer',
        'off' => 'Active la localisation du téléphone',
        _ => 'Position indisponible pour l\'instant',
      });
    }
    return null;
  } catch (_) {}
  if (context.mounted) toast(context, 'Position indisponible pour l\'instant');
  return null;
}

/// « + » → Position : on montre la position trouvée, on envoie après confirmation.
Future<void> shareMyPosition(BuildContext context, RoomInfo room, {String? replyTo}) async {
  final net = store.networkOf(room) ?? Network.matrix;
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(
        children: [
          SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          SizedBox(width: 16),
          Expanded(child: Text('Recherche de ta position…')),
        ],
      ),
    ),
  );
  final p = await currentPosition(context);
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).pop();
  if (p == null) return;
  final geo = '${p.$1.toStringAsFixed(5)},${p.$2.toStringAsFixed(5)}';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.place_rounded, size: 36),
      title: const Text('Envoyer ta position ?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(geo, style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()])),
          TextButton.icon(
            onPressed: () => openUrl(ctx, Uri.parse(AppStore.mapsUrl(geo))),
            icon: const Icon(Icons.map_outlined, size: 18),
            label: const Text('Voir sur la carte'),
          ),
          Text(
            AppStore.nativeLocation(net)
                ? 'Envoyée comme une position ${net.label}.'
                : 'Envoyée comme un lien vers la carte (${net.label}).',
            textAlign: TextAlign.center,
            style: Theme.of(ctx).textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Envoyer')),
      ],
    ),
  );
  if (ok != true) return;
  await store.sendLocation(room, p.$1, p.$2, replyTo: replyTo);
}

/// Bulle d'une position reçue ou envoyée : toucher ouvre la carte.
class LocationChip extends StatelessWidget {
  final String geo;
  final Color fg;
  const LocationChip({super.key, required this.geo, required this.fg});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => openUrl(context, Uri.parse(AppStore.mapsUrl(geo))),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.place_rounded, color: fg, size: 28),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Position',
                  style: TextStyle(color: fg, fontSize: 15.5, fontWeight: FontWeight.w600),
                ),
                Text('Voir sur la carte', style: TextStyle(color: fg.withValues(alpha: 0.8), fontSize: 13)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.open_in_new_rounded, size: 18, color: fg.withValues(alpha: 0.8)),
        ],
      ),
    );
  }
}
