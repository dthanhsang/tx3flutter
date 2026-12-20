import 'package:flutter/material.dart';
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
  final _quickCommands = const [
    ('Lấy MAC', 'cat /sys/class/net/eth0/address'),
    ('Android Ver', 'getprop ro.build.version.release'),
    ('IP LAN', 'ip addr show wlan0 | grep inet'),
    ('Khởi động lại', 'reboot'),
  ];

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final adb = context.watch<AdbBridgeService>();
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Lệnh nhanh', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: p.textPrimary)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _quickCommands
                      .map((c) => ActionChip(
                            label: Text(c.$1, style: const TextStyle(fontSize: 12)),
                            onPressed: () => adb.shell(c.$2),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: _cmdCtrl, decoration: const InputDecoration(hintText: 'Nhập lệnh shell ADB…'))),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () {
                        final cmd = _cmdCtrl.text.trim();
                        if (cmd.isNotEmpty) adb.shell(cmd);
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
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: p.terminalBg, borderRadius: BorderRadius.circular(18)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Terminal', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                  TextButton(onPressed: adb.clearLogs, child: const Text('Xoá', style: TextStyle(color: Colors.white70))),
                ],
              ),
              const SizedBox(height: 6),
              if (adb.logs.isEmpty)
                const Text('Chưa có output…', style: TextStyle(color: Colors.white54, fontFamily: 'monospace', fontSize: 12))
              else
                ...adb.logs.take(20).map((l) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(l, style: TextStyle(color: p.terminalText, fontFamily: 'monospace', fontSize: 11.5)),
                    )),
            ],
          ),
        ),
      ],
    );
  }
}
