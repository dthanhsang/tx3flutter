import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:provider/provider.dart';
import '../services/app_store.dart';
import '../services/firebase_sync_service.dart';
import '../theme/commal_theme.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  static const _googleWebClientId = '1080487133665-fudcccc9342s8euops1uhfibht5gih0g.apps.googleusercontent.com';

  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _isSignup = false;
  bool _showPass = false;
  bool _loading = false;
  String _error = '';

  Future<void> _submit() async {
    if (_isSignup && _passCtrl.text != _confirmCtrl.text) {
      setState(() => _error = 'Xác nhận mật khẩu chưa khớp');
      return;
    }
    setState(() {
      _loading = true;
      _error = '';
    });
    final auth = context.read<FirebaseSyncService>();
    final store = context.read<AppStore>();
    final (ok, msg) = _isSignup
        ? await auth.register(_nameCtrl.text, _emailCtrl.text, _passCtrl.text)
        : await auth.login(_emailCtrl.text, _passCtrl.text);
    if (ok) {
      await auth.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (!ok) _error = msg;
    });
  }

  Future<void> _signInGoogle() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final gs = GoogleSignIn(serverClientId: _googleWebClientId, scopes: const ['email', 'profile']);
      await gs.signOut();
      final account = await gs.signIn();
      if (account == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final ga = await account.authentication;
      final token = ga.idToken ?? '';
      if (!mounted) return;
      final auth = context.read<FirebaseSyncService>();
      final store = context.read<AppStore>();
      final (ok, msg) = await auth.signInWithGoogleIdToken(token);
      if (ok) {
        await auth.pushSnapshot(installations: store.installations, warehouse: store.warehouse);
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (!ok) _error = msg;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Đăng nhập Google chưa sẵn sàng: $e';
      });
    }
  }

  void _openForgotDialog() {
    final mailCtrl = TextEditingController(text: _emailCtrl.text);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Quên mật khẩu', style: TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Nhập email tài khoản để nhận liên kết đặt lại mật khẩu.', style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(controller: mailCtrl, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Huỷ')),
          FilledButton(
            onPressed: () async {
              final (_, msg) = await context.read<FirebaseSyncService>().sendPasswordResetEmail(mailCtrl.text);
              if (ctx.mounted) {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
              }
            },
            child: const Text('Gửi email'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = CommalPalette.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(color: p.accent, borderRadius: BorderRadius.circular(17)),
                        alignment: Alignment.center,
                        child: const Text('CT', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
                      ),
                      const SizedBox(height: 12),
                      Text('Commal Tools', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: p.textPrimary)),
                      const SizedBox(height: 4),
                      Text(_isSignup ? 'Tạo tài khoản mới' : 'Đăng nhập để đồng bộ dữ liệu', style: TextStyle(fontSize: 13, color: p.textSecondary)),
                      const SizedBox(height: 18),
                      if (_isSignup) ...[
                        TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Họ tên')),
                        const SizedBox(height: 10),
                      ],
                      TextField(controller: _emailCtrl, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email')),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _passCtrl,
                        obscureText: !_showPass,
                        decoration: InputDecoration(
                          labelText: 'Mật khẩu',
                          suffixIcon: IconButton(
                            icon: Icon(_showPass ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                            onPressed: () => setState(() => _showPass = !_showPass),
                          ),
                        ),
                      ),
                      if (_isSignup) ...[
                        const SizedBox(height: 10),
                        TextField(controller: _confirmCtrl, obscureText: !_showPass, decoration: const InputDecoration(labelText: 'Xác nhận mật khẩu')),
                      ] else
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(onPressed: _openForgotDialog, child: const Text('Quên mật khẩu?')),
                        ),
                      if (_error.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(_error, style: TextStyle(color: p.danger, fontSize: 12)),
                      ],
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 48,
                        child: FilledButton(
                          onPressed: _loading ? null : _submit,
                          style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                          child: _loading
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : Text(_isSignup ? 'Đăng ký tài khoản' : 'Đăng nhập', style: const TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: OutlinedButton.icon(
                          onPressed: _loading ? null : _signInGoogle,
                          style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                          icon: const Icon(Icons.account_circle_outlined, size: 19),
                          label: const Text('Tiếp tục với Google', style: TextStyle(fontWeight: FontWeight.w600)),
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: () => setState(() {
                          _isSignup = !_isSignup;
                          _error = '';
                        }),
                        child: Text(_isSignup ? 'Đã có tài khoản? Đăng nhập' : 'Chưa có tài khoản? Tạo mới'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
