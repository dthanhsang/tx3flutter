import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'screens/auth_screen.dart';
import 'screens/home_shell.dart';
import 'services/adb_bridge_service.dart';
import 'services/app_store.dart';
import 'services/firebase_sync_service.dart';
import 'theme/commal_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = AppStore();
  final sync = FirebaseSyncService();
  final adb = AdbBridgeService();
  await store.loadAll();
  await sync.loadSession();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: store),
        ChangeNotifierProvider.value(value: sync),
        ChangeNotifierProvider.value(value: adb),
      ],
      child: const CommalToolsApp(),
    ),
  );
}

class CommalToolsApp extends StatelessWidget {
  const CommalToolsApp({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final sync = context.watch<FirebaseSyncService>();
    return MaterialApp(
      title: 'Commal Tools',
      debugShowCheckedModeBanner: false,
      themeMode: store.isDarkMode ? ThemeMode.dark : ThemeMode.light,
      theme: buildCommalTheme(isDark: false),
      darkTheme: buildCommalTheme(isDark: true),
      home: sync.isLoggedIn ? const HomeShell() : const AuthScreen(),
    );
  }
}
