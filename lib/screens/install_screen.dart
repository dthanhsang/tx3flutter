import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/commal_models.dart';
import '../services/app_store.dart';
import '../services/firebase_sync_service.dart';
import '../theme/commal_theme.dart';

class InstallScreen extends StatefulWidget {
  const InstallScreen({super.key});

  @override
  State<InstallScreen> createState() => _InstallScreenState();
}

class _InstallScreenState extends State<InstallScreen> {
  int _subTab = 0; // 0: Lắp mới, 1: Danh sách, 2: Kho, 3: Nhóm
  int _dateFilter = 0; // 0: Tất cả, 1: Hôm nay, 2: 7 ngày, 3: 30 ngày
  String _search = '';
  WarehouseStatus? _whFilter;

  final _macCtrl = TextEditingController();
  final _stvIdCtrl = TextEditingController();
  final _svcIdCtrl = TextEditingController();
  final _roomCtrl = TextEditingController();
  final _addrCtrl = TextEditingController();
  final _daysCtrl = TextEditingController(text: '30');
  final _noteCtrl = TextEditingController();
  BoxServiceType _service = BoxServiceType.international;
  InstallationActionType _action = InstallationActionType.newInstall;

  @override
  void initState() {
    super.initState();
    final store = context.read<AppStore>();
    if (store.cachedAddress.isNotEmpty) {
      _addrCtrl.text = store.cachedAddress;
    }
  }

