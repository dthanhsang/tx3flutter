import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/adb_bridge_service.dart';
import '../theme/commal_theme.dart';

class UtilitiesScreen extends StatefulWidget {
  const UtilitiesScreen({super.key});

  @override
  State<UtilitiesScreen> createState() => _UtilitiesScreenState();
}

class _UtilitiesScreenState extends State<UtilitiesScreen> {
  static const _kAirDroidEmail = 'airdroid_email_saved';
  String _apkStatus = '';
  String _airDroidStatus = '';

  Future<void> _pickAndInstallApks() async {
    final adb = context.read<AdbBridgeService>();
    if (!adb.isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Vui lòng kết nối ADB trước')));
      return;
    }
    final res = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: const ['apk'],
    );
    if (res == null || res.files.isEmpty) return;
    final paths = res.paths.whereType<String>().toList();
    setState(() => _apkStatus = 'Đang đẩy & cài ${paths.length} file APK...');
    final out = await adb.installApks(paths);
    if (!mounted) return;
    setState(() => _apkStatus = out);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out)));
  }

  Future<void> _promptAndRunAirDroid() async {
    final adb = context.read<AdbBridgeService>();
    if (!adb.isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Vui lòng kết nối ADB trước')));
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final emailCtrl = TextEditingController(text: prefs.getString(_kAirDroidEmail) ?? '');
    final passCtrl = TextEditingController();
    var obscure = true;

    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Tự động cấu hình AirDroid'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Nhập tài khoản AirDroid để tự động mở app, cấp quyền và bật điều khiển từ xa.',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email AirDroid', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: passCtrl,
                obscureText: obscure,
                decoration: InputDecoration(
                  labelText: 'Mật khẩu AirDroid',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    onPressed: () => setLocal(() => obscure = !obscure),
                    icon: Icon(obscure ? Icons.visibility_off : Icons.visibility),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Bắt đầu'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final email = emailCtrl.text.trim();
    final pass = passCtrl.text;
    if (email.isNotEmpty) {
      await prefs.setString(_kAirDroidEmail, email);
    }
    setState(() => _airDroidStatus = 'Đang chạy tự động cấu hình AirDroid...');
    final msg = await adb.runAirDroidAutomation(email: email, password: pass);
    if (!mounted) return;
    setState(() => _airDroidStatus = msg);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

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
                Text('Cài file APK lên Box (1 hoặc nhiều file)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: p.textPrimary)),
                const SizedBox(height: 4),
                Text(
                  'Chọn 1 hoặc nhiều tệp .apk từ điện thoại. App đẩy thẳng lên Box qua ADB sync: và chạy pm install -r -d.',
                  style: TextStyle(fontSize: 12, color: p.textSecondary),
                ),
                if (adb.isBusy && adb.apkProgress > 0) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(value: adb.apkProgress),
                ],
                if (_apkStatus.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_apkStatus, style: TextStyle(fontSize: 12, color: _apkStatus.contains('Lỗi') ? p.danger : p.success)),
                ],
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: adb.isBusy ? null : _pickAndInstallApks,
                    icon: const Icon(Icons.install_mobile_rounded),
                    label: Text(adb.isBusy ? 'Đang xử lý…' : 'Chọn file .apk & cài lên Box'),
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
            subtitle: Text(
              _airDroidStatus.isNotEmpty ? _airDroidStatus : 'Mở, cấp quyền & thiết lập com.sand.airdroid',
              style: TextStyle(fontSize: 12, color: p.textSecondary),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: adb.isBusy ? null : _promptAndRunAirDroid,
          ),
        ),
      ],
    );
  }
}
