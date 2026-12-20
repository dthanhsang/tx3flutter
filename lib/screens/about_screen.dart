import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/app_store.dart';
import '../services/firebase_sync_service.dart';
import '../theme/commal_theme.dart';

class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  static const _currentVersion = '2.0.0';
  bool _checkingUpdate = false;
  String _updateNote = '';
  String? _latestUrl;

  Future<void> _checkUpdate() async {
    setState(() {
      _checkingUpdate = true;
      _updateNote = '';
      _latestUrl = null;
    });
    try {
      final resp = await http.get(
        Uri.parse('https://api.github.com/repos/dthanhsang/tx3flutter/releases/latest'),
        headers: const {'Accept': 'application/vnd.github+json'},
      );
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final tag = (data['tag_name'] ?? '').toString();
        final url = (data['html_url'] ?? '').toString();
        setState(() {
          _updateNote = tag.isEmpty ? 'Đã ở bản mới nhất' : 'Bản mới nhất trên GitHub: $tag';
          _latestUrl = url.isEmpty ? null : url;
        });
      } else {
        setState(() => _updateNote = 'Chưa có bản Release hoặc lỗi mạng (${resp.statusCode})');
      }
    } catch (e) {
      setState(() => _updateNote = 'Không kiểm tra được cập nhật: $e');
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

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
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: Icon(Icons.system_update_rounded, color: p.accent),
                title: Text('Kiểm tra cập nhật', style: TextStyle(fontWeight: FontWeight.w600, color: p.textPrimary)),
                subtitle: Text(
                  _updateNote.isNotEmpty ? _updateNote : 'Phiên bản hiện tại: v$_currentVersion',
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
                trailing: _checkingUpdate
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.refresh_rounded),
                onTap: _checkingUpdate ? null : _checkUpdate,
              ),
              if (_latestUrl != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => launchUrl(Uri.parse(_latestUrl!), mode: LaunchMode.externalApplication),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: const Text('Mở trang tải bản mới trên GitHub'),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Commal Tools v$_currentVersion • © 2026 DTS@2026',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: p.textSecondary),
        ),
      ],
    );
  }
}
