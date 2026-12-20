import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../services/adb_bridge_service.dart';
import '../theme/commal_theme.dart';

class CommandsScreen extends StatefulWidget {
  const CommandsScreen({super.key});

  @override
  State<CommandsScreen> createState() => _CommandsScreenState();
}

class _CommandsScreenState extends State<CommandsScreen> {
  final _cmdCtrl = TextEditingController();

  static const _quick = [
    ('MAC eth0', 'cat /sys/class/net/eth0/address'),
    ('Model', 'getprop ro.product.model'),
    ('Android', 'getprop ro.build.version.release'),
    ('RAM', 'free -m'),
    ('Dung lượng', 'df -h /data'),
    ('Mạng IP', 'ip addr show eth0'),
  ];

  @override
  void dispose() {
    _cmdCtrl.dispose();
    super.dispose();
  }

  Widget _remoteBtn(BuildContext ctx, AdbBridgeService adb, IconData icon, String label, int keyCode) {
    final p = CommalPalette.of(ctx);
    return Expanded(
      child: OutlinedButton(
        onPressed: adb.isConnected ? () => adb.sendKeyEvent(keyCode, label) : null,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 10),
          side: BorderSide(color: p.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18),
            const SizedBox(height: 2),
            Text(label, maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 10.5)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final adb = context.watch<AdbBridgeService>();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Phím tắt Tắt tiếng đọc chữ YouTube nhanh
        Card(
          child: ListTile(
            leading: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: p.danger.withOpacity(0.14), borderRadius: BorderRadius.circular(11)),
              child: Icon(Icons.volume_off_rounded, color: p.danger),
            ),
            title: Text('Tắt tiếng đọc chữ YouTube nhanh', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: p.textPrimary)),
            subtitle: Text('Tắt Accessibility / TalkBack đọc chữ trên Box', style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
            trailing: FilledButton(
              onPressed: adb.isConnected && !adb.isBusy
                  ? () async {
                      final msg = await adb.muteYouTubeReading();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                      }
                    }
                  : null,
              child: const Text('Tắt ngay', maxLines: 1, softWrap: false),
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Nguồn & Điều khiển Box
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Nguồn & Điều khiển Box', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: p.textPrimary)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: adb.isConnected ? () => adb.sendKeyEvent(26, 'Nút nguồn') : null,
                        icon: const Icon(Icons.power_settings_new_rounded, size: 18),
                        label: const Text('Nút nguồn', maxLines: 1, softWrap: false),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: adb.isConnected
                            ? () async {
                                final ok = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('Khởi động lại Box?'),
                                    content: const Text('Kết nối ADB sẽ tạm ngắt cho đến khi Box khởi động xong.'),
                                    actions: [
                                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Hủy')),
                                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Khởi động lại')),
                                    ],
                                  ),
                                );
                                if (ok == true) await adb.rebootBox();
                              }
                            : null,
                        icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        label: const Text('Khởi động lại', maxLines: 1, softWrap: false),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _remoteBtn(context, adb, Icons.home_rounded, 'Home', 3),
                    const SizedBox(width: 6),
                    _remoteBtn(context, adb, Icons.arrow_back_rounded, 'Back', 4),
                    const SizedBox(width: 6),
                    _remoteBtn(context, adb, Icons.volume_down_rounded, 'Vol -', 25),
                    const SizedBox(width: 6),
                    _remoteBtn(context, adb, Icons.volume_up_rounded, 'Vol +', 24),
                    const SizedBox(width: 6),
                    _remoteBtn(context, adb, Icons.volume_mute_rounded, 'Mute', 164),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    _remoteBtn(context, adb, Icons.keyboard_arrow_left_rounded, 'Trái', 21),
                    const SizedBox(width: 6),
                    _remoteBtn(context, adb, Icons.keyboard_arrow_up_rounded, 'Lên', 19),
                    const SizedBox(width: 6),
                    _remoteBtn(context, adb, Icons.check_circle_outline_rounded, 'OK', 23),
                    const SizedBox(width: 6),
                    _remoteBtn(context, adb, Icons.keyboard_arrow_down_rounded, 'Xuống', 20),
                    const SizedBox(width: 6),
                    _remoteBtn(context, adb, Icons.keyboard_arrow_right_rounded, 'Phải', 22),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Lệnh nhanh & Shell tùy chỉnh
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Lệnh nhanh & Shell ADB', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5, color: p.textPrimary)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _quick
                      .map((c) => ActionChip(
                            label: Text(c.$1, style: const TextStyle(fontSize: 12)),
                            onPressed: () => adb.shell(c.$2),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _cmdCtrl,
                        decoration: const InputDecoration(hintText: 'Nhập lệnh shell ADB…'),
                        onSubmitted: (v) {
                          if (v.trim().isNotEmpty) {
                            adb.shell(v.trim());
                            _cmdCtrl.clear();
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        final v = _cmdCtrl.text.trim();
                        if (v.isNotEmpty) {
                          adb.shell(v);
                          _cmdCtrl.clear();
                        }
                      },
                      child: const Text('Chạy'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Terminal
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: p.terminalBg, borderRadius: BorderRadius.circular(16)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Terminal', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  Row(
                    children: [
                      TextButton(
                        onPressed: adb.logs.isEmpty
                            ? null
                            : () {
                                Clipboard.setData(ClipboardData(text: adb.logs.join('\n')));
                                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã copy log Terminal')));
                              },
                        child: const Text('Copy', style: TextStyle(color: Colors.white70)),
                      ),
                      TextButton(onPressed: adb.clearLogs, child: const Text('Xoá', style: TextStyle(color: Colors.white70))),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
              if (adb.logs.isEmpty)
                const Text('Chưa có output…', style: TextStyle(color: Colors.white54, fontFamily: 'monospace', fontSize: 12))
              else
                ...adb.logs.take(40).map(
                      (l) => Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text(l, style: TextStyle(color: p.terminalText, fontFamily: 'monospace', fontSize: 11.5)),
                      ),
                    ),
            ],
          ),
        ),
      ],
    );
  }
}
