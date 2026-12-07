import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/profile.dart';
import '../models/supabase_check_result.dart';
import '../providers/app_provider.dart';
import '../services/audit_service.dart';
import '../services/supabase_check_service.dart';
import '../services/supabase_config_service.dart';
import '../services/supabase_service.dart';
import 'model_card.dart';

/// Settings → Supabase সংযোগ কার্ড (আর সংযোগ না থাকলে শুরুর স্ক্রিনেও)।
///
/// - মালিক / ম্যানেজার: URL + Anon Key লিখে পরীক্ষা, সেভ, মুছতে পারে।
/// - রিটেইলার: শুধু অবস্থা দেখে — Key বদলাতে পারে না, ফিল্ডও পায় না।
/// - লগইনের আগেও (সংযোগ না থাকলে) কাজ করে — পরীক্ষা আর সেভের জন্য
///   মূল client লাগে না, শুধু পরীক্ষার জন্য আলাদা client বানানো হয়।
/// - Key কখনো পুরো দেখানো হয় না — প্রথম 6 + শেষ 4 অক্ষর শুধু।
/// - নতুন তথ্য সেভ করলে তা পরের বার অ্যাপ খুললে চালু হবে
///   (Supabase.initialize একবারই চলে) — কার্ডে রিস্টার্ট নির্দেশনা
///   দেখানো হয়, পুরনো সংযোগ নীরবে চালিয়ে যাওয়া হয় না।
class SupabaseConnectionCard extends StatefulWidget {
  /// null মানে লগইনের আগের অবস্থা (সেটআপ স্ক্রিন) — সম্পাদনা চলে।
  final UserRole? role;
  final VoidCallback? onSaved;

  const SupabaseConnectionCard({super.key, this.role, this.onSaved});

  @override
  State<SupabaseConnectionCard> createState() =>
      _SupabaseConnectionCardState();
}

class _SupabaseConnectionCardState extends State<SupabaseConnectionCard> {
  final _config = SupabaseConfigService();
  final _checker = SupabaseCheckService();
  final _urlCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();

  bool _obscureKey = true;
  bool _loading = true;
  bool _testing = false;
  bool _saving = false;
  bool _hasSaved = false;
  String _sourceLabel = 'নেই';
  SupabaseCheckResult? _result;

  /// শেষ পরীক্ষাটা এখনকার লেখা তথ্যেরই কিনা।
  bool _testedCurrent = false;

  bool get _canEdit => widget.role == null || widget.role!.canEdit;

