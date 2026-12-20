import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/app_store.dart';
import '../services/export_service.dart';
import '../services/firebase_sync_service.dart';
import '../theme/commal_theme.dart';
import 'map_screen.dart';

class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final store = context.watch<AppStore>();
    final sync = context.watch<FirebaseSyncService>();
    final locatedCount = store.installations.where((e) => e.hasLocation).length;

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
                    Expanded(child: _tile(p, 'Trong kho', '${store.inStockCount}', p.success)),
                    const SizedBox(width: 8),
                    Expanded(child: _tile(p, 'Có GPS', '$locatedCount', p.warning)),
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
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                          },
                    icon: const Icon(Icons.sync_rounded),
                    label: Text(sync.isSyncing ? 'Đang đồng bộ…' : 'Đồng bộ ngay'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.table_chart_outlined, color: p.success),
                title: Text('Xuất báo cáo Excel (.xlsx)', style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary)),
                subtitle: Text('Gồm 2 sheet: LapDat và KhoBox', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  final msg = await ExportService.exportExcelAndShare(
                    installations: store.installations,
                    warehouse: store.warehouse,
                  );
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                },
              ),
              Divider(height: 1, color: p.border),
              ListTile(
                leading: Icon(Icons.data_object_rounded, color: p.accent),
                title: Text('Sao lưu file JSON', style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary)),
                subtitle: Text('Xuất toàn bộ lắp đặt & kho box', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  final msg = await ExportService.exportJsonBackupAndShare(
                    installations: store.installations,
                    warehouse: store.warehouse,
                  );
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                },
              ),
              Divider(height: 1, color: p.border),
              ListTile(
                leading: Icon(Icons.restore_rounded, color: p.accent),
                title: Text('Khôi phục từ file JSON', style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary)),
                subtitle: Text('Nhập lại bản sao lưu lắp đặt & kho box', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () async {
                  final res = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['json']);
                  if (res == null || res.files.single.path == null) return;
                  try {
                    final raw = await File(res.files.single.path!).readAsString();
                    final (iCount, wCount) = await store.importBackupJson(raw);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Đã khôi phục $iCount lắp đặt & $wCount box trong kho')),
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi đọc JSON: $e')));
                    }
                  }
                },
              ),
              Divider(height: 1, color: p.border),
              ListTile(
                leading: Icon(Icons.map_outlined, color: p.warning),
                title: Text('Bản đồ các Box đã lắp ($locatedCount)', style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary)),
                subtitle: Text('Xem ghim OpenStreetMap & chỉ đường Google Maps', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MapScreen())),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tile(CommalPalette p, String label, String val, Color color) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: p.cardElevated, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
        child: Column(
          children: [
            Text(val, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: color)),
            Text(label, style: TextStyle(fontSize: 11, color: p.textSecondary)),
          ],
        ),
      );
}
