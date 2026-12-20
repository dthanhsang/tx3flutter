import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/adb_bridge_service.dart';
import '../theme/commal_theme.dart';

class UtilitiesScreen extends StatelessWidget {
  const UtilitiesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final adb = context.watch<AdbBridgeService>();
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Cài file APK lên Box', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: p.textPrimary)),
                const SizedBox(height: 4),
                Text(
                  'Chọn 1 hoặc nhiều tệp .apk để đẩy qua ADB sync: và chạy pm install -r -d (sử dụng lõi native trong native_bridge/).',
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Cần kết nối handler installApk trên MethodChannel native')),
                      );
                    },
                    icon: const Icon(Icons.install_mobile_rounded),
                    label: const Text('Chọn file .apk & cài lên Box'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(11)),
              child: Icon(Icons.bolt_rounded, color: p.accent),
            ),
            title: Text('Tự động cấu hình AirDroid (10 bước)', style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary)),
            subtitle: Text('Mở, cấp quyền & thiết lập com.sand.airdroid', style: TextStyle(fontSize: 12, color: p.textSecondary)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () async {
              final msg = await adb.runAirDroidAutomation();
              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
            },
          ),
        ),
      ],
    );
  }
}
