import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/commal_models.dart';

class AppStore extends ChangeNotifier {
  static const _instKey = 'commal_installations_v1';
  static const _whKey = 'commal_warehouse_v1';
  static const _hostsKey = 'commal_saved_hosts_v1';
  static const _darkKey = 'commal_dark_mode_v1';

  final List<BoxInstallation> installations = [];
  final List<WarehouseBox> warehouse = [];
  final List<String> savedHosts = [];
  bool isDarkMode = false;

  // GPS cache: gán 1 lần lúc mở app để chuyển tab không phải chờ
  String cachedAddress = '';
  double? cachedLat;
  double? cachedLon;

  int get inStockCount => warehouse.where((b) => b.status == WarehouseStatus.inStock).length;
  int get carriedCount => warehouse.where((b) => b.status == WarehouseStatus.carried).length;
  int get installedCount => warehouse.where((b) => b.status == WarehouseStatus.installed).length;

  Future<void> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    isDarkMode = prefs.getBool(_darkKey) ?? false;
    final rawInst = prefs.getString(_instKey);
    if (rawInst != null && rawInst.isNotEmpty) {
      final list = jsonDecode(rawInst) as List<dynamic>;
      installations
        ..clear()
        ..addAll(list.map((e) => BoxInstallation.fromJson(e as Map<String, dynamic>)));
    }
    final rawWh = prefs.getString(_whKey);
    if (rawWh != null && rawWh.isNotEmpty) {
      final list = jsonDecode(rawWh) as List<dynamic>;
      warehouse
        ..clear()
        ..addAll(list.map((e) => WarehouseBox.fromJson(e as Map<String, dynamic>)));
    }
    savedHosts
      ..clear()
      ..addAll(prefs.getStringList(_hostsKey) ?? const []);
    notifyListeners();
  }

  Future<void> toggleDarkMode() async {
    isDarkMode = !isDarkMode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_darkKey, isDarkMode);
    notifyListeners();
  }

  Future<void> addSavedHost(String hostPort) async {
    final clean = hostPort.trim();
    if (clean.isEmpty) return;
    savedHosts.remove(clean);
    savedHosts.insert(0, clean);
    if (savedHosts.length > 10) savedHosts.removeLast();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_hostsKey, savedHosts);
    notifyListeners();
  }

  Future<String> saveInstallation(BoxInstallation item) async {
    final norm = normalizeMac(item.macAddress);
    item.macAddress = norm;
    installations.insert(0, item);
    var msg = 'Đã lưu bản lắp đặt mới';
    if (item.actionType == InstallationActionType.newInstall) {
      final deducted = await markInstalledIfInWarehouse(
        norm,
        locationNote: [item.room, item.address].where((e) => e.trim().isNotEmpty).join(' - '),
      );
      if (deducted) msg = 'Đã lưu ca & tự trừ 1 box khỏi kho!';
    } else if (item.actionType == InstallationActionType.retrieve) {
      if (await recallToStock(norm)) msg = 'Đã thu hồi $norm về lại kho!';
    }
    await _persistInstallations();
    return msg;
  }

  Future<void> updateInstallation(BoxInstallation updated) async {
    final idx = installations.indexWhere((e) => e.id == updated.id);
    if (idx >= 0) {
      installations[idx] = updated;
      await _persistInstallations();
    }
  }

  Future<void> deleteInstallation(String id) async {
    installations.removeWhere((e) => e.id == id);
    await _persistInstallations();
  }

  Future<(bool, String)> importByMac(String rawMac, {String model = 'TX3 Mini 2/16', String source = 'Lô mới', String note = ''}) async {
    final mac = normalizeMac(rawMac);
    if (mac.length < 11) return (false, 'Địa chỉ MAC chưa hợp lệ');
    if (warehouse.any((b) => !isPlaceholderMac(b.mac) && normalizeMac(b.mac) == mac)) {
      return (false, 'MAC $mac đã có trong kho');
    }
    warehouse.insert(
      0,
      WarehouseBox(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        mac: mac,
        model: model.trim().isEmpty ? 'TX3 Mini 2/16' : model.trim(),
        source: source.trim().isEmpty ? 'Lô mới' : source.trim(),
        note: note.trim(),
      ),
    );
    await _persistWarehouse();
    return (true, 'Đã nhập kho (+1): $mac');
  }

  Future<(bool, String)> importBulkWithoutMac(int quantity, {String model = 'TX3 Mini 2/16', String source = 'Nhập lô', String note = ''}) async {
    if (quantity < 1) return (false, 'Số lượng phải lớn hơn 0');
    final qty = quantity.clamp(1, 200);
    final now = DateTime.now();
    final tag = '${now.day.toString().padLeft(2, '0')}${now.month.toString().padLeft(2, '0')}-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    for (var i = 1; i <= qty; i++) {
      warehouse.insert(
        0,
        WarehouseBox(
          id: '${now.microsecondsSinceEpoch}_$i',
          mac: 'CHUA-MAC-$tag-${i.toString().padLeft(2, '0')}',
          model: model.trim().isEmpty ? 'TX3 Mini 2/16' : model.trim(),
          source: source.trim().isEmpty ? 'Nhập lô' : source.trim(),
          note: note.trim(),
          importedAt: now,
        ),
      );
    }
    await _persistWarehouse();
    return (true, 'Đã nhập lô (+$qty box)');
  }

  Future<(bool, String)> assignMac(String id, String rawMac) async {
    final mac = normalizeMac(rawMac);
    if (mac.length < 11) return (false, 'Địa chỉ MAC chưa hợp lệ');
    if (warehouse.any((b) => b.id != id && !isPlaceholderMac(b.mac) && normalizeMac(b.mac) == mac)) {
      return (false, 'MAC $mac đã có trong kho');
    }
    final idx = warehouse.indexWhere((b) => b.id == id);
    if (idx < 0) return (false, 'Không tìm thấy box');
    warehouse[idx].mac = mac;
    await _persistWarehouse();
    return (true, 'Đã gắn MAC: $mac');
  }

  Future<void> setWarehouseStatus(String id, WarehouseStatus status) async {
    final idx = warehouse.indexWhere((b) => b.id == id);
    if (idx >= 0) {
      warehouse[idx].status = status;
      await _persistWarehouse();
    }
  }

  Future<void> deleteWarehouseBox(String id) async {
    warehouse.removeWhere((b) => b.id == id);
    await _persistWarehouse();
  }

  /// Tự động trừ kho: khớp MAC tuyệt đối, sau đó khớp OCR lookalike duy nhất (8<->B, 0<->O...).
  Future<bool> markInstalledIfInWarehouse(String rawMac, {String locationNote = ''}) async {
    final norm = normalizeMac(rawMac);
    var idx = warehouse.indexWhere(
      (b) =>
          (b.status == WarehouseStatus.inStock || b.status == WarehouseStatus.carried) &&
          !isPlaceholderMac(b.mac) &&
          normalizeMac(b.mac) == norm,
    );
    if (idx < 0) {
      final canon = canonicalOcrMac(norm);
      if (canon.length == 12) {
        final hits = <int>[];
        for (var i = 0; i < warehouse.length; i++) {
          final b = warehouse[i];
          if ((b.status == WarehouseStatus.inStock || b.status == WarehouseStatus.carried) &&
              !isPlaceholderMac(b.mac) &&
              canonicalOcrMac(b.mac) == canon) {
            hits.add(i);
          }
        }
        if (hits.length == 1) idx = hits.first;
      }
    }
    if (idx >= 0) {
      warehouse[idx].status = WarehouseStatus.installed;
      if (locationNote.trim().isNotEmpty) warehouse[idx].note = locationNote.trim();
      await _persistWarehouse();
      return true;
    }
    return false;
  }

  Future<bool> recallToStock(String rawMac) async {
    final norm = normalizeMac(rawMac);
    final idx = warehouse.indexWhere((b) => !isPlaceholderMac(b.mac) && normalizeMac(b.mac) == norm);
    if (idx >= 0) {
      warehouse[idx].status = WarehouseStatus.inStock;
      warehouse[idx].note = 'Thu hồi về kho';
      await _persistWarehouse();
      return true;
    }
    return false;
  }

  Future<void> _persistInstallations() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_instKey, jsonEncode(installations.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<void> _persistWarehouse() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_whKey, jsonEncode(warehouse.map((e) => e.toJson()).toList()));
    notifyListeners();
  }

  Future<(int, int)> importBackupJson(String rawJson) async {
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final instList = (decoded['installations'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(BoxInstallation.fromJson)
        .toList();
    final whList = (decoded['warehouse'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(WarehouseBox.fromJson)
        .toList();
    if (instList.isNotEmpty) {
      installations
        ..clear()
        ..addAll(instList);
      await _persistInstallations();
    }
    if (whList.isNotEmpty) {
      warehouse
        ..clear()
        ..addAll(whList);
      await _persistWarehouse();
    }
    notifyListeners();
    return (instList.length, whList.length);
  }
}
