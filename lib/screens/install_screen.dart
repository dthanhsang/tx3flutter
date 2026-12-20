import 'dart:io';
import 'live_mac_scanner_screen.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/commal_models.dart';
import '../services/app_store.dart';
import '../services/firebase_sync_service.dart';
import '../services/location_service.dart';
import '../services/mac_ocr_service.dart';
import '../theme/commal_theme.dart';

class InstallScreen extends StatefulWidget {
  const InstallScreen({super.key});

  @override
  State<InstallScreen> createState() => _InstallScreenState();
}

class _InstallScreenState extends State<InstallScreen> {
  int _subTab = 0; // 0: Lắp mới, 1: Danh sách, 2: Kho, 3: Nhóm
  int _dateFilter = 0; // 0: Tất cả, 1: Hôm nay, 2: 7 ngày, 3: 30 ngày
  int _serviceFilter = -1; // -1: Tất cả, 0..3: service, 4: Đã thu hồi
  String _search = '';
  WarehouseStatus? _whFilter;
  bool _gpsLoading = false;
  bool _ocrLoading = false;
  final List<String> _draftPhotos = [];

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
    } else if (store.cachedLat == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refreshGps(silent: true));
    }
  }

  Future<void> _refreshGps({bool silent = false}) async {
    if (_gpsLoading) return;
    setState(() => _gpsLoading = true);
    final res = await LocationService.fetchCurrentLocation();
    if (!mounted) return;
    setState(() => _gpsLoading = false);
    if (res != null) {
      final store = context.read<AppStore>();
      store.cachedLat = res.latitude;
      store.cachedLon = res.longitude;
      if (res.address.isNotEmpty) {
        store.cachedAddress = res.address;
        _addrCtrl.text = res.address;
      }
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.address.isNotEmpty ? 'Đã cập nhật GPS' : 'Đã lấy toạ độ GPS')),
        );
      }
    } else if (!silent) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Không lấy được GPS')));
    }
  }

  Future<void> _ocrMacInto(TextEditingController ctrl, ImageSource src) async {
    if (src == ImageSource.camera) {
      final mac = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => const LiveMacScannerScreen()),
      );
      if (mac != null && mac.isNotEmpty && mounted) {
        ctrl.text = mac;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã nhận diện MAC: $mac')));
      }
      return;
    }
    setState(() => _ocrLoading = true);
    final (path, mac) = await MacOcrService.pickAndExtractMac(source: src);
    if (!mounted) return;
    setState(() => _ocrLoading = false);
    if (mac != null) {
      ctrl.text = mac;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã nhận diện MAC: $mac')));
    } else if (path != null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Không tìm thấy MAC trong ảnh')));
    }
  }

  Future<void> _attachDraftPhoto(ImageSource src) async {
    final p = await MacOcrService.pickPhotoPath(source: src);
    if (p != null && mounted) {
      setState(() => _draftPhotos.add(p));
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
      photoPaths: List<String>.from(_draftPhotos),
    );
    final msg = await store.saveInstallation(item);
    await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
    if (!mounted) return;
    _macCtrl.clear();
    _stvIdCtrl.clear();
    _svcIdCtrl.clear();
    _roomCtrl.clear();
    _noteCtrl.clear();
    setState(() => _draftPhotos.clear());
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  void _openPhotoViewer(String path) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: Stack(
          children: [
            InteractiveViewer(child: Center(child: Image.file(File(path)))),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filled(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close)),
            ),
          ],
        ),
      ),
    );
  }

  void _openEditDialog(BoxInstallation item) {
    final macC = TextEditingController(text: item.macAddress);
    final stvC = TextEditingController(text: item.internationalId);
    final svcC = TextEditingController(text: item.serviceId);
    final roomC = TextEditingController(text: item.room);
    final addrC = TextEditingController(text: item.address);
    final noteC = TextEditingController(text: item.note);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sửa thông tin lắp đặt', style: TextStyle(fontWeight: FontWeight.bold)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: macC, decoration: const InputDecoration(labelText: 'MAC Address')),
              const SizedBox(height: 8),
              TextField(controller: stvC, decoration: const InputDecoration(labelText: 'ID STV')),
              if (item.service.needsTwoIds) ...[
                const SizedBox(height: 8),
                TextField(controller: svcC, decoration: InputDecoration(labelText: 'ID dịch vụ (${item.service.label})')),
              ],
              const SizedBox(height: 8),
              TextField(controller: roomC, decoration: const InputDecoration(labelText: 'Phòng / Khách')),
              const SizedBox(height: 8),
              TextField(controller: addrC, decoration: const InputDecoration(labelText: 'Địa chỉ')),
              const SizedBox(height: 8),
              TextField(controller: noteC, decoration: const InputDecoration(labelText: 'Ghi chú')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          FilledButton(
            onPressed: () async {
              final store = context.read<AppStore>();
              final sync = context.read<FirebaseSyncService>();
              item
                ..macAddress = normalizeMac(macC.text)
                ..internationalId = stvC.text.trim()
                ..serviceId = svcC.text.trim()
                ..room = roomC.text.trim()
                ..address = addrC.text.trim()
                ..note = noteC.text.trim();
              await store.updateInstallation(item);
              await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Lưu'),
          ),
        ],
      ),
    );
  }

  void _openSwitchServiceDialog(BoxInstallation item, BoxServiceType newSvc) {
    final stvC = TextEditingController(text: item.internationalId);
    final svcC = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Đổi sang ${newSvc.label}', style: const TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: stvC, decoration: const InputDecoration(labelText: 'ID STV')),
            if (newSvc.needsTwoIds) ...[
              const SizedBox(height: 8),
              TextField(controller: svcC, decoration: InputDecoration(labelText: 'ID ${newSvc.label} mới')),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          FilledButton(
            onPressed: () async {
              if (newSvc.needsTwoIds && svcC.text.trim().isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Vui lòng nhập ID ${newSvc.label} mới')));
                return;
              }
              final store = context.read<AppStore>();
              final sync = context.read<FirebaseSyncService>();
              item
                ..service = newSvc
                ..actionType = InstallationActionType.switchService
                ..internationalId = stvC.text.trim()
                ..serviceId = newSvc.needsTwoIds ? svcC.text.trim() : '';
              await store.updateInstallation(item);
              await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Xác nhận đổi'),
          ),
        ],
      ),
    );
  }

  void _openRenewDialog(BoxInstallation item) {
    final daysC = TextEditingController(text: '30');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gia hạn dịch vụ', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: daysC, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Số ngày cộng thêm')),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: [30, 90, 180, 365]
                  .map((d) => ActionChip(label: Text('+$d ngày'), onPressed: () => daysC.text = '$d'))
                  .toList(),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          FilledButton(
            onPressed: () async {
              final add = (int.tryParse(daysC.text.trim()) ?? 30).clamp(1, 3650);
              final base = (item.expiryAt != null && item.expiryAt!.isAfter(DateTime.now())) ? item.expiryAt! : DateTime.now();
              final store = context.read<AppStore>();
              final sync = context.read<FirebaseSyncService>();
              item
                ..expiryDays = (item.expiryDays ?? 0) + add
                ..expiryAt = base.add(Duration(days: add));
              await store.updateInstallation(item);
              await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
              if (ctx.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Đã gia hạn thêm $add ngày')));
              }
            },
            child: const Text('Gia hạn'),
          ),
        ],
      ),
    );
  }

  void _openAssignMacDialog(WarehouseBox box) {
    final macC = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Gắn MAC cho box', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: macC, decoration: const InputDecoration(labelText: 'MAC Address', hintText: 'F2:24:F1:XX:XX:XX')),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _compactBtn(Icons.camera_alt_outlined, 'Chụp OCR', () => _ocrMacInto(macC, ImageSource.camera))),
                const SizedBox(width: 6),
                Expanded(child: _compactBtn(Icons.photo_library_outlined, 'Chọn ảnh', () => _ocrMacInto(macC, ImageSource.gallery))),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          FilledButton(
            onPressed: () async {
              final store = context.read<AppStore>();
              final sync = context.read<FirebaseSyncService>();
              final (ok, msg) = await store.assignMac(box.id, macC.text);
              if (ok) await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
              if (ctx.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
              }
            },
            child: const Text('Lưu MAC'),
          ),
        ],
      ),
    );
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
                      Expanded(child: _compactBtn(Icons.camera_alt_outlined, 'Chụp', () => _ocrMacInto(macCtrl, ImageSource.camera))),
                      const SizedBox(width: 6),
                      Expanded(child: _compactBtn(Icons.photo_library_outlined, 'Ảnh', () => _ocrMacInto(macCtrl, ImageSource.gallery))),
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
                if (res.$1) await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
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
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 9),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15),
            const SizedBox(width: 4),
            Text(label, maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 12)),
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
        child: SingleChildScrollView(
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
              if (item.photoPaths.isNotEmpty) ...[
                const SizedBox(height: 10),
                SizedBox(
                  height: 70,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: item.photoPaths.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) => GestureDetector(
                      onTap: () => _openPhotoViewer(item.photoPaths[i]),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(File(item.photoPaths[i]), width: 70, height: 70, fit: BoxFit.cover),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              _sheetRow(p, Icons.info_outline_rounded, 'Chi tiết Box', p.accent, () {
                Navigator.pop(ctx);
                showDialog(
                  context: context,
                  builder: (d) => AlertDialog(
                    title: Text('Chi tiết Box • ${item.macAddress}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                    content: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('Dịch vụ: ${item.service.label}'),
                          Text('Loại thao tác: ${item.actionType.label}'),
                          Text('Ngày giờ: ${item.installedAt.toLocal()}'),
                          if (item.internationalId.isNotEmpty) Text('ID Quốc tế: ${item.internationalId}'),
                          if (item.serviceId.isNotEmpty) Text('ID dịch vụ: ${item.serviceId}'),
                          if (item.room.isNotEmpty) Text('Phòng: ${item.room}'),
                          if (item.address.isNotEmpty) Text('Địa chỉ: ${item.address}'),
                          if (item.expiryDays != null) Text('Thời hạn: ${item.expiryDays} ngày'),
                          if (item.expiryAt != null) Text('Hết hạn: ${item.expiryAt!.toLocal()}'),
                          if (item.note.isNotEmpty) Text('Ghi chú: ${item.note}'),
                          if (item.hasLocation) Text('GPS: ${item.latitude}, ${item.longitude}'),
                        ],
                      ),
                    ),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(d), child: const Text('Đóng')),
                    ],
                  ),
                );
              }),
              const SizedBox(height: 8),
              _sheetRow(p, Icons.edit_outlined, 'Sửa thông tin', p.accent, () {
                Navigator.pop(ctx);
                _openEditDialog(item);
              }),
              const SizedBox(height: 8),
              _sheetRow(p, Icons.copy_rounded, 'Copy tin nhắn', p.accent, () {
                Clipboard.setData(ClipboardData(text: item.buildCopyMessage()));
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Đã copy tin nhắn')));
              }),
              const SizedBox(height: 8),
              _sheetRow(p, Icons.refresh_rounded, 'Gia hạn dịch vụ', p.success, () {
                Navigator.pop(ctx);
                _openRenewDialog(item);
              }),
              if (!isRetrieved) ...[
                const SizedBox(height: 8),
                ...BoxServiceType.values.where((s) => s != item.service).map((newSvc) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _sheetRow(p, Icons.swap_horiz_rounded, 'Đổi sang ${newSvc.label}', p.accent, () {
                        Navigator.pop(ctx);
                        _openSwitchServiceDialog(item, newSvc);
                      }),
                    )),
                _sheetRow(p, Icons.inventory_2_outlined, 'Thu hồi box về kho', p.warning, () async {
                  final store = context.read<AppStore>();
                  final sync = context.read<FirebaseSyncService>();
                  item.actionType = InstallationActionType.retrieve;
                  await store.updateInstallation(item);
                  await store.recallToStock(item.macAddress);
                  await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
                  if (ctx.mounted) Navigator.pop(ctx);
                }),
              ],
              if (item.hasLocation) ...[
                const SizedBox(height: 8),
                _sheetRow(p, Icons.map_outlined, 'Mở vị trí trên Google Maps', p.success, () {
                  launchUrl(Uri.parse('https://maps.google.com/?q=${item.latitude},${item.longitude}'), mode: LaunchMode.externalApplication);
                  Navigator.pop(ctx);
                }),
              ],
              const SizedBox(height: 8),
              _sheetRow(p, Icons.delete_outline_rounded, 'Xoá bản lắp đặt', p.danger, () async {
                final store = context.read<AppStore>();
                final sync = context.read<FirebaseSyncService>();
                await store.deleteInstallation(item.id);
                await sync.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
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
          decoration: BoxDecoration(color: p.cardElevated, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.border)),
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
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Thông tin lắp đặt', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: p.textPrimary)),
                      TextButton.icon(
                        onPressed: _gpsLoading ? null : () => _refreshGps(silent: false),
                        icon: _gpsLoading
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.my_location_rounded, size: 16),
                        label: const Text('GPS', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    children: InstallationActionType.values
                        .map((a) => ChoiceChip(label: Text(a.label, style: const TextStyle(fontSize: 11.5)), selected: _action == a, onSelected: (_) => setState(() => _action = a)))
                        .toList(),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: BoxServiceType.values
                        .map((s) => ChoiceChip(label: Text(s.label, style: const TextStyle(fontSize: 11.5)), selected: _service == s, onSelected: (_) => setState(() => _service = s)))
                        .toList(),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: _macCtrl, decoration: const InputDecoration(labelText: 'MAC Address', hintText: 'F2:24:F1:XX:XX:XX')),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(child: _compactBtn(Icons.camera_alt_outlined, 'Chụp OCR', () => _ocrMacInto(_macCtrl, ImageSource.camera))),
                      const SizedBox(width: 6),
                      Expanded(child: _compactBtn(Icons.photo_library_outlined, 'Chọn ảnh OCR', () => _ocrMacInto(_macCtrl, ImageSource.gallery))),
                    ],
                  ),
                  if (_ocrLoading) ...[
                    const SizedBox(height: 6),
                    Text('Đang đọc mã MAC từ ảnh…', style: TextStyle(fontSize: 11.5, color: p.accent)),
                  ],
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
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: _compactBtn(Icons.add_a_photo_outlined, 'Chụp đính kèm', () => _attachDraftPhoto(ImageSource.camera))),
                      const SizedBox(width: 6),
                      Expanded(child: _compactBtn(Icons.photo_outlined, 'Thêm ảnh', () => _attachDraftPhoto(ImageSource.gallery))),
                    ],
                  ),
                  if (_draftPhotos.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 64,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _draftPhotos.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, i) => Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.file(File(_draftPhotos[i]), width: 64, height: 64, fit: BoxFit.cover),
                            ),
                            Positioned(
                              top: 2,
                              right: 2,
                              child: GestureDetector(
                                onTap: () => setState(() => _draftPhotos.removeAt(i)),
                                child: const CircleAvatar(radius: 10, backgroundColor: Colors.black54, child: Icon(Icons.close, size: 12, color: Colors.white)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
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
    final q = _search.trim().toLowerCase();
    final filtered = store.installations.where((item) {
      final matchDate = switch (_dateFilter) {
        1 => item.installedAt.year == now.year && item.installedAt.month == now.month && item.installedAt.day == now.day,
        2 => now.difference(item.installedAt).inDays <= 7,
        3 => now.difference(item.installedAt).inDays <= 30,
        _ => true,
      };
      final matchSvc = switch (_serviceFilter) {
        4 => item.actionType == InstallationActionType.retrieve,
        0 || 1 || 2 || 3 => item.actionType != InstallationActionType.retrieve && item.service == BoxServiceType.values[_serviceFilter],
        _ => true,
      };
      final matchQ = q.isEmpty ||
          item.macAddress.toLowerCase().contains(q) ||
          item.address.toLowerCase().contains(q) ||
          item.room.toLowerCase().contains(q) ||
          item.note.toLowerCase().contains(q);
      return matchDate && matchSvc && matchQ;
    }).toList();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: ['Tất cả', 'Hôm nay', '7 ngày', '30 ngày']
                .asMap()
                .entries
                .map((e) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(label: Text(e.value, style: const TextStyle(fontSize: 11.5)), selected: _dateFilter == e.key, onSelected: (_) => setState(() => _dateFilter = e.key)),
                    ))
                .toList(),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          onChanged: (v) => setState(() => _search = v),
          decoration: const InputDecoration(hintText: 'Tìm MAC, địa chỉ, phòng, ghi chú…', prefixIcon: Icon(Icons.search_rounded)),
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(label: const Text('Tất cả', style: TextStyle(fontSize: 11)), selected: _serviceFilter == -1, onSelected: (_) => setState(() => _serviceFilter = -1)),
              ),
              ...BoxServiceType.values.asMap().entries.map((e) {
                final cnt = store.installations.where((i) => i.actionType != InstallationActionType.retrieve && i.service == e.value).length;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(label: Text('${e.value.label} ($cnt)', style: const TextStyle(fontSize: 11)), selected: _serviceFilter == e.key, onSelected: (_) => setState(() => _serviceFilter = e.key)),
                );
              }),
              ChoiceChip(
                label: Text('Thu hồi (${store.installations.where((i) => i.actionType == InstallationActionType.retrieve).length})', style: const TextStyle(fontSize: 11)),
                selected: _serviceFilter == 4,
                onSelected: (_) => setState(() => _serviceFilter = 4),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        if (filtered.isEmpty)
          Padding(padding: const EdgeInsets.all(24), child: Center(child: Text('Chưa có bản lắp đặt khớp bộ lọc.', style: TextStyle(color: p.textSecondary))))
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
                              if (item.photoPaths.isNotEmpty) '${item.photoPaths.length} ảnh',
                              if (item.remainingDays != null) 'Còn ${item.remainingDays} ngày',
                            ].join(' • '),
                            style: TextStyle(fontSize: 11.5, color: (item.remainingDays ?? 99) <= 3 ? p.danger : p.textSecondary),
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
                    ...WarehouseStatus.values.map((s) => ChoiceChip(label: Text(s.label, style: const TextStyle(fontSize: 11)), selected: _whFilter == s, onSelected: (_) => setState(() => _whFilter = s))),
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
                                ? Row(
                                    children: [
                                      Text('Chưa gắn MAC', style: TextStyle(color: p.warning, fontWeight: FontWeight.bold)),
                                      const SizedBox(width: 8),
                                      GestureDetector(
                                        onTap: () => _openAssignMacDialog(b),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(color: p.accentSoft, borderRadius: BorderRadius.circular(6)),
                                          child: Text('Gắn MAC', style: TextStyle(color: p.accent, fontSize: 11, fontWeight: FontWeight.bold)),
                                        ),
                                      ),
                                    ],
                                  )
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
                            Expanded(child: OutlinedButton(onPressed: () => store.setWarehouseStatus(b.id, WarehouseStatus.carried), child: const Text('Mang đi', style: TextStyle(fontSize: 11.5)))),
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
                            Expanded(child: OutlinedButton(onPressed: () => store.setWarehouseStatus(b.id, WarehouseStatus.inStock), child: const Text('Trả về kho', style: TextStyle(fontSize: 11.5)))),
                          IconButton(onPressed: () => store.deleteWarehouseBox(b.id), icon: Icon(Icons.delete_outline_rounded, color: p.textSecondary, size: 20)),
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
                  SizedBox(width: double.infinity, child: OutlinedButton(onPressed: sync.leaveTeam, child: const Text('Rời nhóm (về chế độ cá nhân)'))),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
