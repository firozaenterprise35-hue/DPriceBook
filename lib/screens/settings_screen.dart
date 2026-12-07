import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/profile.dart';
import '../providers/app_provider.dart';
import '../services/app_lock_service.dart';
import '../services/audit_service.dart';
import '../services/auth_service.dart';
import '../services/local_cache_service.dart';
import '../widgets/model_card.dart';
import '../widgets/supabase_connection_card.dart';
import 'audit_log_screen.dart';
import 'backup_screen.dart';

/// Settings: current user + role, user list + role change (owner only),
/// offline cache info, logout.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _auth = AuthService();
  final _cache = LocalCacheService();
  final _lock = AppLockService();
  DateTime? _lastSync;
  bool _pinSet = false;
  bool _bioEnabled = false;
  bool _bioAvailable = false;

  @override
  void initState() {
    super.initState();
    _cache.lastSync.then((v) {
      if (mounted) setState(() => _lastSync = v);
    });
    _loadLockState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppProvider>().loadAutoBackupState();
    });
  }

  Future<void> _loadLockState() async {
    final pinSet = await _lock.isPinSet;
    final bioEnabled = await _lock.isBiometricEnabled;
    final bioAvailable = await _lock.canUseBiometrics;
    if (mounted) {
      setState(() {
        _pinSet = pinSet;
        _bioEnabled = bioEnabled;
        _bioAvailable = bioAvailable;
      });
    }
  }

  /// Set / change the 4-digit PIN (stored in secure storage only).
  Future<void> _pinDialog() async {
    final pinCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(_pinSet ? 'PIN বদলান' : 'PIN সেট করুন'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pinCtrl,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 4,
                decoration: const InputDecoration(labelText: 'নতুন PIN (4 সংখ্যা)'),
              ),
              TextField(
                controller: confirmCtrl,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 4,
                decoration: const InputDecoration(labelText: 'আবার লিখুন'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!, style: const TextStyle(color: Colors.red)),
                ),
              const Text(
                'PIN শুধু এই ফোনে সংরক্ষণ হয়, Supabase-এ যায় না। PIN ভুলে গেলে সাইন আউট করে Supabase পাসওয়ার্ড দিয়ে আবার লগইন করতে হবে।',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('বাতিল')),
            FilledButton(
              onPressed: () async {
                if (pinCtrl.text.trim() != confirmCtrl.text.trim()) {
                  setS(() => error = 'দুইবার একই PIN লিখুন');
                  return;
                }
                try {
                  await _lock.setPin(pinCtrl.text.trim());
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  setS(() => error = e.toString());
                }
              },
              child: const Text('সেভ করুন'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _loadLockState();
      await AuditService().log(
        action: 'pin_change',
        entityType: 'user',
        userName: context.read<AppProvider>().profile?.name ?? '',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('PIN সেভ হয়েছে')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('সেটিংস',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        // Supabase সংযোগ — মালিক / ম্যানেজার পরীক্ষা + সেভ করতে পারে,
        // রিটেইলার শুধু অবস্থা দেখে।
        SupabaseConnectionCard(role: p.role),
        const SizedBox(height: 12),
        ListTile(
          title: Text(p.profile?.name ?? ''),
          subtitle: Text(
              '${_auth.currentUser?.email ?? ''}\nরোল: ${p.role.label}'),
          isThreeLine: true,
        ),
        ListTile(
          title: const Text('অফলাইন ক্যাশ'),
          subtitle: Text(_lastSync == null
              ? 'এখনো সিঙ্ক হয়নি'
              : 'সর্বশেষ সিঙ্ক: ${_lastSync.toString()}'),
          trailing: IconButton(
            icon: const Icon(Icons.delete),
            tooltip: 'ক্যাশ মুছুন',
            onPressed: () async {
              await _cache.clear();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('ক্যাশ মোছা হয়েছে')));
              }
            },
          ),
        ),
        const Divider(),
        const Text('অ্যাপ লক — PIN + বায়োমেট্রিক',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const Text(
            'PIN সেট থাকলে অ্যাপ খুলতে (আর 5 মিনিট ব্যাকগ্রাউন্ডে থাকার পর) PIN লাগবে। PIN শুধু এই ফোনে থাকে।',
            style: TextStyle(fontSize: 12, color: Colors.grey)),
        ListTile(
          leading: const Icon(Icons.lock),
          title: Text(_pinSet ? 'PIN সেট করা আছে' : 'PIN সেট করা নেই'),
          subtitle: Text(_pinSet ? 'বদলাতে ট্যাপ করুন' : '4 সংখ্যার PIN সেট করুন'),
          trailing: _pinSet
              ? TextButton(
                  onPressed: () async {
                    final ok = await confirmDialog(
                      context,
                      title: 'PIN বন্ধ করবেন?',
                      message: 'এরপর অ্যাপ খুলতে PIN লাগবে না।',
                    );
                    if (ok == true) {
                      await _lock.clearPin();
                      await _loadLockState();
                    }
                  },
                  child: const Text('বন্ধ করুন'),
                )
              : null,
          onTap: _pinDialog,
        ),
        if (_bioAvailable)
          SwitchListTile(
            title: const Text('আঙুলের ছাপ / Face ID দিয়ে খুলুন'),
            subtitle: Text(_pinSet
                ? 'বায়োমেট্রিক শুধু শর্টকাট — PIN সবসময় চলবে'
                : 'আগে PIN সেট করুন'),
            value: _bioEnabled,
            onChanged: !_pinSet
                ? null
                : (v) async {
                    try {
                      await _lock.setBiometricEnabled(v);
                      await _loadLockState();
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('$e')));
                      }
                    }
                  },
          ),
        if (p.role == UserRole.owner) ...[
          const Divider(),
          ListTile(
            leading: const Icon(Icons.fact_check),
            title: const Text('অডিট লগ — কে কী করেছে'),
            subtitle: const Text('লগইন, ডিলিট, Export, ব্যাকআপ, রোল বদল'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AuditLogScreen()),
            ),
          ),
          const Divider(),
          const Text('ব্যবহারকারী ও রোল (শুধু মালিক)',
              style: TextStyle(fontWeight: FontWeight.bold)),
          FutureBuilder<List<Profile>>(
            future: _auth.listProfiles(),
            builder: (ctx, snap) {
              final users = snap.data ?? [];
              if (users.isEmpty) return const Text('কোনো ব্যবহারকারী পাওয়া যায়নি');
              return Column(
                children: users
                    .map((u) => ListTile(
                          title: Text(u.name.isEmpty ? u.id : u.name),
                          subtitle: Text(u.phone),
                          trailing: DropdownButton<UserRole>(
                            value: u.role,
                            items: UserRole.values
                                .map((r) => DropdownMenuItem(
                                    value: r, child: Text(r.label)))
                                .toList(),
                            onChanged: (r) async {
                              if (r == null) return;
                              await _auth.setUserRole(u.id, r);
                              setState(() {});
                            },
                          ),
                        ))
                    .toList(),
              );
            },
          ),
        ],
        const Divider(),
        const Text('অটো ব্যাকআপ',
            style: TextStyle(fontWeight: FontWeight.bold)),
        ListTile(
          leading: const Icon(Icons.cloud_upload),
          title: Text(p.autoBackupFrequency == 'off'
              ? 'অটো ব্যাকআপ বন্ধ'
              : 'অটো ব্যাকআপ: ${p.autoBackupFrequency == 'daily' ? 'প্রতিদিন' : 'প্রতি সপ্তাহে'}'),
          subtitle: Text(p.lastAutoBackup == null
              ? 'এখনো অটো ব্যাকআপ হয়নি'
              : 'সর্বশেষ: ${p.lastAutoBackup}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const BackupScreen()),
          ),
        ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('লগআউট'),
          onTap: () => p.signOut(),
        ),
        const ListTile(
          title: Text('Firoza PriceBook v1.3.1'),
          subtitle: Text('Firoza Enterprise, Konabari, Gazipur'),
        ),
      ],
    );
  }
}
