import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/auth_service.dart';

/// Supabase email/password login + signup + forgot password.
/// First owner account: sign up here, then the owner sets roles in
/// Settings > Users. No hardcoded users/passwords.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _auth = AuthService();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _isSignup = false;
  bool _busy = false;
  String? _error;
  String? _info;

  Future<void> _submit() async {
    final email = _email.text.trim();
    final password = _password.text.trim();
    if (email.isEmpty || password.length < 6) {
      setState(() => _error = 'সঠিক ইমেইল আর কমপক্ষে 6 অক্ষরের পাসওয়ার্ড দিন');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      if (_isSignup) {
        await _auth.signUp(
          email: email,
          password: password,
          name: _name.text.trim(),
          phone: _phone.text.trim(),
        );
        setState(() => _info = 'অ্যাকাউন্ট তৈরি হয়েছে। ইমেইল যাচাই করে লগইন করুন।');
      } else {
        await _auth.signIn(email, password);
      }
    } on AuthException catch (e) {
      setState(() => _error = e.message);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgot() async {
    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(() => _error = 'পাসওয়ার্ড রিসেটের জন্য প্রথমে ইমেইল লিখুন');
      return;
    }
    try {
      await _auth.resetPassword(email);
      setState(() => _info = 'রিসেট লিংক ইমেইলে পাঠানো হয়েছে');
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Firoza PriceBook')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Firoza Enterprise',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
            const Text('Konabari, Gazipur — Dealer Price Manager'),
            const SizedBox(height: 24),
            if (_isSignup) ...[
              TextField(
                  controller: _name,
                  decoration: const InputDecoration(labelText: 'নাম')),
              const SizedBox(height: 12),
              TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'ফোন (ঐচ্ছিক)')),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'ইমেইল'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(labelText: 'পাসওয়ার্ড'),
            ),
            const SizedBox(height: 16),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Colors.red)),
            if (_info != null)
              Text(_info!, style: const TextStyle(color: Colors.green)),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: Text(_busy
                  ? 'অপেক্ষা করুন...'
                  : _isSignup
                      ? 'অ্যাকাউন্ট তৈরি করুন'
                      : 'লগইন করুন'),
            ),
            TextButton(
              onPressed: () => setState(() => _isSignup = !_isSignup),
              child: Text(_isSignup ? 'লগইন করতে চান?' : 'নতুন অ্যাকাউন্ট খুলুন'),
            ),
            TextButton(onPressed: _forgot, child: const Text('পাসওয়ার্ড ভুলে গেছেন?')),
            const SizedBox(height: 16),
            const Text(
              'রোল: মালিক সবকিছু করতে পারে, ম্যানেজার দাম বদলাতে পারে কিন্তু স্থায়ীভাবে মুছতে পারে না, রিটেইলার শুধু RP আর MRP দেখে — DP কখনো দেখে না।',
              style: TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }
}
