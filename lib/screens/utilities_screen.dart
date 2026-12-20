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
  String _toolOutput = '';

  bool _ensureConnected(AdbBridgeService adb) {
    if (!adb.isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Vui lòng kết nối ADB trước')));
      return false;
    }
    return true;
  }

  Future<void> _pickAndInstallApks() async {
    final adb = context.read<AdbBridgeService>();
    if (!_ensureConnected(adb)) return;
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
    if (!_ensureConnected(adb)) return;
    final prefs = await SharedPreferences.getInstance();
    final emailCtrl = TextEditingController(text: prefs.getString(_kAirDroidEmail) ?? '');
    final passCtrl = TextEditingController();
    var obscure = true;

    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('AirDroid Tự động (Remote)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Nhập tài khoản AirDroid để tự động mở app, cấp quyền và bật điều khiển từ xa (10 bước).',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email AirDroid (lưu tạm)'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: passCtrl,
                obscureText: obscure,
                decoration: InputDecoration(
                  labelText: 'Mật khẩu AirDroid',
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
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Bắt đầu')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final email = emailCtrl.text.trim();
    final pass = passCtrl.text;
    if (email.isNotEmpty) await prefs.setString(_kAirDroidEmail, email);

    if (!mounted) return;
    setState(() => _airDroidStatus = 'Đang chạy tự động cấu hình AirDroid...');
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Consumer<AdbBridgeService>(
        builder: (ctx, svc, _) => AlertDialog(
          title: const Text('Tiến trình AirDroid'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (svc.isBusy) const LinearProgressIndicator(),
                const SizedBox(height: 8),
                Text(svc.airDroidStatus, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                const SizedBox(height: 8),
                Container(
                  height: 160,
                  width: double.infinity,
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: const Color(0xFF0B1120), borderRadius: BorderRadius.circular(10)),
                  child: ListView(
                    children: svc.airDroidLogs
                        .map((e) => Text(e, style: const TextStyle(color: Color(0xFF4ADE80), fontSize: 11, fontFamily: 'monospace')))
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: svc.isBusy ? null : () => Navigator.pop(ctx),
              child: Text(svc.isBusy ? 'Đang chạy…' : 'Đóng'),
            ),
          ],
        ),
      ),
    );

    final msg = await adb.runAirDroidAutomation(email: email, password: pass);
    if (!mounted) return;
    setState(() => _airDroidStatus = msg);
  }

  Future<void> _openAppManager() async {
    final adb = context.read<AdbBridgeService>();
    if (!_ensureConnected(adb)) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _AppManagerSheet(adb: adb),
    );
  }

  Future<void> _openLauncherSwitcher() async {
    final adb = context.read<AdbBridgeService>();
    if (!_ensureConnected(adb)) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _LauncherSheet(adb: adb),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final adb = context.watch<AdbBridgeService>();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Cài APK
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

        // Tiện ích nhanh
        Card(
          child: Column(
            children: [
              _toolTile(
                p,
                Icons.bolt_rounded,
                p.accent,
                'AirDroid Tự động (Remote 10 bước)',
                _airDroidStatus.isNotEmpty ? _airDroidStatus : 'Mở, cấp quyền & thiết lập com.sand.airdroid',
                adb.isBusy ? null : _promptAndRunAirDroid,
              ),
              Divider(height: 1, color: p.border),
              _toolTile(
                p,
                Icons.volume_off_rounded,
                p.danger,
                'Tắt tiếng đọc chữ YouTube nhanh',
                'Tắt TalkBack / TopAppMonitor Accessibility',
                adb.isBusy
                    ? null
                    : () async {
                        if (!_ensureConnected(adb)) return;
                        final msg = await adb.muteYouTubeReading();
                        if (!mounted) return;
                        setState(() => _toolOutput = msg);
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                      },
              ),
              Divider(height: 1, color: p.border),
              _toolTile(
                p,
                Icons.schedule_rounded,
                p.warning,
                'Đồng bộ thời gian (Việt Nam)',
                'Đặt múi giờ Asia/Ho_Chi_Minh & auto_time',
                adb.isBusy
                    ? null
                    : () async {
                        if (!_ensureConnected(adb)) return;
                        final msg = await adb.syncTimeVietnam();
                        if (!mounted) return;
                        setState(() => _toolOutput = msg);
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã đặt múi giờ Asia/Ho_Chi_Minh')));
                      },
              ),
              Divider(height: 1, color: p.border),
              _toolTile(
                p,
                Icons.cleaning_services_rounded,
                p.success,
                'CleanYourTV (Dọn rác & RAM)',
                'Dọn cache ứng dụng & giải phóng RAM chạy ngầm',
                adb.isBusy
                    ? null
                    : () async {
                        if (!_ensureConnected(adb)) return;
                        final msg = await adb.cleanYourTv();
                        if (!mounted) return;
                        setState(() => _toolOutput = msg);
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã dọn cache & giải phóng RAM')));
                      },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Quản lý ứng dụng & Launcher
        Card(
          child: Column(
            children: [
              _toolTile(
                p,
                Icons.apps_rounded,
                p.accent,
                'Quản lý ứng dụng trên Box',
                'Tìm kiếm, mở, buộc dừng, xóa dữ liệu, gỡ cài đặt',
                _openAppManager,
              ),
              Divider(height: 1, color: p.border),
              _toolTile(
                p,
                Icons.home_work_outlined,
                p.warning,
                'Đổi Launcher mặc định',
                'Quét danh sách Launcher, đặt mặc định & mở cài đặt Home',
                _openLauncherSwitcher,
              ),
            ],
          ),
        ),

        if (_toolOutput.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: p.terminalBg, borderRadius: BorderRadius.circular(14)),
            child: Text(_toolOutput, style: TextStyle(color: p.terminalText, fontFamily: 'monospace', fontSize: 11.5)),
          ),
        ],
      ],
    );
  }

  Widget _toolTile(CommalPalette p, IconData icon, Color color, String title, String subtitle, VoidCallback? onTap) {
    return ListTile(
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(color: color.withOpacity(0.14), borderRadius: BorderRadius.circular(11)),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(title, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5, color: p.textPrimary)),
      subtitle: Text(subtitle, style: TextStyle(fontSize: 11.5, color: p.textSecondary), maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: onTap,
    );
  }
}

