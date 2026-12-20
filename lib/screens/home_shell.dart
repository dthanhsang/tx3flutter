import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/adb_bridge_service.dart';
import '../services/app_store.dart';
import '../theme/commal_theme.dart';
import 'about_screen.dart';
import 'backup_screen.dart';
import 'commands_screen.dart';
import 'connect_screen.dart';
import 'install_screen.dart';
import 'utilities_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 3;

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final adb = context.watch<AdbBridgeService>();
    final store = context.watch<AppStore>();

    final screens = const [
      ConnectScreen(),
      CommandsScreen(),
      UtilitiesScreen(),
      InstallScreen(),
      BackupScreen(),
      AboutScreen(),
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: p.card,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 14,
        title: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: const Color(0xFF103A33), borderRadius: BorderRadius.circular(10)),
              alignment: Alignment.center,
              child: const Text('CT', style: TextStyle(color: Color(0xFF40F2AD), fontWeight: FontWeight.w900, fontSize: 12)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Commal Tools', style: TextStyle(color: p.accent, fontWeight: FontWeight.w800, fontSize: 17, height: 1.05)),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(color: adb.isConnected ? p.success : p.textSecondary, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        adb.isConnected ? 'Đã kết nối ${adb.connectedHost}' : 'Chưa kết nối ADB',
                        style: TextStyle(color: p.textSecondary, fontSize: 11),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: store.toggleDarkMode,
            icon: Icon(store.isDarkMode ? Icons.light_mode_rounded : Icons.dark_mode_rounded, color: p.textSecondary),
          ),
        ],
      ),
      body: screens[_tab],
      bottomNavigationBar: NavigationBar(
        backgroundColor: p.dockBg,
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.wifi_rounded), label: 'Kết nối'),
          NavigationDestination(icon: Icon(Icons.terminal_rounded), label: 'Lệnh'),
          NavigationDestination(icon: Icon(Icons.grid_view_rounded), label: 'Tiện ích'),
          NavigationDestination(icon: Icon(Icons.build_rounded), label: 'Lắp đặt'),
          NavigationDestination(icon: Icon(Icons.cloud_upload_rounded), label: 'Sao lưu'),
          NavigationDestination(icon: Icon(Icons.info_rounded), label: 'Giới thiệu'),
        ],
      ),
    );
  }
}
