import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AdbBridgeService extends ChangeNotifier {
  static const _channel = MethodChannel('com.dts.commal_tools/adb');

  /// Lệnh tắt tiếng đọc chữ YouTube gốc từ bản Android Kotlin 2.29
  static const String muteYouTubeCmd =
      'pm disable --user 0 com.kingroot.kinguser/com.kingroot.common.utils.system.monitor.top.TopAppMonitorAccessibilityService '
      '&& settings delete secure enabled_accessibility_services '
      '&& settings put secure accessibility_enabled 0';

  String? connectedHost;
  String? deviceBanner;
  String? connectedMac;
  bool isBusy = false;
  double apkProgress = 0.0;
  final List<String> logs = [];
  final List<String> discoveredIps = [];
  final List<String> airDroidLogs = [];
  String airDroidStatus = '';

  bool get isConnected => connectedHost != null;

  void _appendLog(String line) {
    final now = DateTime.now();
    final t =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    logs.insert(0, '[$t] $line');
    if (logs.length > 300) logs.removeLast();
    notifyListeners();
  }

  void _appendAirDroidLog(String line) {
    final now = DateTime.now();
    final t =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    airDroidLogs.insert(0, '[$t] $line');
    if (airDroidLogs.length > 150) airDroidLogs.removeLast();
    notifyListeners();
  }

  Future<List<String>> scanLan({int port = 5555}) async {
    isBusy = true;
    notifyListeners();
    try {
      final res = await _channel.invokeMethod<List<dynamic>>('scanLan', {'port': port});
      discoveredIps
        ..clear()
        ..addAll((res ?? []).map((e) => e.toString()));
      _appendLog('Quét LAN xong: tìm thấy ${discoveredIps.length} thiết bị mở cổng $port');
    } catch (e) {
      _appendLog('Lỗi quét LAN: $e');
    } finally {
      isBusy = false;
      notifyListeners();
    }
    return discoveredIps;
  }

  Future<(bool, String)> connect(String host, int port) async {
    isBusy = true;
    notifyListeners();
    try {
      final banner = await _channel.invokeMethod<String>('connect', {'host': host.trim(), 'port': port});
      connectedHost = '${host.trim()}:$port';
      deviceBanner = banner ?? 'Android Box';
      connectedMac = null;
      _appendLog('Kết nối thành công: $connectedHost');
      // Tự đọc MAC ngay sau khi kết nối
      fetchMacAddress();
      return (true, 'Đã kết nối $connectedHost');
    } catch (e) {
      _appendLog('Lỗi kết nối: $e');
      return (false, 'Không kết nối được: $e');
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    try {
      await _channel.invokeMethod('disconnect');
    } catch (_) {}
    _appendLog('Đã ngắt kết nối $connectedHost');
    connectedHost = null;
    deviceBanner = null;
    connectedMac = null;
    notifyListeners();
  }

  Future<String> shell(String command) async {
    if (!isConnected) return 'Chưa kết nối ADB';
    _appendLog('> $command');
    try {
      final out = await _channel.invokeMethod<String>('shell', {'command': command});
      final clean = (out ?? '').trim();
      _appendLog(clean.isEmpty ? '(OK - không có output)' : clean);
      return clean;
    } catch (e) {
      final msg = 'Lỗi: $e';
      _appendLog(msg);
      return msg;
    }
  }

  Future<String?> fetchMacAddress() async {
    if (!isConnected) return null;
    final out = await shell('cat /sys/class/net/eth0/address 2>/dev/null || cat /sys/class/net/wlan0/address 2>/dev/null');
    final match = RegExp(r'([0-9A-Fa-f]{2}[:\-]){5}[0-9A-Fa-f]{2}').firstMatch(out);
    if (match != null) {
      connectedMac = match.group(0)!.toUpperCase().replaceAll('-', ':');
      notifyListeners();
      return connectedMac;
    }
    return null;
  }

  Future<String> muteYouTubeReading() async {
    if (!isConnected) return 'Vui lòng kết nối ADB trước';
    isBusy = true;
    notifyListeners();
    try {
      final out = await shell(muteYouTubeCmd);
      final msg = out.toLowerCase().contains('lỗi') ? out : 'Đã gửi lệnh tắt tiếng đọc chữ YouTube';
      _appendLog(msg);
      return msg;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<String> sendKeyEvent(int keyCode, String label) async {
    if (!isConnected) return 'Vui lòng kết nối ADB trước';
    _appendLog('Phím: $label (keyevent $keyCode)');
    return shell('input keyevent $keyCode');
  }

  Future<String> rebootBox() async {
    if (!isConnected) return 'Vui lòng kết nối ADB trước';
    _appendLog('Đang gửi lệnh khởi động lại Box...');
    final res = await shell('reboot');
    return res.toLowerCase().contains('lỗi') ? res : 'Đã gửi lệnh khởi động lại Box';
  }

  Future<String> syncTimeVietnam() async {
    if (!isConnected) return 'Vui lòng kết nối ADB trước';
    isBusy = true;
    notifyListeners();
    try {
      final out = await shell('setprop persist.sys.timezone Asia/Ho_Chi_Minh; settings put global auto_time 1; date');
      return 'Đã đặt múi giờ Asia/Ho_Chi_Minh\n$out';
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<String> cleanYourTv() async {
    if (!isConnected) return 'Vui lòng kết nối ADB trước';
    isBusy = true;
    notifyListeners();
    try {
      await shell('pm trim-caches 999G');
      await shell('am kill-all');
      final mem = await shell('free -m 2>/dev/null || cat /proc/meminfo | head -n 3');
      return 'Đã dọn cache & giải phóng RAM\n$mem';
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<List<String>> listInstalledPackages() async {
    if (!isConnected) return [];
    final out = await shell('pm list packages -3');
    final all = out.isEmpty ? await shell('pm list packages') : out;
    final pkgs = all
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.startsWith('package:'))
        .map((e) => e.substring('package:'.length).trim())
        .where((e) => e.isNotEmpty)
        .toList()
      ..sort();
    return pkgs;
  }

  Future<String> openApp(String pkg) => shell('monkey -p $pkg -c android.intent.category.LAUNCHER 1');
  Future<String> forceStopApp(String pkg) => shell('am force-stop $pkg');
  Future<String> clearAppData(String pkg) => shell('pm clear $pkg');
  Future<String> uninstallApp(String pkg) => shell('pm uninstall $pkg');

  Future<List<String>> listLaunchers() async {
    if (!isConnected) return [];
    final out = await shell('cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.HOME');
    final lines = out
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.contains('/'))
        .toList()
      ..sort();
    return lines;
  }

  Future<String> setDefaultLauncher(String component) => shell('cmd package set-home-activity $component');
  Future<String> openHomeSettings() => shell('am start -a android.settings.HOME_SETTINGS');

  Future<String> installApks(List<String> paths) async {
    if (!isConnected) return 'Vui lòng kết nối ADB trước';
    if (paths.isEmpty) return 'Chưa chọn file .apk';
    isBusy = true;
    apkProgress = 0.0;
    notifyListeners();
    var okCount = 0;
    try {
      for (var i = 0; i < paths.length; i++) {
        final p = paths[i];
        apkProgress = (i + 1) / paths.length;
        notifyListeners();
        _appendLog('Đang cài APK (${i + 1}/${paths.length}): $p');
        final res = await _channel.invokeMethod<String>('installApk', {'path': p});
        final msg = res ?? 'OK';
        _appendLog(msg);
        if (!msg.contains('✗') && !msg.toLowerCase().contains('fail')) okCount++;
      }
      return 'Đã xử lý ${paths.length} APK ($okCount thành công)';
    } catch (e) {
      _appendLog('Lỗi cài APK: $e');
      return 'Lỗi cài APK: $e';
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  Future<String> runAirDroidAutomation({String email = '', String password = ''}) async {
    if (!isConnected) return 'Vui lòng kết nối ADB trước';
    isBusy = true;
    airDroidLogs.clear();
    airDroidStatus = 'Đang bắt đầu cấu hình AirDroid (10 bước)...';
    _appendAirDroidLog(airDroidStatus);
    _appendLog('Bắt đầu tự động cấu hình AirDroid (10 bước)...');
    notifyListeners();
    try {
      final res = await _channel.invokeMethod<String>(
        'runAirDroid',
        {'email': email.trim(), 'password': password},
      );
      final msg = res ?? 'Hoàn tất AirDroid';
      airDroidStatus = msg;
      _appendAirDroidLog(msg);
      _appendLog(msg);
      return msg;
    } catch (e) {
      final msg = 'Lỗi AirDroid: $e';
      airDroidStatus = msg;
      _appendAirDroidLog(msg);
      _appendLog(msg);
      return msg;
    } finally {
      isBusy = false;
      notifyListeners();
    }
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }
}
