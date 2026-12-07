import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/backup_log.dart';
import '../providers/app_provider.dart';
import '../services/audit_service.dart';
import '../services/backup_service.dart';
import '../services/price_service.dart';

/// Backup & restore.
/// Cloud backup = Supabase Postgres (all data already lives there).
/// Device backup = JSON file (share / save / restore with preview).
/// Auto backup = same JSON, saved locally + uploaded to the private
/// Supabase Storage bucket 'pricebook-backups' when due (daily/weekly),
/// with a backup_logs row for every run.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  final _backup = BackupService();
  final _prices = PriceService();
  DateTime? _lastBackup;
  bool _old = false;
  bool _busy = false;
  String? _info;

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppProvider>().loadAutoBackupState();
    });
  }

  Future<void> _load() async {
    final last = await _backup.lastBackup;
    final old = await _backup.isBackupOld;
    if (mounted) setState(() {
      _lastBackup = last;
      _old = old;
    });
  }

  String _fmt(DateTime? d) =>
      d == null ? 'কখনো হয়নি' : DateFormat('dd-MM-yyyy HH:mm').format(d);

  Future<void> _makeBackup() async {
    setState(() => _busy = true);
    try {
      final provider = context.read<AppProvider>();
      final models = provider.models;
      final file = await _backup.writeBackupFile(models);
      setState(() => _info = 'ব্যাকআপ তৈরি হয়েছে: ${file.path}');
      await AuditService().log(
        action: 'backup',
        entityType: 'backup',
        entityId: file.path.split('/').last,
        userName: provider.profile?.name ?? '',
        details: {'file_name': file.path.split('/').last, 'models': models.length},
      );
      await _load();
    } catch (e) {
      setState(() => _info = 'ব্যাকআপ হয়নি: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _autoBackupNow() async {
    setState(() => _busy = true);
    try {
      final done = await context.read<AppProvider>().runAutoBackupNow();
      setState(() => _info = done == null
          ? 'অটো ব্যাকআপ হয়নি — Storage বাকেট বা সেটিংস দেখুন'
          : 'অটো ব্যাকআপ হয়েছে: $done');
      await _load();
    } catch (e) {
      setState(() => _info = 'অটো ব্যাকআপ হয়নি: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    if (result == null || result.files.single.bytes == null) return;
    final contents =
        utf8.decode(result.files.single.bytes!, allowMalformed: true);
    final preview = _backup.previewRestore(contents);
    if (!mounted) return;
    if (preview.errors.isNotEmpty && preview.valid == 0) {
      setState(() => _info = 'Restore করা যায়নি: ${preview.errors.join(', ')}');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ব্যাকআপ Restore করবেন?'),
        content: Text(
            'মোট ${preview.total} মডেল, ${preview.valid}টি সঠিক। '
            'আগের মডেল আপডেট হবে, নতুন মডেল যোগ হবে, কিছু মুছবে না।'
            '${preview.errors.isEmpty ? '' : '\nভুল: ${preview.errors.take(3).join(', ')}'}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('না')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('হ্যাঁ, Restore করুন')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      final models = _backup.parseBackupFile(contents);
      final provider = context.read<AppProvider>();
      var done = 0;
      for (final m in models) {
        if (m.brand.isEmpty || m.model.isEmpty) continue;
        if (!(m.dp <= m.rp && m.rp <= m.mrp)) continue;
        await _prices.upsertByKey(m, byName: provider.profile?.name ?? '');
        done++;
      }
      await provider.refresh();
      await AuditService().log(
        action: 'restore',
        entityType: 'backup',
        userName: provider.profile?.name ?? '',
        details: {'restored_models': done},
      );
      setState(() => _info = 'Restore শেষ: $done মডেল');
    } catch (e) {
      setState(() => _info = 'Restore হয়নি: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Widget _logTile(BackupLog log) {
    return ListTile(
      leading: Icon(
        log.isSuccess ? Icons.check_circle : Icons.error,
        color: log.isSuccess ? Colors.green : Colors.red,
      ),
      title: Text(
          '${log.backupType == 'auto' ? 'অটো' : 'ম্যানুয়াল'} — ${log.fileName}'),
      subtitle: Text(
          '${log.modelCount} মডেল • ${_fmt(log.createdAt)}'
          '${log.error.isEmpty ? '' : '\n${log.error}'}'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('ব্যাকআপ',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Text(
            'ক্লাউড ব্যাকআপ: সব ডেটা Supabase-এ থাকে — ফোন হারালেও ডেটা হারাবে না। নিচের ব্যাকআপ ফাইল হলো বাড়তি নিরাপত্তা।'),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            title: const Text('সর্বশেষ ব্যাকআপ'),
            subtitle: Text(_fmt(_lastBackup)),
            trailing: _old
                ? const Chip(label: Text('7 দিনের বেশি পুরনো'))
                : const Chip(label: Text('সাম্প্রতিক')),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : _makeBackup,
          icon: const Icon(Icons.backup),
          label: const Text('এখন ব্যাকআপ তৈরি করুন (JSON)'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _busy ? null : _restore,
          icon: const Icon(Icons.restore),
          label: const Text('ব্যাকআপ ফাইল থেকে Restore করুন'),
        ),
        if (_info != null) ...[
          const SizedBox(height: 12),
          Text(_info!),
        ],
        const SizedBox(height: 24),
        const Divider(),
        const Text('অটো ব্যাকআপ',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Text(
            'সময় হলে অ্যাপ খুললেই নিজে নিজে ব্যাকআপ হবে — ফোনে JSON কপি + Supabase Storage বাকেট pricebook-backups-এ আপলোড। ব্যাকআপ কখনো আপনার ডেটা মুছে না, শুধু ফাইল বানায় (Storage-এ শেষ 5টি রাখা হয়)।'),
        const SizedBox(height: 12),
        Row(
          children: [
            const Expanded(child: Text('অটো ব্যাকআপ চালু')),
            Switch(
              value: p.autoBackupFrequency != 'off',
              onChanged: _busy
                  ? null
                  : (v) async {
                      await p.setAutoBackupFrequency(
                          v ? 'weekly' : 'off');
                    },
            ),
          ],
        ),
        DropdownButtonFormField<String>(
          value: p.autoBackupFrequency,
          decoration: const InputDecoration(labelText: 'কত দিন পর পর'),
          items: const [
            DropdownMenuItem(value: 'daily', child: Text('প্রতিদিন')),
            DropdownMenuItem(value: 'weekly', child: Text('প্রতি সপ্তাহে')),
            DropdownMenuItem(value: 'off', child: Text('বন্ধ')),
          ],
          onChanged: _busy
              ? null
              : (v) async {
                  if (v != null) await p.setAutoBackupFrequency(v);
                },
        ),
        const SizedBox(height: 8),
        ListTile(
          title: const Text('সর্বশেষ অটো ব্যাকআপ'),
          subtitle: Text(_fmt(p.lastAutoBackup)),
        ),
        ListTile(
          title: const Text('পরের অটো ব্যাকআপ'),
          subtitle: Text(p.nextAutoBackupDue == null
              ? 'বন্ধ আছে'
              : _fmt(p.nextAutoBackupDue)),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _busy ? null : _autoBackupNow,
          icon: const Icon(Icons.cloud_upload),
          label: const Text('এখনই ব্যাকআপ নিন'),
        ),
        const SizedBox(height: 16),
        const Text('ব্যাকআপ লগ (শেষ 10)',
            style: TextStyle(fontWeight: FontWeight.bold)),
        if (p.backupLogs.isEmpty)
          const Text('এখনো কোনো অটো ব্যাকআপ লগ নেই')
        else
          Column(children: p.backupLogs.map(_logTile).toList()),
        const SizedBox(height: 16),
        const Text('Restore করার নিয়ম',
            style: TextStyle(fontWeight: FontWeight.bold)),
        const Text(
            '1. ব্যাকআপ JSON ফাইল বেছে নিন\n'
            '2. Preview দেখে Confirm করুন\n'
            '3. আগের মডেল আপডেট হবে, নতুন মডেল যোগ হবে — কিছু মুছবে না'),
      ],
    );
  }
}
