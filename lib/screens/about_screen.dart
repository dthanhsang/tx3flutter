import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/app_store.dart';
import '../services/firebase_sync_service.dart';
import '../theme/commal_theme.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  void _openChangePassword(BuildContext context) {
    final oldCtrl = TextEditingController();
    final newCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Đổi mật khẩu', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: oldCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Mật khẩu hiện tại')),
            const SizedBox(height: 8),
            TextField(controller: newCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Mật khẩu mới')),
            const SizedBox(height: 8),
            TextField(controller: confirmCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Xác nhận mật khẩu mới')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          FilledButton(
            onPressed: () async {
              if (newCtrl.text != confirmCtrl.text) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Xác nhận mật khẩu mới chưa khớp')));
                return;
              }
              final (_, msg) = await context.read<FirebaseSyncService>().changePassword(oldCtrl.text, newCtrl.text);
              if (ctx.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
              }
            },
            child: const Text('Cập nhật'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final store = context.watch<AppStore>();
    final auth = context.watch<FirebaseSyncService>();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: p.accent,
                      child: const Icon(Icons.person_rounded, color: Colors.white),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(auth.currentUser?.name ?? 'Tài khoản', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: p.textPrimary)),
                          Text(auth.currentUser?.email ?? '', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _openChangePassword(context),
                        icon: const Icon(Icons.key_rounded, size: 16),
                        label: const Text('Đổi mật khẩu', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: p.danger, foregroundColor: Colors.white),
                        onPressed: auth.logout,
                        icon: const Icon(Icons.logout_rounded, size: 16),
                        label: const Text('Đăng xuất', style: TextStyle(fontSize: 12)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: SwitchListTile(
            title: Text('Giao diện tối (Dark Mode)', style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary)),
            subtitle: Text('Đồng bộ giao diện iOS trên cả Android & iOS', style: TextStyle(fontSize: 12, color: p.textSecondary)),
            value: store.isDarkMode,
            onChanged: (_) => store.toggleDarkMode(),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Commal Tools v2.0.0 • © 2026 DTS@2026',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: p.textSecondary),
        ),
      ],
    );
  }
}
