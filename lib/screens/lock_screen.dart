import 'package:flutter/material.dart';
import '../services/app_lock_service.dart';

/// App lock screen: PIN entry, with biometric shortcut when enabled.
/// Shown at app start and after 5 minutes in the background (when a
/// PIN is set). The PIN is checked against secure storage only.
/// Forgot PIN → sign out and sign in again with the Supabase password
/// (owner only) — see AppLockService.
class LockScreen extends StatefulWidget {
  final AppLockService lockService;
  final VoidCallback onUnlocked;
  final VoidCallback onForgotPin;

  const LockScreen({
    super.key,
    required this.lockService,
    required this.onUnlocked,
    required this.onForgotPin,
  });

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _pin = TextEditingController();
  String? _error;
  bool _busy = false;
  bool _bioAvailable = false;

  @override
  void initState() {
    super.initState();
    widget.lockService.canUseBiometrics.then((v) async {
      final enabled = await widget.lockService.isBiometricEnabled;
      if (mounted) setState(() => _bioAvailable = v && enabled);
      if (_bioAvailable) _tryBiometric();
    });
  }

  @override
  void dispose() {
    _pin.dispose();
    super.dispose();
  }

  Future<void> _tryBiometric() async {
    final ok = await widget.lockService.tryBiometric();
    if (ok && mounted) {
      widget.lockService.markUnlocked();
      widget.onUnlocked();
    }
  }

  Future<void> _checkPin() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.lockService.checkPin(_pin.text.trim());
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      widget.lockService.markUnlocked();
      widget.onUnlocked();
    } else {
      setState(() => _error = 'ভুল PIN — আবার চেষ্টা করুন');
      _pin.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.lock, size: 56, color: Colors.teal),
              const SizedBox(height: 16),
              const Text(
                'Firoza PriceBook লক করা আছে',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'খুলতে 4 সংখ্যার PIN দিন',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              TextField(
                controller: _pin,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 4,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 28, letterSpacing: 12),
                decoration: const InputDecoration(
                  counterText: '',
                  border: OutlineInputBorder(),
                  hintText: '••••',
                ),
                onSubmitted: (_) => _checkPin(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.red)),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _busy ? null : _checkPin,
                child: Text(_busy ? 'যাচাই হচ্ছে...' : 'খুলুন'),
              ),
              if (_bioAvailable) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _tryBiometric,
                  icon: const Icon(Icons.fingerprint),
                  label: const Text('আঙুলের ছাপ / Face ID দিয়ে খুলুন'),
                ),
              ],
              const SizedBox(height: 16),
              TextButton(
                onPressed: widget.onForgotPin,
                child: const Text('PIN ভুলে গেছেন? (সাইন আউট করে আবার লগইন করুন)'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
