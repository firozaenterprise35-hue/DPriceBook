import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../providers/app_provider.dart';
import '../services/audit_service.dart';
import '../services/import_service.dart';
import '../services/notification_service.dart';
import '../services/price_service.dart';

/// Import: pick .xlsx / .csv → preview (new / update / error separated)
/// → confirm → apply to Supabase + save import log.
///
/// Company files with NO Brand column work directly: brand is inferred
/// from the file name / sheet name, or picked manually above the preview.
/// MRP-less rows are NOT errors (MRP = RP, flagged in preview + note).
class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});
  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  final _service = ImportService();
  final _prices = PriceService();
  ImportPreview? _preview;
  String? _fileName;
  String _manualBrand = '';
  bool _busy = false;
  String? _info;

  Future<void> _pickFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv'],
      withData: true,
    );
    if (result == null || result.files.single.bytes == null) return;
    final file = result.files.single;
    setState(() {
      _busy = true;
      _info = null;
      _fileName = file.name;
    });
    try {
      final bytes = file.bytes!;
      final preview = file.extension == 'csv'
          ? _service.parseCsv(bytes, fileName: file.name, manualBrand: _manualBrand)
          : _service.parseExcel(bytes, fileName: file.name, manualBrand: _manualBrand);
      final provider = context.read<AppProvider>();
      final existing = provider.models.map((m) => m.key).toSet();
      setState(() => _preview = _service.markUpdates(preview, existing));
    } catch (e) {
      setState(() => _info = 'ফাইল পড়া যায়নি: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _loadSeed() async {
    setState(() => _busy = true);
    try {
      final data = await rootBundle.load('assets/seed/PriceBook_Import_Ready.csv');
      final bytes = data.buffer.asUint8List();
      final preview = _service.parseCsv(bytes,
          fileName: 'PriceBook_Import_Ready.csv', manualBrand: _manualBrand);
      final provider = context.read<AppProvider>();
      final existing = provider.models.map((m) => m.key).toSet();
      setState(() {
        _fileName = 'PriceBook_Import_Ready.csv (seed, 127 rows)';
        _preview = _service.markUpdates(preview, existing);
      });
    } catch (e) {
      setState(() => _info = 'Seed ফাইল পাওয়া যায়নি: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _applyImport() async {
    final preview = _preview;
    if (preview == null) return;
    setState(() => _busy = true);
    var newCount = 0;
    var updatedCount = 0;
    var scheduledCount = 0;
    final errors = <String>[];
    final provider = context.read<AppProvider>();
    for (final row in preview.rows) {
      if (row.hasError) {
        errors.add('লাইন ${row.sourceLine}: ${row.error}');
        continue;
      }
      try {
        if (row.isScheduled) {
          // Future Effective From: do NOT overwrite the current price.
          // New model: create it first (with the file's price as its
          // starting price, status stays as imported), then schedule.
          // Existing model: only schedule, current price untouched.
          final existing = provider.models
              .where((m) => m.key == row.model.key && !m.isDeleted)
              .toList();
          String modelId;
          if (existing.isEmpty) {
            final kind = await _prices.upsertByKey(row.model,
                byName: provider.profile?.name ?? '');
            if (kind == 'new') newCount++;
            modelId = provider.models
                .firstWhere((m) => m.key == row.model.key)
                .id;
          } else {
            modelId = existing.first.id;
            updatedCount++;
          }
          await _prices.schedulePrice(
            modelId: modelId,
            dp: row.model.dp,
            rp: row.model.rp,
            mrp: row.model.mrp,
            effectiveFrom: row.effectiveFrom!,
            note: 'Import: ${_fileName ?? ''}',
          );
          scheduledCount++;
          continue;
        }
        final kind = await _prices.upsertByKey(row.model,
            byName: provider.profile?.name ?? '');
        if (kind == 'new') {
          newCount++;
        } else {
          updatedCount++;
        }
      } catch (e) {
        errors.add('লাইন ${row.sourceLine}: $e');
      }
    }
    await _prices.saveImportLog(
      fileName: _fileName ?? '',
      brand: preview.detectedBrand,
      totalRows: preview.rows.length,
      newCount: newCount,
      updatedCount: updatedCount,
      errors: errors,
    );
    await NotificationService().createImportNotification(
      fileName: _fileName ?? '',
      newCount: newCount,
      updatedCount: updatedCount,
      scheduledCount: scheduledCount,
      byName: provider.profile?.name ?? '',
    );
    await AuditService().log(
      action: 'import',
      entityType: 'file',
      entityId: _fileName ?? '',
      userName: provider.profile?.name ?? '',
      details: {
        'file_name': _fileName ?? '',
        'new': newCount,
        'updated': updatedCount,
        'scheduled': scheduledCount,
        'errors': errors.length,
      },
    );
    await provider.refresh();
    setState(() {
      _busy = false;
      _info = 'Import শেষ: $newCount নতুন, $updatedCount আপডেট'
          '${scheduledCount > 0 ? ', $scheduledCount কার্যকর তারিখে রাখা হয়েছে' : ''}, ${errors.length} ভুল';
      _preview = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Import — Excel (.xlsx) / CSV',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Text(
            'কোম্পানির ফাইলে Brand কলাম না থাকলেও চলবে — ফাইলের নাম থেকে ব্র্যান্ড ধরা হবে, চাইলে নিচে ব্র্যান্ড বেছে দিন। সব শিট পড়া হবে। Effective From / কার্যকর তারিখ কলাম থাকলে ভবিষ্যতের তারিখের দাম কার্যকর তারিখে রাখা হবে, এখনকার দাম বদলাবে না।'),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          value: _manualBrand.isEmpty ? null : _manualBrand,
          hint: const Text('ব্র্যান্ড (ঐচ্ছিক — ফাইলের নামে না থাকলে বেছে দিন)'),
          items: AppConfig.brands
              .map((b) => DropdownMenuItem(value: b, child: Text(b)))
              .toList(),
          onChanged: (v) => setState(() => _manualBrand = v ?? ''),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : _pickFile,
              icon: const Icon(Icons.upload_file),
              label: const Text('ফাইল বেছে নিন'),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: _busy ? null : _loadSeed,
              child: const Text('Seed CSV (127 rows)'),
            ),
          ],
        ),
        if (_fileName != null) ...[
          const SizedBox(height: 8),
          Text('ফাইল: $_fileName'),
        ],
        if (_info != null) ...[
          const SizedBox(height: 8),
          Text(_info!, style: const TextStyle(color: Colors.green)),
        ],
        if (preview != null) ...[
          const SizedBox(height: 16),
          if (preview.detectedBrand.isNotEmpty)
            Text('ধরা ব্র্যান্ড: ${preview.detectedBrand}'),
          for (final n in preview.sheetNotes)
            Text(n, style: const TextStyle(color: Colors.orange)),
          Text(
              'Preview: ${preview.newRows.length} নতুন • ${preview.updateRows.length} আপডেট • ${preview.scheduledRows.length} কার্যকর তারিখে • ${preview.errorRows.length} ভুল'),
          for (final r in preview.errorRows)
            ListTile(
              leading: const Icon(Icons.error, color: Colors.red),
              title: Text('${r.model.brand} ${r.model.model} ${r.model.variant}'),
              subtitle: Text('লাইন ${r.sourceLine}: ${r.error}'),
            ),
          for (final r in [...preview.newRows, ...preview.updateRows])
            ListTile(
              leading: Icon(
                  r.isUpdate ? Icons.update : Icons.add_circle,
                  color: r.isUpdate ? Colors.blue : Colors.green),
              title: Text(
                  '${r.model.brand} ${r.model.model} ${r.model.variant}'),
              subtitle: Text(
                  'DP ${r.model.dp} • RP ${r.model.rp} • MRP ${r.model.mrp}'
                  '${r.mrpAssumed ? ' — MRP = RP ধরা হয়েছে' : ''}'
                  '${r.isScheduled && r.effectiveFrom != null ? ' — কার্যকর: ${r.effectiveFrom!.day}-${r.effectiveFrom!.month}-${r.effectiveFrom!.year}' : ''}'),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _applyImport,
            child: Text(_busy
                ? 'Import হচ্ছে...'
                : 'Confirm Import (${preview.newRows.length + preview.updateRows.length} rows)'),
          ),
        ],
        const SizedBox(height: 16),
        const Text('Import লগ',
            style: TextStyle(fontWeight: FontWeight.bold)),
        FutureBuilder(
          future: _prices.fetchImportLogs(),
          builder: (ctx, snap) {
            final logs = snap.data ?? [];
            if (logs.isEmpty) return const Text('এখনো কোনো Import হয়নি');
            return Column(
              children: logs
                  .map((l) => ListTile(
                        title: Text(l.fileName),
                        subtitle: Text(
                            'মোট ${l.totalRows} • নতুন ${l.newCount} • আপডেট ${l.updatedCount} • ভুল ${l.errorCount}'),
                      ))
                  .toList(),
            );
          },
        ),
      ],
    );
  }
}