  @override
  void initState() {
    super.initState();
    _loadCurrent();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCurrent() async {
    final saved = await _config.getSavedConfig();
    if (saved != null) {
      _urlCtrl.text = saved.$1;
      _keyCtrl.text = saved.$2;
      _hasSaved = true;
      _sourceLabel = SupabaseConfigSource.saved.label;
    } else {
      // সেভ করা কিছু নেই — চালু সংযোগ থাকলে তার URL দেখান।
      final activeUrl = SupabaseService.activeUrl;
      if (activeUrl != null && activeUrl.isNotEmpty) {
        _urlCtrl.text = activeUrl;
      }
      // .env / --dart-define-এর Key ফিল্ডে ভরা হয় না — Key লিখে
      // পরীক্ষা করে সেভ করলেই সেটা secure storage-এ যাবে।
      final resolved = await _config.resolveConfig();
      _sourceLabel = resolved.source.label;
    }
    if (mounted) setState(() => _loading = false);
  }

  String get _currentUrl => _urlCtrl.text.trim();
  String get _currentKey => _keyCtrl.text.trim();

  /// অবস্থা: সংযুক্ত / সেভ করা আছে / সংযুক্ত নয়।
  ({String label, Color color, IconData icon}) get _status {
    if (_result != null && _testedCurrent && _result!.connected) {
      return (
        label: 'সংযুক্ত',
        color: Colors.green,
        icon: Icons.cloud_done,
      );
    }
    if (SupabaseService.isInitialized &&
        SupabaseService.activeUrl == _currentUrl &&
        _currentUrl.isNotEmpty) {
      return (
        label: 'সংযুক্ত',
        color: Colors.green,
        icon: Icons.cloud_done,
      );
    }
    if (_hasSaved) {
      return (
        label: 'সেভ করা আছে — রিস্টার্টের পর চালু হবে',
        color: Colors.orange,
        icon: Icons.cloud_upload,
      );
    }
    return (
      label: 'সংযুক্ত নয়',
      color: Colors.red,
      icon: Icons.cloud_off,
    );
  }

  Future<void> _test() async {
    if (_currentUrl.isEmpty || _currentKey.isEmpty) {
      _snack('URL আর Anon Key দুটোই লিখুন');
      return;
    }
    setState(() {
      _testing = true;
      _result = null;
      _testedCurrent = false;
    });
    try {
      final authed =
          SupabaseService.isInitialized &&
                  SupabaseService.activeUrl == _currentUrl
              ? SupabaseService.client
              : null;
      final result = await _checker.testConnection(
        url: _currentUrl,
        key: _currentKey,
        authedClient: authed,
        role: widget.role,
        sourceLabel: _sourceLabel,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _testedCurrent = true;
      });
      try {
        context
            .read<AppProvider>()
            .setConnectionCheck(result, _sourceLabel);
      } catch (_) {}
    } catch (e) {
      if (mounted) _snack('পরীক্ষা করা যায়নি: $e');
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    if (!SupabaseConfigService.isValidUrl(_currentUrl)) {
      _snack('URL ঠিক নয় — হতে হবে https://YOUR-PROJECT-REF.supabase.co');
      return;
    }
    if (!SupabaseConfigService.isValidKey(_currentKey)) {
      _snack('Anon Key ঠিক নয় — পুরো key কপি করে বসান');
      return;
    }
    // এই তথ্য এখনো পরীক্ষা করা হয়নি — আগে পরীক্ষা করতে বলুন,
    // তবে জোর করা যাবে না (নেট না থাকলেও সেভ করা যায়)।
    if (!_testedCurrent) {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('এই তথ্য এখনো পরীক্ষা করা হয়নি'),
          content: const Text(
              'সেভ করার আগে "সংযোগ পরীক্ষা করুন" চাপলে ভুল তথ্য ধরা পড়বে। তবু সেভ করবেন?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, 'test'),
                child: const Text('পরীক্ষা করুন')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, 'save'),
                child: const Text('তবু সেভ করুন')),
          ],
        ),
      );
      if (choice == 'test') {
        await _test();
        return;
      }
      if (choice != 'save') return;
    }
    setState(() => _saving = true);
    try {
      await _config.saveConfig(_currentUrl, _currentKey);
      await AuditService().log(
        action: 'supabase_config_save',
        entityType: 'settings',
        details: {'url': _currentUrl},
      );
      if (!mounted) return;
      setState(() {
        _hasSaved = true;
        _sourceLabel = SupabaseConfigSource.saved.label;
      });
      widget.onSaved?.call();
      await _showRestartDialog();
    } catch (e) {
      if (mounted) _snack('সেভ করা যায়নি: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showRestartDialog() async {
    if (!mounted) return;
    final closeApp = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('সেভ হয়েছে — অ্যাপ রিস্টার্ট করুন'),
        content: const Text(
            'নতুন সংযোগ চালু করতে অ্যাপ বন্ধ করে আবার খুলতে হবে।\n\n'
            'কারণ: Supabase সংযোগ অ্যাপ চালুর সময় একবারই তৈরি হয় — '
            'চলতি অ্যাপে নতুন তথ্য নীরবে চালু করা যায় না, তাই পুরনো '
            'সংযোগই চলবে যতক্ষণ না অ্যাপ আবার খোলা হয়।'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('পরে করব')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('অ্যাপ বন্ধ করুন')),
        ],
      ),
    );
    if (closeApp == true) {
      // Android-এ অ্যাপ বন্ধ হয়; iPhone-এ নিজে বন্ধ করে আবার খুলতে হয়।
      SystemNavigator.pop();
    }
  }

  Future<void> _clear() async {
    final ok = await confirmDialog(
      context,
      title: 'সংযোগ মুছবেন?',
      message: 'সেভ করা URL আর Key মুছে যাবে। পরের বার .env / '
          '--dart-define থেকে নেওয়া হবে; সেটাও না থাকলে অ্যাপ সেটআপ চাইবে। '
          'চলতি অ্যাপের সংযোগ তবু রিস্টার্ট না করা পর্যন্ত চলবে।',
    );
    if (ok != true) return;
    await _config.clearConfig();
    await AuditService().log(
      action: 'supabase_config_clear',
      entityType: 'settings',
    );
    if (!mounted) return;
    setState(() {
      _hasSaved = false;
      _result = null;
      _testedCurrent = false;
      _sourceLabel = 'নেই';
    });
    _snack('সংযোগ মুছে ফেলা হয়েছে');
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final st = _status;
    if (_loading) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    // রিটেইলার: শুধু অবস্থা দেখবে — ফিল্ড / বোতাম কিছু পাবে না।
    if (!_canEdit) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Supabase সংযোগ',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              _statusRow(st),
              const SizedBox(height: 8),
              Text('URL: ${_currentUrl.isEmpty ? '—' : _currentUrl}'),
              Text(
                  'Key: ${_currentKey.isEmpty ? '—' : SupabaseConfigService.maskedKey(_currentKey)}'),
              if (_result != null)
                Text(
                    'সর্বশেষ যাচাই: ${_result!.checkedAt.day}-${_result!.checkedAt.month}-${_result!.checkedAt.year} • ${_result!.totalMs}ms'),
              const SizedBox(height: 8),
              const Text(
                'Key বদলাতে মালিক / ম্যানেজারের সাহায্য নিন।',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Supabase সংযোগ',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            _statusRow(st),
            const SizedBox(height: 4),
            Text('উৎস: $_sourceLabel',
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
            if (_currentKey.isNotEmpty)
              Text(
                  'Key: ${SupabaseConfigService.maskedKey(_currentKey)}',
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
            if (_result != null)
              Text(
                  'সর্বশেষ যাচাই: ${_result!.checkedAt.day}-${_result!.checkedAt.month}-${_result!.checkedAt.year} • ${_result!.totalMs}ms',
                  style: const TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Supabase URL',
                hintText: 'https://YOUR-PROJECT-REF.supabase.co',
                prefixIcon: Icon(Icons.link),
              ),
              onChanged: (_) => setState(() => _testedCurrent = false),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _keyCtrl,
              obscureText: _obscureKey,
              decoration: InputDecoration(
                labelText: 'Anon Key',
                hintText: 'anon public key (service_role key নয়)',
                prefixIcon: const Icon(Icons.key),
                suffixIcon: IconButton(
                  icon: Icon(
                      _obscureKey ? Icons.visibility : Icons.visibility_off),
                  tooltip: _obscureKey ? 'Key দেখুন' : 'Key লুকান',
                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                ),
              ),
              onChanged: (_) => setState(() => _testedCurrent = false),
            ),
            const SizedBox(height: 4),
            const Text(
              'URL আর Key পাবেন: Supabase Dashboard → Project Settings → API। '
              'Key ফোনের encrypted storage-এ থাকে, কোথাও পাঠানো হয় না।',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _testing ? null : _test,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child:
                              CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering),
                  label: Text(_testing ? 'পরীক্ষা চলছে…' : 'সংযোগ পরীক্ষা করুন'),
                ),
                OutlinedButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save),
                  label: Text(_saving ? 'সেভ হচ্ছে…' : 'সংরক্ষণ করুন'),
                ),
                if (_hasSaved)
                  TextButton.icon(
                    onPressed: _clear,
                    icon: const Icon(Icons.delete, color: Colors.red),
                    label: const Text('সংযোগ মুছুন',
                        style: TextStyle(color: Colors.red)),
                  ),
              ],
            ),
            if (_result != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _result!.connected
                      ? Colors.green.shade50
                      : Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _result!.overallMessage,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: _result!.connected
                            ? Colors.green.shade800
                            : Colors.red.shade800,
                      ),
                    ),
                    if (_result!.suggestion != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('কী করবেন: ${_result!.suggestion}'),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              for (final step in _result!.steps) _stepTile(step),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statusRow(
      ({String label, Color color, IconData icon}) st) {
    return Row(
      children: [
        Icon(st.icon, color: st.color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            st.label,
            style: TextStyle(fontWeight: FontWeight.bold, color: st.color),
          ),
        ),
      ],
    );
  }

  Widget _stepTile(SupabaseCheckStep step) {
    final icon = step.isPassed
        ? Icons.check_circle
        : step.isFailed
            ? Icons.error
            : Icons.remove_circle_outline;
    final color = step.isPassed
        ? Colors.green
        : step.isFailed
            ? Colors.red
            : Colors.grey;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(step.title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(step.detail),
          if (step.fix != null)
            Text('কী করবেন: ${step.fix}',
                style: const TextStyle(color: Colors.red)),
        ],
      ),
      trailing: Text('${step.ms}ms',
          style: const TextStyle(fontSize: 12, color: Colors.grey)),
    );
  }
}
