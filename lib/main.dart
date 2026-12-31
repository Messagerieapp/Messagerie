import 'features/chat/floating_note.dart';
import 'features/chat/floating_pip.dart';
import 'features/chat/bubble.dart';
import 'features/chat/conversation.dart';

import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/app.dart';
import 'core/diag.dart';
import 'core/presence.dart';
import 'core/startup.dart';
import 'features/assistant/ok_claude.dart';
import 'features/auth/login_page.dart';
import 'features/contacts/home_shell.dart';
import 'features/desktop/desktop.dart';
import 'features/desktop/safe_backspace.dart';
import 'features/notifications/notifications.dart';
import 'features/broadcast/broadcast.dart';
import 'features/share/share_in.dart';
import 'features/media/fit_media.dart';
import 'features/media/video_thumbs.dart';

// Organisation du code : une brique par fonction, dans lib/features/<fonction>/,
// et le cœur (serveur, synchronisation, contacts unifiés) dans lib/core/.

Future<void> main() async {
  Startup.begin();
  WidgetsFlutterBinding.ensureInitialized();
  // web : le clic droit ouvre le menu de l'appli (réactions…), pas celui du navigateur
  if (kIsWeb) {
    try {
      await BrowserContextMenu.disableContextMenu();
    } catch (_) {}
  }
  Diag.installCrashHandlers();
  await store.restoreHome(); // juste l'accueil ; l'historique, les notifications et la synchro suivent l'affichage
  store.videoThumbnailer = VideoThumbs.ofLocalFile; // vidéo envoyée : sa vignette part avec elle
  FitMedia.install(); // fichier trop lourd pour un réseau : allégé, sinon envoyé en lien
  await Desktop.instance.init();
  FloatingPip.instance.init(); // Android : la mini-fenêtre reste à l'écran quand on quitte l'appli
  Presence.install(); // PC / web : « lu » automatique seulement si quelqu'un est devant
  Startup.watchFrames();
  runApp(const MessagerieApp());
  unawaited(_afterFirstFrame());
  // une fois l'écran affiché (Android n'autorise le micro en arrière-plan que lancé depuis l'appli visible)
  Future.delayed(const Duration(seconds: 3), OkClaude.resumeIfEnabled);
  OkClaude.watchResume();
  // journal technique (anomalies, sans contenu) envoyé à mon serveur, au plus toutes les 6 h
  Future.delayed(
    const Duration(seconds: 40),
    () => Diag.upload(homeserver: store.api?.homeserver ?? '', token: store.api?.accessToken),
  );
}

/// L'accueil est à l'écran : on prépare le reste derrière. Chaque étape peut échouer sans bloquer les autres.
Future<void> _afterFirstFrame() async {
  try {
    // au plus 1 s d'attente : écran éteint ou fenêtre réduite, aucune image n'est dessinée
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized.timeout(const Duration(seconds: 1));
  } catch (_) {}
  // compté seulement si les conversations sont vraiment à l'écran (pas la roue de chargement)
  if (store.initialSyncDone) {
    Startup.mark('accueil');
    unawaited(Startup.saveHome());
  }
  final notifications = Notifications.instance.init().catchError((Object e, StackTrace st) {
    Diag.error('demarrage_notifications', e, st);
  });
  try {
    ShareIn.init(); // « Partager avec Messagerie » depuis les autres applis
  } catch (e, st) {
    Diag.error('demarrage_partage', e, st);
  }
  store.afterSyncHooks.add(Broadcaster.instance.restore); // envoi à plusieurs interrompu : il reprend
  await store.completeRestore(before: notifications);
  Startup.mark('complet');
  if (!store.loggedIn) return; // écran de connexion : rien à mesurer
  // messages à jour (1re synchro reçue), ou 90 s au plus : fin de la mesure
  for (var i = 0; i < 900 && store.syncCount == 0; i++) {
    await Future.delayed(const Duration(milliseconds: 100));
  }
  if (store.syncCount > 0) {
    Startup.mark('accueil'); // sans copie locale, les conversations n'arrivent que maintenant
    Startup.mark('synchro');
  }
  await Future.delayed(const Duration(seconds: 5)); // un écran figé juste après compte aussi
  await Startup.finish();
  unawaited(Diag.upload(homeserver: store.api?.homeserver ?? '', token: store.api?.accessToken));
}

/// Réveil par push (appli fermée) : Android lance ce point d'entrée, sans écran.
@pragma('vm:entry-point')
Future<void> pushWakeMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  await pushWake();
}

