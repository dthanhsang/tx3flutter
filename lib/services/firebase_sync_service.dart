import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/commal_models.dart';

/// Auth REST API + Đồng bộ Firestore REST API cho cả Cá nhân (`users/<emailKey>`) lẫn Nhóm (`teams/<code>`).
class FirebaseSyncService extends ChangeNotifier {
  static const projectId = 'dts-1f1a8';
  static const apiKey = 'AIzaSyA2DJDjJaYBNc1FOTZjjUD9Y__V-juIFnc';

  DtsAccount? currentUser;
  String teamCode = '';
  String teamName = '';
  String lastSyncText = 'Sẵn sàng đồng bộ';
  bool isSyncing = false;

  bool get isLoggedIn => currentUser != null;
  bool get hasTeam => teamCode.trim().isNotEmpty;

  String get emailKey {
    final email = (currentUser?.email ?? '').trim().toLowerCase();
    return email.replaceAll(RegExp(r'[^a-z0-9]'), '_');
  }

  Future<void> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final email = prefs.getString('auth_email');
    final name = prefs.getString('auth_name');
    final token = prefs.getString('auth_token') ?? '';
    teamCode = prefs.getString('team_code') ?? '';
    teamName = prefs.getString('team_name') ?? '';
    if (email != null && email.isNotEmpty) {
      currentUser = DtsAccount(name: name ?? email.split('@').first, email: email, idToken: token);
    }
    notifyListeners();
  }

  Future<(bool, Map<String, dynamic>, String)> _postIdentity(String endpoint, Map<String, dynamic> body) async {
    try {
      final resp = await http.post(
        Uri.parse('https://identitytoolkit.googleapis.com/v1/$endpoint?key=$apiKey'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );
      final json = (jsonDecode(resp.body) as Map<String, dynamic>?) ?? {};
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return (true, json, '');
      }
      final err = ((json['error'] as Map<String, dynamic>?)?['message'] as String?) ?? 'ERROR';
      return (false, json, _mapError(err));
    } catch (e) {
      return (false, <String, dynamic>{}, 'Lỗi kết nối mạng: $e');
    }
  }

  String _mapError(String code) {
    if (code.contains('EMAIL_EXISTS')) return 'Email này đã được đăng ký';
    if (code.contains('INVALID_EMAIL')) return 'Email chưa đúng định dạng';
    if (code.contains('WEAK_PASSWORD')) return 'Mật khẩu cần tối thiểu 6 ký tự';
    if (code.contains('INVALID_PASSWORD') ||
        code.contains('EMAIL_NOT_FOUND') ||
        code.contains('INVALID_LOGIN_CREDENTIALS')) {
      return 'Email hoặc mật khẩu không đúng';
    }
    if (code.contains('TOO_MANY_ATTEMPTS')) return 'Thử quá nhiều lần, vui lòng đợi vài phút';
    return 'Không thể thực hiện ($code)';
  }

  Future<(bool, String)> login(String email, String password) async {
    final clean = email.trim().toLowerCase();
    final (ok, data, err) = await _postIdentity('accounts:signInWithPassword', {
      'email': clean,
      'password': password,
      'returnSecureToken': true,
    });
    if (!ok) return (false, err);
    final name = (data['displayName'] as String?)?.trim().isNotEmpty == true
        ? (data['displayName'] as String).trim()
        : clean.split('@').first;
    final token = data['idToken'] as String? ?? '';
    await _saveUser(DtsAccount(name: name, email: clean, idToken: token));
    return (true, 'Đăng nhập thành công');
  }

  Future<(bool, String)> register(String name, String email, String password) async {
    final clean = email.trim().toLowerCase();
    if (password.length < 6) return (false, 'Mật khẩu cần tối thiểu 6 ký tự');
    final (ok, data, err) = await _postIdentity('accounts:signUp', {
      'email': clean,
      'password': password,
      'returnSecureToken': true,
    });
    if (!ok) return (false, err);
    final token = data['idToken'] as String? ?? '';
    final cleanName = name.trim().isEmpty ? clean.split('@').first : name.trim();
    if (token.isNotEmpty) {
      await _postIdentity('accounts:update', {'idToken': token, 'displayName': cleanName});
    }
    await _saveUser(DtsAccount(name: cleanName, email: clean, idToken: token));
    return (true, 'Đăng ký thành công');
  }


  Future<(bool, String)> signInWithGoogleIdToken(String idToken) async {
    if (idToken.trim().isEmpty) return (false, 'Không lấy được mã xác thực Google');
    final (ok, data, err) = await _postIdentity('accounts:signInWithIdp', {
      'postBody': 'id_token=$idToken&providerId=google.com',
      'requestUri': 'http://localhost',
      'returnIdpCredential': true,
      'returnSecureToken': true,
    });
    if (!ok) return (false, err);
    final email = ((data['email'] as String?) ?? '').trim().toLowerCase();
    final name = ((data['displayName'] as String?) ?? (data['fullName'] as String?) ?? email.split('@').first).trim();
    final token = (data['idToken'] as String?) ?? '';
    await _saveUser(DtsAccount(name: name, email: email, idToken: token));
    return (true, 'Đăng nhập Google thành công');
  }

  Future<(bool, String)> changePassword(String oldPassword, String newPassword) async {
    final email = currentUser?.email ?? '';
    if (email.isEmpty) return (false, 'Chưa đăng nhập');
    if (newPassword.length < 6) return (false, 'Mật khẩu mới tối thiểu 6 ký tự');
    if (oldPassword == newPassword) return (false, 'Mật khẩu mới phải khác mật khẩu cũ');
    final (ok, data, err) = await _postIdentity('accounts:signInWithPassword', {
      'email': email,
      'password': oldPassword,
      'returnSecureToken': true,
    });
    if (!ok) return (false, err.contains('không đúng') ? 'Mật khẩu hiện tại không đúng' : err);
    final freshToken = data['idToken'] as String? ?? '';
    final (uOk, uData, uErr) = await _postIdentity('accounts:update', {
      'idToken': freshToken,
      'password': newPassword,
      'returnSecureToken': true,
    });
    if (!uOk) return (false, uErr);
    final newToken = uData['idToken'] as String? ?? freshToken;
    await _saveUser(DtsAccount(name: currentUser!.name, email: email, idToken: newToken));
    return (true, 'Đổi mật khẩu thành công');
  }

  Future<(bool, String)> sendPasswordResetEmail(String email) async {
    final clean = email.trim().toLowerCase();
    final (ok, _, err) = await _postIdentity('accounts:sendOobCode', {
      'requestType': 'PASSWORD_RESET',
      'email': clean,
    });
    if (!ok) return (false, err);
    return (true, 'Đã gửi email khôi phục mật khẩu tới $clean');
  }

  Future<void> joinTeam(String code, {String name = ''}) async {
    teamCode = code.trim();
    teamName = name.trim().isEmpty ? 'Nhóm $teamCode' : name.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('team_code', teamCode);
    await prefs.setString('team_name', teamName);
    lastSyncText = 'Đã tham gia nhóm $teamCode';
    notifyListeners();
  }

  Future<void> leaveTeam() async {
    teamCode = '';
    teamName = '';
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('team_code');
    await prefs.remove('team_name');
    lastSyncText = 'Đang dùng chế độ cá nhân';
    notifyListeners();
  }

  Future<(bool, String)> pushSnapshot({
    required List<BoxInstallation> installations,
    required List<WarehouseBox> warehouse,
  }) async {
    if (!isLoggedIn) return (false, 'Chưa đăng nhập');
    isSyncing = true;
    notifyListeners();
    try {
      final path = hasTeam ? 'teams/$teamCode' : 'users/$emailKey';
      final url = 'https://firestore.googleapis.com/v1/projects/$projectId/databases/(default)/documents/$path';
      final body = {
        'fields': {
          'loaiDuLieu': {'stringValue': hasTeam ? 'team' : 'ca_nhan'},
          'emailKey': {'stringValue': emailKey},
          'updatedAt': {'stringValue': DateTime.now().toIso8601String()},
          'nguoiCapNhat': {'stringValue': currentUser?.name ?? ''},
          'soBoxDangChay': {'integerValue': '${installations.where((e) => e.actionType != InstallationActionType.retrieve).length}'},
          'soBoxTrongKho': {'integerValue': '${warehouse.where((e) => e.status == WarehouseStatus.inStock).length}'},
          'installationsJson': {'stringValue': jsonEncode(installations.map((e) => e.toJson()).toList())},
          'warehouseJson': {'stringValue': jsonEncode(warehouse.map((e) => e.toJson()).toList())},
        }
      };
      final headers = <String, String>{'Content-Type': 'application/json'};
      if ((currentUser?.idToken ?? '').isNotEmpty) {
        headers['Authorization'] = 'Bearer ${currentUser!.idToken}';
      }
      final resp = await http.patch(Uri.parse(url), headers: headers, body: jsonEncode(body));
      final ok = resp.statusCode >= 200 && resp.statusCode < 300;
      lastSyncText = ok
          ? (hasTeam ? 'Đã lưu nhóm $teamCode' : 'Đã lưu cá nhân lúc ${_clock()}')
          : 'Lỗi lưu dữ liệu (${resp.statusCode})';
      return (ok, lastSyncText);
    } catch (e) {
      lastSyncText = 'Lỗi mạng: $e';
      return (false, lastSyncText);
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  String _clock() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _saveUser(DtsAccount user) async {
    currentUser = user;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('auth_email', user.email);
    await prefs.setString('auth_name', user.name);
    await prefs.setString('auth_token', user.idToken);
    notifyListeners();
  }

  Future<void> logout() async {
    currentUser = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_email');
    await prefs.remove('auth_name');
    await prefs.remove('auth_token');
    notifyListeners();
  }
}
