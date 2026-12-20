import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Cầu nối MethodChannel tới lõi native DirectADBClient / AirDroidAutomator / NetworkScanner
/// đặt trong `native_bridge/android/` và `native_bridge/ios/`.
class AdbBridgeService extends ChangeNotifier {
  static const _channel = MethodChannel('com.dts.commal_tools/adb');

  String? connectedHost;
  String? deviceBanner;
  bool isBusy = false;
  final List<String> logs = [];

  bool get isConnected => connectedHost != null;

  void _appendLog(String line) {
    final now = DateTime.now();
    final t = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';
    logs.insert(0, '[$t] $line');
    if (logs.length > 200) logs.removeLast();
    notifyListeners();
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
    } on MissingPluginException {
      _appendLog('Chưa gắn handler MethodChannel native cho ADB ($host:$port)');
      return (false, 'Chưa kích hoạt bridge native ADB (mã nguồn đã sẵn trong native_bridge/)');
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
    } on MissingPluginException {
      const msg = 'Cần gắn handler MethodChannel native (xem native_bridge/)';
      _appendLog(msg);
      return msg;
    } catch (e) {
      final msg = 'Lỗi: $e';
      _appendLog(msg);
      return msg;
    }
  }

  Future<String> runAirDroidAutomation() async {
    if (!isConnected) return 'Vui lòng kết nối ADB trước';
    _appendLog('Bắt đầu cấu hình AirDroid 10 bước...');
    try {
      final res = await _channel.invokeMethod<String>('runAirDroid');
      final msg = res ?? 'Hoàn tất AirDroid';
      _appendLog(msg);
      return msg;
    } on MissingPluginException {
      const msg = 'Chưa gắn handler AirDroid native (xem native_bridge/)';
      _appendLog(msg);
      return msg;
    } catch (e) {
      final msg = 'Lỗi AirDroid: $e';
      _appendLog(msg);
      return msg;
    }
  }

  void clearLogs() {
    logs.clear();
    notifyListeners();
  }
}
