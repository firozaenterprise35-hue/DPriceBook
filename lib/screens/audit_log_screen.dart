import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/audit_log.dart';
import '../providers/app_provider.dart';

/// Full audit log (public.audit_logs).
/// Owner sees everything; manager sees own rows + price-related rows
/// (RLS enforces this — the app only filters for display).
/// Retailers never reach this screen (no entry point for them).
class AuditLogScreen extends StatefulWidget {
  const AuditLogScreen({super.key});
  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends State<AuditLogScreen> {
  String _actionFilter = '';
  String _userFilter = '';
  DateTime? _from;
  DateTime? _to;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    await context.read<AppProvider>().loadAuditLogs(
      action: _actionFilter.isEmpty ? null : _actionFilter,
      userName: _userFilter.isEmpty ? null : _userFilter,
      from: _from,
      to: _to,
    );
    if (mounted) setState(() => _loading = false);
  }

  String _fmt(DateTime? d) =>
      d == null ? '—' : DateFormat('dd-MM-yyyy HH:mm').format(d);

  Future<void> _pickDate(bool isFrom) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: (isFrom ? _from : _to) ?? DateTime.now(),
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now(),
    );
    if (picked != null) {
      setState(() {
        if (isFrom) {
          _from = picked;
        } else {
          _to = picked;
        }
      });
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final logs = p.auditLogs;
    return Scaffold(
      appBar: AppBar(title: const Text('অডিট লগ — কে কী করেছে')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'ব্যবহারকারীর নাম দিয়ে খুঁজুন',
                    border: OutlineInputBorder(),
                  ),
                  onSubmitted: (v) {
                    _userFilter = v.trim();
                    _load();
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _actionFilter.isEmpty ? null : _actionFilter,
                        hint: const Text('সব কাজ'),
                        items: AuditLog.actionLabels.entries
                            .map((e) => DropdownMenuItem(
                                value: e.key, child: Text(e.value)))
                            .toList(),
                        onChanged: (v) {
                          _actionFilter = v ?? '';
                          _load();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => _pickDate(true),
                      child: Text(_from == null
                          ? 'শুরু তারিখ'
                          : '${_from!.day}-${_from!.month}-${_from!.year}'),
                    ),
                    TextButton(
                      onPressed: () => _pickDate(false),
                      child: Text(_to == null
                          ? 'শেষ তারিখ'
                          : '${_to!.day}-${_to!.month}-${_to!.year}'),
                    ),
                    if (_actionFilter.isNotEmpty ||
                        _userFilter.isNotEmpty ||
                        _from != null ||
                        _to != null)
                      IconButton(
                        icon: const Icon(Icons.clear),
                        tooltip: 'ফিল্টার মুছুন',
                        onPressed: () {
                          _actionFilter = '';
                          _userFilter = '';
                          _from = null;
                          _to = null;
                          _load();
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (_loading) const LinearProgressIndicator(),
          Expanded(
            child: logs.isEmpty
                ? const Center(
                    child: Text('কোনো অডিট লগ পাওয়া যায়নি'))
                : ListView.builder(
                    itemCount: logs.length,
                    itemBuilder: (ctx, i) {
                      final log = logs[i];
                      return ListTile(
                        leading: const Icon(Icons.fact_check),
                        title: Text(
                            '${log.actionLabel} — ${log.userName.isEmpty ? '—' : log.userName}'),
                        subtitle: Text(
                          '${log.entityType != '-' ? '${log.entityType} ' : ''}'
                          '${log.entityId.isEmpty ? '' : '(${log.entityId.length > 8 ? log.entityId.substring(0, 8) : log.entityId}) '}'
                          '${_detailsText(log)}',
                        ),
                        trailing: Text(_fmt(log.createdAt),
                            style: const TextStyle(fontSize: 12)),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  String _detailsText(AuditLog log) {
    if (log.details.isEmpty) return '';
    final parts = <String>[];
    log.details.forEach((k, v) {
      if (k == 'brand' || k == 'model' || k == 'title' || k == 'file_name') {
        parts.add(v.toString());
      }
    });
    final priceKeys = ['old_rp', 'new_rp', 'old_dp', 'new_dp'];
    final hasPrice = priceKeys.any(log.details.containsKey);
    if (hasPrice) {
      parts.add(
          'RP ${log.details['old_rp'] ?? '—'} → ${log.details['new_rp'] ?? '—'}');
    }
    if (log.details.containsKey('count')) {
      parts.add('${log.details['count']} মডেল');
    }
    return parts.join(' • ');
  }
}
