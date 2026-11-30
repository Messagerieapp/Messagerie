import 'package:flutter/material.dart';

import 'core/app.dart';
import 'features/auth/login_page.dart';
import 'features/contacts/home_page.dart';
import 'features/desktop/desktop.dart';
import 'features/notifications/notifications.dart';

// Organisation du code : une brique par fonction, dans lib/features/<fonction>/,
// et le cœur (serveur, synchronisation, contacts unifiés) dans lib/core/.

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await store.restore();
  await Notifications.instance.init();
  await Desktop.instance.init();
  runApp(const MessagerieApp());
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
    ThemeData theme(Brightness b) {
      final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF3D5AFE), brightness: b);
      return ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        appBarTheme: const AppBarTheme(centerTitle: false, scrolledUnderElevation: 0.5),
        listTileTheme: const ListTileThemeData(minVerticalPadding: 10),
        snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      );
    }

    return MaterialApp(
      title: 'Messagerie',
      debugShowCheckedModeBanner: false,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          if (store.restoring) return const Scaffold(body: Center(child: CircularProgressIndicator()));
          return store.loggedIn ? const HomePage() : const LoginPage();
        },
      ),
    );
  }
}
