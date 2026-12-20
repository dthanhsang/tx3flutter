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
  final _hostCtrl = TextEditingController(text: '192.168.1.');
  final _portCtrl = TextEditingController(text: '5555');

  Future<void> _connectHost(String host, int port) async {
    final adb = context.read<AdbBridgeService>();
    final store = context.read<AppStore>();
    final (ok, msg) = await adb.connect(host, port);
    if (ok) await store.addSavedHost('$host:$port');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _scanLan() async {
    final adb = context.read<AdbBridgeService>();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 5555;
    final list = await adb.scanLan(port: port);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(list.isEmpty ? 'Không tìm thấy Box mở cổng $port trong mạng LAN' : 'Tìm thấy ${list.length} thiết bị')),
    );
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final adb = context.watch<AdbBridgeService>();
    final store = context.watch<AppStore>();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Card Kết nối thủ công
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
                      child: Icon(Icons.wifi_tethering_rounded, color: p.accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Kết nối Android Box', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: p.textPrimary)),
                          Text(
                            adb.isConnected ? 'Đang kết nối ${adb.connectedHost}' : 'Nhập IP:port hoặc quét LAN / Hotspot',
                            style: TextStyle(fontSize: 12, color: adb.isConnected ? p.success : p.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _hostCtrl,
                        keyboardType: TextInputType.url,
                        decoration: const InputDecoration(labelText: 'Địa chỉ IP Box'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _portCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Port'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: adb.isBusy ? null : _scanLan,
                        icon: const Icon(Icons.radar_rounded, size: 18),
                        label: const Text('Quét LAN', maxLines: 1, softWrap: false),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton(
                        onPressed: adb.isBusy
                            ? null
                            : () async {
                                if (adb.isConnected) {
                                  await adb.disconnect();
                                  return;
                                }
                                final host = _hostCtrl.text.trim();
                                final port = int.tryParse(_portCtrl.text.trim()) ?? 5555;
                                await _connectHost(host, port);
                              },
                        child: Text(
                          adb.isConnected ? 'Ngắt kết nối' : (adb.isBusy ? 'Đang xử lý…' : 'Kết nối ADB'),
                          maxLines: 1,
                          softWrap: false,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),

        // Thẻ Box đang kết nối + MAC + Tắt tiếng YouTube nhanh
        if (adb.isConnected) ...[
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.tv_rounded, color: p.success, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Box đang kết nối: ${adb.connectedHost}',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5, color: p.textPrimary),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Đọc lại MAC',
                        onPressed: () => adb.fetchMacAddress(),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                      ),
                    ],
                  ),
                  Text(
                    'MAC: ${adb.connectedMac ?? "Đang đọc…"}',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: p.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: adb.isBusy
                          ? null
                          : () async {
                              final msg = await adb.muteYouTubeReading();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
                              }
                            },
                      icon: const Icon(Icons.volume_off_rounded, size: 18),
                      label: const Text('Tắt tiếng đọc chữ YouTube nhanh', maxLines: 1, softWrap: false),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],

        // Kết quả quét LAN
        if (adb.discoveredIps.isNotEmpty) ...[
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Text(
              'Thiết bị tìm thấy trong mạng LAN (${adb.discoveredIps.length})',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary),
            ),
          ),
          Card(
            child: Column(
              children: adb.discoveredIps
                  .map(
                    (ip) => ListTile(
                      leading: Icon(Icons.cast_connected_rounded, color: p.success, size: 20),
                      title: Text(ip, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600)),
                      subtitle: Text('Cổng ${_portCtrl.text.trim().isEmpty ? "5555" : _portCtrl.text.trim()} • Chạm để kết nối',
                          style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        _hostCtrl.text = ip;
                        final port = int.tryParse(_portCtrl.text.trim()) ?? 5555;
                        _connectHost(ip, port);
                      },
                    ),
                  )
                  .toList(),
            ),
          ),
        ],

        // Box gần đây
        if (store.savedHosts.isNotEmpty) ...[
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Text('Box gần đây', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textSecondary)),
          ),
          Card(
            child: Column(
              children: store.savedHosts
                  .map(
                    (h) => ListTile(
                      leading: Icon(Icons.router_rounded, color: p.accent, size: 20),
                      title: Text(h, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.w600)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () {
                        final parts = h.split(':');
                        _hostCtrl.text = parts.first;
                        if (parts.length > 1) _portCtrl.text = parts[1];
                      },
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ],
    );
  }
}
