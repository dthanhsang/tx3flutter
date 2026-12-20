import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/adb_bridge_service.dart';
import '../services/app_store.dart';
import '../theme/commal_theme.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _ipCtrl = TextEditingController(text: '192.168.0.106');
  final _portCtrl = TextEditingController(text: '5555');

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final adb = context.watch<AdbBridgeService>();
    final store = context.watch<AppStore>();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(11)),
                      child: Icon(Icons.wifi_rounded, color: p.accent, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Kết nối Android Box', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: p.textPrimary)),
                          Text(
                            adb.isConnected ? 'Đã kết nối ${adb.connectedHost}' : 'Nhập IP nội bộ và cổng ADB (mặc định 5555)',
                            style: TextStyle(fontSize: 12, color: adb.isConnected ? p.success : p.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(flex: 3, child: TextField(controller: _ipCtrl, decoration: const InputDecoration(labelText: 'Địa chỉ IP'))),
                    const SizedBox(width: 8),
                    Expanded(flex: 1, child: TextField(controller: _portCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port'))),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: adb.isConnected ? p.danger : p.accent,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: adb.isBusy
                        ? null
                        : () async {
                            if (adb.isConnected) {
                              await adb.disconnect();
                            } else {
                              final port = int.tryParse(_portCtrl.text.trim()) ?? 5555;
                              final (ok, msg) = await adb.connect(_ipCtrl.text, port);
                              if (ok) await store.addSavedHost('${_ipCtrl.text.trim()}:$port');
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                              }
                            }
                          },
                    child: Text(adb.isConnected ? 'Ngắt kết nối' : (adb.isBusy ? 'Đang kết nối…' : 'Kết nối ADB'), style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (store.savedHosts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Text('Box gần đây', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary)),
          ),
          Card(
            child: Column(
              children: store.savedHosts
                  .map((h) => ListTile(
                        leading: Icon(Icons.tv_rounded, color: p.accent),
                        title: Text(h, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600)),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () {
                          final parts = h.split(':');
                          _ipCtrl.text = parts.first;
                          if (parts.length > 1) _portCtrl.text = parts[1];
                        },
                      ))
                  .toList(),
            ),
          ),
        ],
      ],
    );
  }
}
