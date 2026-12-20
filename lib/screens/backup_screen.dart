import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/app_store.dart';
import '../services/firebase_sync_service.dart';
import '../theme/commal_theme.dart';

class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final store = context.watch<AppStore>();
    final sync = context.watch<FirebaseSyncService>();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Đồng bộ dữ liệu', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: p.textPrimary)),
                const SizedBox(height: 4),
                Text(sync.lastSyncText, style: TextStyle(fontSize: 12.5, color: p.textSecondary)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: _tile(p, 'Bản lắp đặt', '${store.installations.length}', p.accent)),
                    const SizedBox(width: 8),
                    Expanded(child: _tile(p, 'Box trong kho', '${store.inStockCount}', p.success)),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: sync.isSyncing
                        ? null
                        : () async {
                            final (_, msg) = await sync.pushSnapshot(
                              installations: store.installations,
                              warehouse: store.warehouse,
                            );
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                            }
                          },
                    icon: const Icon(Icons.sync_rounded),
                    label: Text(sync.isSyncing ? 'Đang đồng bộ…' : 'Đồng bộ ngay'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _tile(CommalPalette p, String label, String val, Color color) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: p.cardElevated, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
        child: Column(
          children: [
            Text(val, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
            Text(label, style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
          ],
        ),
      );
}