  Future<void> _saveInstall() async {
    final mac = _macCtrl.text.trim();
    if (mac.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Vui lòng nhập MAC Address')));
      return;
    }
    final store = context.read<AppStore>();
    final sync = context.read<FirebaseSyncService>();
    final days = int.tryParse(_daysCtrl.text.trim());
    final item = BoxInstallation(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      macAddress: mac,
      service: _service,
      actionType: _action,
      internationalId: _stvIdCtrl.text.trim(),
      serviceId: _service.needsTwoIds ? _svcIdCtrl.text.trim() : '',
      room: _roomCtrl.text.trim(),
      address: _addrCtrl.text.trim(),
      note: _noteCtrl.text.trim(),
      latitude: store.cachedLat,
      longitude: store.cachedLon,
      expiryDays: days,
      expiryAt: days != null ? DateTime.now().add(Duration(days: days)) : null,
    );
    final msg = await store.saveInstallation(item);
    await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
    if (!mounted) return;
    _macCtrl.clear();
    _stvIdCtrl.clear();
    _svcIdCtrl.clear();
    _roomCtrl.clear();
    _noteCtrl.clear();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _openImportDialog() {
    final macCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '10');
    final modelCtrl = TextEditingController(text: 'TX3 Mini 2/16');
    final sourceCtrl = TextEditingController(text: 'Lô mới');
    final noteCtrl = TextEditingController();
    var mode = 0;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(mode == 0 ? 'Nhập box vào kho' : 'Nhập số lượng lớn', style: const TextStyle(fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CupertinoSlidingSegmentedControl<int>(
                  groupValue: mode,
                  children: const {
                    0: Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('Theo MAC', style: TextStyle(fontSize: 12))),
                    1: Padding(padding: EdgeInsets.symmetric(horizontal: 10), child: Text('Số lượng lớn', style: TextStyle(fontSize: 12))),
                  },
                  onValueChanged: (v) => setS(() => mode = v ?? 0),
                ),
                const SizedBox(height: 12),
                if (mode == 0) ...[
                  TextField(controller: macCtrl, decoration: const InputDecoration(labelText: 'MAC Address', hintText: 'F2:24:F1:XX:XX:XX')),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: _compactBtn(Icons.qr_code_scanner, 'Quét', () {})),
                      const SizedBox(width: 6),
                      Expanded(child: _compactBtn(Icons.camera_alt_outlined, 'Chụp', () {})),
                      const SizedBox(width: 6),
                      Expanded(child: _compactBtn(Icons.photo_library_outlined, 'Ảnh', () {})),
                    ],
                  ),
                ] else ...[
                  TextField(controller: qtyCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Số lượng (tối đa 200)')),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: [5, 10, 20, 50]
                        .map((q) => ChoiceChip(
                              label: Text('+$q', style: const TextStyle(fontSize: 11)),
                              selected: qtyCtrl.text == '$q',
                              onSelected: (_) => setS(() => qtyCtrl.text = '$q'),
                            ))
                        .toList(),
                  ),
                ],
                const SizedBox(height: 10),
                TextField(controller: modelCtrl, decoration: const InputDecoration(labelText: 'Dòng box')),
                const SizedBox(height: 8),
                TextField(controller: sourceCtrl, decoration: const InputDecoration(labelText: 'Nguồn / Lô nhập')),
                const SizedBox(height: 8),
                TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'Ghi chú')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
            FilledButton(
              onPressed: () async {
                final store = context.read<AppStore>();
                final sync = context.read<FirebaseSyncService>();
                final res = mode == 0
                    ? await store.importByMac(macCtrl.text, model: modelCtrl.text, source: sourceCtrl.text, note: noteCtrl.text)
                    : await store.importBulkWithoutMac(int.tryParse(qtyCtrl.text) ?? 0, model: modelCtrl.text, source: sourceCtrl.text, note: noteCtrl.text);
                if (res.$1) {
                  await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
                }
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res.$2)));
                }
              },
              child: Text(mode == 0 ? 'Thêm (+1)' : 'Nhập lô'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _compactBtn(IconData icon, String label, VoidCallback onTap) => OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 14),
            const SizedBox(width: 3),
            Text(label, maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 11.5)),
          ],
        ),
      );

  void _openActionSheet(BoxInstallation item) {
    final p = CommalPalette.of(context);
    final isRetrieved = item.actionType == InstallationActionType.retrieve;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(12)),
                    child: Icon(Icons.tv_rounded, color: p.accent, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.macAddress, style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 14.5, color: p.textPrimary)),
                        Text('${item.service.label} • ${item.actionType.label}', style: TextStyle(fontSize: 12, color: p.textSecondary)),
                      ],
                    ),
                  ),
                  IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
                ],
              ),
              const SizedBox(height: 12),
              _sheetRow(p, Icons.copy_rounded, 'Copy tin nhắn', p.accent, () {
                Clipboard.setData(ClipboardData(text: item.buildCopyMessage()));
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã copy tin nhắn')));
              }),
              if (!isRetrieved) ...[
                const SizedBox(height: 8),
                _sheetRow(p, Icons.inventory_2_outlined, 'Thu hồi box về kho', p.warning, () async {
                  final store = context.read<AppStore>();
                  item.actionType = InstallationActionType.retrieve;
                  await store.updateInstallation(item);
                  await store.recallToStock(item.macAddress);
                  if (ctx.mounted) Navigator.pop(ctx);
                }),
              ],
              const SizedBox(height: 8),
              _sheetRow(p, Icons.delete_outline_rounded, 'Xoá bản lắp đặt', p.danger, () async {
                await context.read<AppStore>().deleteInstallation(item.id);
                if (ctx.mounted) Navigator.pop(ctx);
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetRow(CommalPalette p, IconData icon, String title, Color color, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: p.cardElevated,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.border),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: color.withOpacity(0.14), borderRadius: BorderRadius.circular(10)),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: TextStyle(fontWeight: FontWeight.w600, color: color == p.danger ? p.danger : p.textPrimary))),
              Icon(Icons.chevron_right_rounded, color: p.textSecondary, size: 18),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    final store = context.watch<AppStore>();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
          child: SizedBox(
            width: double.infinity,
            child: CupertinoSlidingSegmentedControl<int>(
              groupValue: _subTab,
              children: {
                0: const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Lắp mới', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                1: const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Danh sách', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                2: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('Kho (${store.warehouse.length})', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                3: const Padding(padding: EdgeInsets.symmetric(vertical: 6), child: Text('Nhóm', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
              },
              onValueChanged: (v) => setState(() => _subTab = v ?? 0),
            ),
          ),
        ),
        Expanded(
          child: switch (_subTab) {
            0 => _buildNewForm(p),
            1 => _buildList(p, store),
            2 => _buildWarehouse(p, store),
            _ => _buildTeam(p, store),
          },
        ),
      ],
    );
  }

  Widget _buildNewForm(CommalPalette p) => ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Thông tin lắp đặt', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: p.textPrimary)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    children: InstallationActionType.values
                        .map((a) => ChoiceChip(
                              label: Text(a.label, style: const TextStyle(fontSize: 11.5)),
                              selected: _action == a,
                              onSelected: (_) => setState(() => _action = a),
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: BoxServiceType.values
                        .map((s) => ChoiceChip(
                              label: Text(s.label, style: const TextStyle(fontSize: 11.5)),
                              selected: _service == s,
                              onSelected: (_) => setState(() => _service = s),
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: _macCtrl, decoration: const InputDecoration(labelText: 'MAC Address', hintText: 'F2:24:F1:XX:XX:XX')),
                  const SizedBox(height: 8),
                  TextField(controller: _stvIdCtrl, decoration: const InputDecoration(labelText: 'ID STV')),
                  if (_service.needsTwoIds) ...[
                    const SizedBox(height: 8),
                    TextField(controller: _svcIdCtrl, decoration: InputDecoration(labelText: 'ID dịch vụ (${_service.label})')),
                  ],
                  const SizedBox(height: 8),
                  TextField(controller: _roomCtrl, decoration: const InputDecoration(labelText: 'Phòng / Khách')),
                  const SizedBox(height: 8),
                  TextField(controller: _addrCtrl, decoration: const InputDecoration(labelText: 'Địa chỉ')),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: _daysCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Số ngày hạn'))),
                      const SizedBox(width: 8),
                      Expanded(flex: 2, child: TextField(controller: _noteCtrl, decoration: const InputDecoration(labelText: 'Ghi chú'))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: FilledButton(
                      onPressed: _saveInstall,
                      style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                      child: const Text('Lưu bản lắp đặt', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      );

  Widget _buildList(CommalPalette p, AppStore store) {
    final now = DateTime.now();
    final filtered = store.installations.where((item) {
      final matchDate = switch (_dateFilter) {
        1 => item.installedAt.year == now.year && item.installedAt.month == now.month && item.installedAt.day == now.day,
        2 => now.difference(item.installedAt).inDays <= 7,
        3 => now.difference(item.installedAt).inDays <= 30,
        _ => true,
      };
      final q = _search.trim().toLowerCase();
      final matchQ = q.isEmpty ||
          item.macAddress.toLowerCase().contains(q) ||
          item.address.toLowerCase().contains(q) ||
          item.room.toLowerCase().contains(q) ||
          item.note.toLowerCase().contains(q);
      return matchDate && matchQ;
    }).toList();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Chỉ 1 hàng lọc ngày duy nhất (đã loại bỏ hàng trùng)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: ['Tất cả', 'Hôm nay', '7 ngày', '30 ngày'].asMap().entries.map((e) => Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(e.value, style: const TextStyle(fontSize: 11.5)),
                    selected: _dateFilter == e.key,
                    onSelected: (_) => setState(() => _dateFilter = e.key),
                  ),
                )).toList(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          onChanged: (v) => setState(() => _search = v),
          decoration: const InputDecoration(hintText: 'Tìm MAC, địa chỉ, phòng, ghi chú…', prefixIcon: Icon(Icons.search_rounded)),
        ),
        const SizedBox(height: 10),
        if (filtered.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Center(child: Text('Chưa có bản lắp đặt khớp bộ lọc.', style: TextStyle(color: p.textSecondary))),
          )
        else
          ...filtered.map((item) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => _openActionSheet(item),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(item.macAddress, style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, fontSize: 14, color: p.accent)),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: p.success.withOpacity(0.14), borderRadius: BorderRadius.circular(999)),
                                child: Text(item.actionType.label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: p.success)),
                              ),
                            ],
                          ),
                          if (item.address.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(item.address, style: TextStyle(fontSize: 12.5, color: p.textPrimary)),
                          ],
                          const SizedBox(height: 4),
                          Text(
                            [
                              item.service.label,
                              if (item.internationalId.isNotEmpty) 'ID STV: ${item.internationalId}',
                              if (item.remainingDays != null) 'Còn ${item.remainingDays} ngày',
                            ].join(' • '),
                            style: TextStyle(
                              fontSize: 11.5,
                              color: (item.remainingDays ?? 99) <= 3 ? p.danger : p.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )),
      ],
    );
  }

  Widget _buildWarehouse(CommalPalette p, AppStore store) {
    final items = store.warehouse.where((b) => _whFilter == null || b.status == _whFilter).toList();
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Kho Box', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: p.textPrimary)),
                          Text('Tự trừ kho khi lưu ca Lắp đặt mới', style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: p.success, foregroundColor: Colors.white),
                      onPressed: _openImportDialog,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Nhập kho'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _kpi(p, 'Tổng', store.warehouse.length, p.textPrimary),
                    _kpi(p, 'Trong kho', store.inStockCount, p.success),
                    _kpi(p, 'Mang đi', store.carriedCount, p.warning),
                    _kpi(p, 'Đã lắp', store.installedCount, p.accent),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: [
                    ChoiceChip(label: const Text('Tất cả', style: TextStyle(fontSize: 11)), selected: _whFilter == null, onSelected: (_) => setState(() => _whFilter = null)),
                    ...WarehouseStatus.values.map((s) => ChoiceChip(
                          label: Text(s.label, style: const TextStyle(fontSize: 11)),
                          selected: _whFilter == s,
                          onSelected: (_) => setState(() => _whFilter = s),
                        )),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        ...items.map((b) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: isPlaceholderMac(b.mac)
                                ? Text('Chưa gắn MAC', style: TextStyle(color: p.warning, fontWeight: FontWeight.bold))
                                : Text(b.mac, style: TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, color: p.textPrimary)),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(999)),
                            child: Text(b.status.label, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.bold, color: p.accent)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text('${b.model} • ${b.source}', style: TextStyle(fontSize: 11.5, color: p.textSecondary)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          if (b.status == WarehouseStatus.inStock) ...[
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => store.setWarehouseStatus(b.id, WarehouseStatus.carried),
                                child: const Text('Mang đi', style: TextStyle(fontSize: 11.5)),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: FilledButton(
                                onPressed: () {
                                  if (!isPlaceholderMac(b.mac)) _macCtrl.text = b.mac;
                                  setState(() => _subTab = 0);
                                },
                                child: const Text('Lắp box này', style: TextStyle(fontSize: 11.5)),
                              ),
                            ),
                          ] else
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => store.setWarehouseStatus(b.id, WarehouseStatus.inStock),
                                child: const Text('Trả về kho', style: TextStyle(fontSize: 11.5)),
                              ),
                            ),
                          IconButton(
                            onPressed: () => store.deleteWarehouseBox(b.id),
                            icon: Icon(Icons.delete_outline_rounded, color: p.textSecondary, size: 20),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            )),
      ],
    );
  }

  Widget _kpi(CommalPalette p, String label, int value, Color color) => Expanded(
        child: Column(
          children: [
            Text('$value', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: color)),
            Text(label, style: TextStyle(fontSize: 10.5, color: p.textSecondary)),
          ],
        ),
      );

  Widget _buildTeam(CommalPalette p, AppStore store) {
    final sync = context.watch<FirebaseSyncService>();
    final codeCtrl = TextEditingController();
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(sync.hasTeam ? 'Đang trong nhóm ${sync.teamCode}' : 'Chế độ cá nhân', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: p.textPrimary)),
                const SizedBox(height: 4),
                Text(
                  sync.hasTeam ? 'Dữ liệu đồng bộ theo nhóm teams/${sync.teamCode}.' : 'Dữ liệu tự động lưu riêng theo tài khoản của bạn.',
                  style: TextStyle(fontSize: 12.5, color: p.textSecondary),
                ),
                const SizedBox(height: 12),
                if (!sync.hasTeam) ...[
                  TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'Mã nhóm (6 số)')),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: () {
                        if (codeCtrl.text.trim().isNotEmpty) sync.joinTeam(codeCtrl.text.trim());
                      },
                      child: const Text('Tham gia nhóm'),
                    ),
                  ),
                ] else
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(onPressed: sync.leaveTeam, child: const Text('Rời nhóm (về chế độ cá nhân)')),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
