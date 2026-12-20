import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AdbBridgeService extends ChangeNotifier {
  static const _channel = MethodChannel('com.dts.commal_tools/adb');

  String? connectedHost;
  String? deviceBanner;
  bool isBusy = false;
  double apkProgress = 0.0;
  final List<String> logs = [];
  final List<String> discoveredIps = [];

  bool get isConnected => connectedHost != null;

  void _appendLog(String line) {
    final now = DateTime.now();
    final t = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    logs.insert(0, '[$t] $line');
    if (logs.length > 250) logs.removeLast();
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
      _appendLog('Kết nối thành công: $connectedHost');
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
    notifyListeners();
    _appendLog('Bắt đầu tự động cấu hình AirDroid (10 bước)...');
    try {
      final res = await _channel.invokeMethod<String>(
        'runAirDroid',
        {'email': email.trim(), 'password': password},
      );
      final msg = res ?? 'Hoàn tất AirDroid';
      _appendLog(msg);
      return msg;
    } catch (e) {
      final msg = 'Lỗi AirDroid: $e';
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