/// Mini-fenêtre « bulle » d'Android : une conversation par-dessus les autres applis.
@pragma('vm:entry-point')
Future<void> bubbleMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  Diag.installCrashHandlers();
  await Bubble.initInBubble();
  await store.restore();
  store.videoThumbnailer = VideoThumbs.ofLocalFile;
  FitMedia.install(); // fichier trop lourd pour un réseau : allégé, sinon envoyé en lien
  runApp(const BubbleApp());
}

class BubbleApp extends StatelessWidget {
  const BubbleApp({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => MaterialApp(
      navigatorKey: appNavigatorKey,
      title: 'Messagerie',
      debugShowCheckedModeBanner: false,
      locale: const Locale('fr', 'FR'),
      supportedLocales: const [Locale('fr', 'FR'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      themeMode: store.settings.flutterThemeMode,
      home: ValueListenableBuilder<String?>(
        valueListenable: Bubble.key,
        builder: (context, key, _) {
          if (store.restoring) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          if (key == null || !store.loggedIn || store.contactByKey(key) == null) {
            return Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Conversation introuvable', textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: Bubble.expand, child: const Text('Ouvrir Messagerie')),
                    ],
                  ),
                ),
              ),
            );
          }
          return ConversationPage(key: ValueKey(key), contactKey: key);
        },
      ),
    ),
  );
}

class MessagerieApp extends StatefulWidget {
  const MessagerieApp({super.key});
  @override
  State<MessagerieApp> createState() => _MessagerieAppState();
}

class _MessagerieAppState extends State<MessagerieApp> {
  bool _wasLoggedIn = store.loggedIn;

  @override
  void initState() {
    super.initState();
    store.addListener(_onStore);
  }

  void _onStore() {
    if (store.loggedIn && !_wasLoggedIn) {
      // première connexion : on demande les autorisations, comme WhatsApp
      WidgetsBinding.instance.addPostFrameCallback((_) => Notifications.instance.setupAfterLogin());
    }
    _wasLoggedIn = store.loggedIn;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) => MaterialApp(
        navigatorKey: appNavigatorKey,
        title: 'Messagerie',
        debugShowCheckedModeBanner: false,
        // calendriers, horloges et menus système en français
        locale: const Locale('fr', 'FR'),
        supportedLocales: const [Locale('fr', 'FR'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: appTheme(Brightness.light),
        darkTheme: appTheme(Brightness.dark),
        themeMode: store.settings.flutterThemeMode,
        // Android affiche l'appli sous la barre de navigation (retour, accueil, applis récentes) :
        // on garde le contenu au-dessus pour que rien ne soit masqué
        builder: (context, child) => ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          // mini-fenêtre flottante (message ou liste) par-dessus toute l'appli
          child: SafeArea(top: false, child: SafeBackspace(child: MouseBackButton(child: FloatingNoteLayer(child: child ?? const SizedBox.shrink())))),
        ),
        home: ListenableBuilder(
          listenable: store,
          builder: (context, _) {
            if (store.restoring) return const Scaffold(body: Center(child: CircularProgressIndicator()));
            return store.loggedIn ? const HomeShell() : const LoginPage();
          },
        ),
      ),
    );
  }
}

/// Bouton « page précédente » de la souris (sur le côté) : revient à l'écran précédent, partout dans l'appli,
/// comme la flèche ← en haut à gauche ou le geste retour du téléphone.
class MouseBackButton extends StatelessWidget {
  final Widget child;
  const MouseBackButton({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (e) {
      if (e.kind == PointerDeviceKind.mouse && (e.buttons & kBackMouseButton) != 0) {
        appNavigatorKey.currentState?.maybePop();
      }
    },
    child: child,
  );
}

/// Thème de l'appli (clair ou sombre), aussi utilisé par la mini-fenêtre.
/// Gardé en mémoire : recalculer toute la palette à chaque message reçu ralentissait l'accueil.
ThemeData appTheme(Brightness b) => _themes[(b, store.settings.accentColor)] ??= _buildTheme(b);
final Map<(Brightness, int), ThemeData> _themes = {};

ThemeData _buildTheme(Brightness b) {
  final accent = Color(store.settings.accentColor);
  final dark = b == Brightness.dark;
  // style épuré façon iPhone : fond gris clair (noir en sombre), cartes blanches, accent franc
  final scheme =
      ColorScheme.fromSeed(
        seedColor: accent,
        brightness: b,
        dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
      ).copyWith(
        primary: accent,
        surface: dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
        surfaceContainerLowest: dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7),
        surfaceContainerLow: dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF),
      );
  return ThemeData(
    colorScheme: scheme,
    useMaterial3: true,
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: const AppBarTheme(centerTitle: false, scrolledUnderElevation: 0.5),
    listTileTheme: const ListTileThemeData(minVerticalPadding: 10),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
  );
}