class _AppManagerSheet extends StatefulWidget {
  final AdbBridgeService adb;
  const _AppManagerSheet({required this.adb});

  @override
  State<_AppManagerSheet> createState() => _AppManagerSheetState();
}

class _AppManagerSheetState extends State<_AppManagerSheet> {
  List<String> _apps = [];
  String _query = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await widget.adb.listInstalledPackages();
    if (!mounted) return;
    setState(() {
      _apps = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final filtered = _query.trim().isEmpty
        ? _apps
        : _apps.where((e) => e.toLowerCase().contains(_query.trim().toLowerCase())).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      maxChildSize: 0.94,
      builder: (ctx, scrollCtrl) => Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Text('Quản lý ứng dụng (${filtered.length})', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: p.textPrimary)),
            const SizedBox(height: 10),
            TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Tìm tên package (vd: youtube, netflix…)',
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      controller: scrollCtrl,
                      itemCount: filtered.length,
                      itemBuilder: (ctx, i) {
                        final pkg = filtered[i];
                        return ListTile(
                          dense: true,
                          title: Text(pkg, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5)),
                          trailing: PopupMenuButton<String>(
                            onSelected: (action) async {
                              if (action == 'open') {
                                await widget.adb.openApp(pkg);
                              } else if (action == 'stop') {
                                await widget.adb.forceStopApp(pkg);
                              } else if (action == 'clear') {
                                await widget.adb.clearAppData(pkg);
                              } else if (action == 'uninstall') {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (d) => AlertDialog(
                                    title: const Text('Gỡ cài đặt ứng dụng?'),
                                    content: Text('Bạn có chắc muốn gỡ $pkg?'),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Hủy')),
                                      FilledButton(
                                        style: FilledButton.styleFrom(backgroundColor: p.danger),
                                        onPressed: () => Navigator.pop(d, true),
                                        child: const Text('Gỡ cài đặt'),
                                      ),
                                    ],
                                  ),
                                );
                                if (ok == true) {
                                  await widget.adb.uninstallApp(pkg);
                                  _load();
                                }
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'open', child: Text('Mở ứng dụng')),
                              PopupMenuItem(value: 'stop', child: Text('Buộc dừng')),
                              PopupMenuItem(value: 'clear', child: Text('Xóa dữ liệu')),
                              PopupMenuItem(value: 'uninstall', child: Text('Gỡ cài đặt')),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LauncherSheet extends StatefulWidget {
  final AdbBridgeService adb;
  const _LauncherSheet({required this.adb});

  @override
  State<_LauncherSheet> createState() => _LauncherSheetState();
}

class _LauncherSheetState extends State<_LauncherSheet> {
  List<String> _launchers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await widget.adb.listLaunchers();
    if (!mounted) return;
    setState(() {
      _launchers = list;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      builder: (ctx, scrollCtrl) => Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Đổi Launcher mặc định', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: p.textPrimary)),
                TextButton(
                  onPressed: () => widget.adb.openHomeSettings(),
                  child: const Text('Mở cài đặt Home'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _launchers.isEmpty
                      ? Center(child: Text('Không tìm thấy Launcher nào', style: TextStyle(color: p.textSecondary)))
                      : ListView.builder(
                          controller: scrollCtrl,
                          itemCount: _launchers.length,
                          itemBuilder: (ctx, i) {
                            final comp = _launchers[i];
                            return ListTile(
                              title: Text(comp, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                              trailing: FilledButton(
                                onPressed: () async {
                                  final out = await widget.adb.setDefaultLauncher(comp);
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(out.isEmpty ? 'Đã đặt $comp' : out)));
                                  }
                                },
                                child: const Text('Đặt'),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
