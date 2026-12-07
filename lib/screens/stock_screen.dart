import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../models/price_model.dart';
import '../models/stock_item.dart';
import '../providers/app_provider.dart';
import '../services/audit_service.dart';
import '../services/notification_service.dart';
import '../services/price_service.dart';
import '../services/stock_import_service.dart';
import '../services/stock_service.dart';

/// Stock screen (staff only): per-model stock, values, low-stock
/// badges, manual adjust, history, and Troyee stock Import.
///
/// Troyee has no API — Import is a FILE import of the Troyee
/// "Stock Summary (Groupwise) — Closing" report (.xlsx / .csv).
/// A .xls file cannot be read by the excel package: picking one
/// shows a clear message (open in Excel, Save As .xlsx).
/// Import writes the Closing snapshot (replaces qty, does not add).
class StockScreen extends StatefulWidget {
  const StockScreen({super.key});
  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  final _stock = StockService();
  final _importer = StockImportService();
  final _prices = PriceService();
  String _search = '';
  String _brandFilter = 'সব';
  bool _lowOnly = false;

  // --- Stock import state ---
  StockImportPreview? _preview;
  String? _fileName;
  String _location = 'Main Location';
  bool _busy = false;
  String? _info;
  final Map<int, String?> _mapped = {}; // preview row index -> model id

  String _fmt(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);

  Future<void> _pickStockFile() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv', 'xls'],
      withData: true,
    );
    if (result == null || result.files.single.bytes == null) return;
    final file = result.files.single;
    setState(() {
      _busy = true;
      _info = null;
      _fileName = file.name;
      _mapped.clear();
    });
    try {
      final bytes = file.bytes!;
      final preview = file.extension == 'csv'
          ? _importer.parseCsv(bytes,
              fileName: file.name, location: _location)
          : _importer.parseExcel(bytes,
              fileName: file.name, location: _location);
      final provider = context.read<AppProvider>();
      setState(() => _preview =
          _importer.markMatches(preview, provider.models));
    } catch (e) {
      setState(() => _info = e.toString());
    } finally {
      setState(() => _busy = false);
    }
  }

  /// Unmatched row -> create the model first (DP/RP/MRP asked here,
  /// DP prefilled with the Troyee Rate), then map the row to it.
  /// Brand unknown (file name had no brand) -> refuse: guessing a
  /// brand would put the model in the wrong brand's list.
  Future<void> _createModelForRow(int index, StockImportRow row) async {
    if (row.brand.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'ব্র্যান্ড বোঝা যায়নি — ফাইলের নামে ব্র্যান্ড লিখুন (যেমন Honor_Stock.xlsx) বা Import-এর সময় ব্র্যান্ড বেছে দিন')));
      return;
    }
    final dpCtrl = TextEditingController(text: _fmt(row.rate));
    final rpCtrl = TextEditingController(text: _fmt(row.rate));
    final mrpCtrl = TextEditingController(text: _fmt(row.rate));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('নতুন মডেল: ${row.rawName}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
                'এই মডেল প্রাইস বুকে নেই। DP / RP / MRP লিখে মডেলটি তৈরি করুন — তারপর স্টক মিলবে। DP-তে Troyee Rate বসানো আছে।'),
            TextField(
                controller: dpCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'DP')),
            TextField(
                controller: rpCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'RP')),
            TextField(
                controller: mrpCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'MRP')),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('বাতিল')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('তৈরি করুন')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final dp = double.tryParse(dpCtrl.text.trim());
    final rp = double.tryParse(rpCtrl.text.trim());
    final mrp = double.tryParse(mrpCtrl.text.trim());
    if (dp == null || rp == null || mrp == null || !(dp <= rp && rp <= mrp)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('DP <= RP <= MRP হতে হবে, সব সংখ্যা হতে হবে')));
      return;
    }
    try {
      final provider = context.read<AppProvider>();
      final created = await _prices.addModel(
        PriceModel(
          id: '',
          brand: row.brand,
          model: row.model,
          variant: row.variant,
          dp: dp,
          rp: rp,
          mrp: mrp,
          note: 'স্টক Import থেকে তৈরি',
        ),
        byName: provider.profile?.name ?? '',
      );
      await provider.refresh();
      setState(() => _mapped[index] = created.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('মডেল তৈরি হয়নি: $e')));
      }
    }
  }

  Future<void> _applyStockImport() async {
    final preview = _preview;
    if (preview == null) return;
    setState(() => _busy = true);
    var applied = 0;
    var skipped = 0;
    final provider = context.read<AppProvider>();
    for (var i = 0; i < preview.rows.length; i++) {
      final row = preview.rows[i];
      if (row.hasError) {
        skipped++;
        continue;
      }
      final modelId = row.matchedModelId ?? _mapped[i];
      if (modelId == null) {
        skipped++;
        continue;
      }
      try {
        await _stock.setStock(
          modelId: modelId,
          qty: row.qty,
          location: row.location,
          reason: 'import',
          reference: _fileName ?? '',
          byName: provider.profile?.name ?? '',
        );
        applied++;
      } catch (_) {
        skipped++;
      }
    }
    await AuditService().log(
      action: 'stock_import',
      entityType: 'file',
      entityId: _fileName ?? '',
      userName: provider.profile?.name ?? '',
      details: {'file_name': _fileName ?? '', 'applied': applied, 'skipped': skipped},
    );
    try {
      await NotificationService().create(
        title: 'স্টক Import শেষ: ${_fileName ?? ''}',
        body: '$applied মডেলের স্টক বসেছে, $skipped বাদ গেছে।',
        roleTarget: 'manager',
        type: 'import',
      );
    } catch (_) {}
    await provider.refreshStock();
    setState(() {
      _busy = false;
      _info = 'স্টক Import শেষ: $applied বসেছে, $skipped বাদ গেছে';
      _preview = null;
      _mapped.clear();
    });
  }

  Future<void> _adjustDialog(StockItem item) async {
    final qtyCtrl = TextEditingController();
    String reason = 'adjustment';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('স্টক সমন্বয়: ${item.label}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('এখন আছে: ${item.qty} পিস (${item.location})'),
              TextField(
                controller: qtyCtrl,
                keyboardType: const TextInputType.numberWithOptions(signed: true),
                decoration: const InputDecoration(
                    labelText: 'পরিবর্তন (+/- সংখ্যা, যেমন +10 বা -3)'),
              ),
              DropdownButtonFormField<String>(
                value: reason,
                items: const [
                  DropdownMenuItem(value: 'purchase', child: Text('কেনা')),
                  DropdownMenuItem(value: 'sale', child: Text('বিক্রি')),
                  DropdownMenuItem(value: 'return', child: Text('ফেরত')),
                  DropdownMenuItem(value: 'adjustment', child: Text('সমন্বয়')),
                ],
                onChanged: (v) => setS(() => reason = v ?? 'adjustment'),
                decoration: const InputDecoration(labelText: 'কারণ'),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('বাতিল')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('সেভ করুন')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final delta = int.tryParse(qtyCtrl.text.trim());
    if (delta == null || delta == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('0 ছাড়া সংখ্যা লিখুন (যেমন +10 বা -3)')));
      return;
    }
    try {
      final provider = context.read<AppProvider>();
      await _stock.adjustStock(
        modelId: item.modelId,
        delta: delta,
        location: item.location,
        reason: reason,
        byName: provider.profile?.name ?? '',
      );
      await provider.refreshStock();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('সমন্বয় হয়নি: $e')));
      }
    }
  }

  Future<void> _historyDialog(StockItem item) async {
    final history = await _stock.historyFor(item.modelId);
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('স্টক ইতিহাস: ${item.label}'),
        content: SizedBox(
          width: double.maxFinite,
          child: history.isEmpty
              ? const Text('এখনো কোনো পরিবর্তন হয়নি')
              : ListView(
                  shrinkWrap: true,
                  children: history
                      .map((h) => ListTile(
                            title: Text(
                                '${h.qtyBefore} → ${h.qtyAfter} পিস (${h.change >= 0 ? '+' : ''}${h.change})'),
                            subtitle: Text(
                                '${h.reasonLabel}${h.reference.isEmpty ? '' : ' — ${h.reference}'} • ${h.createdAt == null ? '' : '${h.createdAt!.day}-${h.createdAt!.month}-${h.createdAt!.year}'}'),
                          ))
                      .toList(),
                ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('বন্ধ করুন')),
        ],
      ),
    );
  }

  Future<void> _thresholdDialog(StockItem item) async {
    final ctrl = TextEditingController(text: '${item.lowThreshold}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('কম স্টকের সীমা: ${item.label}'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          decoration:
              const InputDecoration(labelText: 'এই সংখ্যার নিচে গেলে কম স্টক'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('বাতিল')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('সেভ করুন')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final v = int.tryParse(ctrl.text.trim());
    if (v == null || v < 0) return;
    await _stock.setLowThreshold(
        modelId: item.modelId, threshold: v, location: item.location);
    await context.read<AppProvider>().refreshStock();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final summary = p.stockSummary;
    var list = p.stockItems;
    if (_brandFilter != 'সব') {
      list = list.where((s) => s.brand == _brandFilter).toList();
    }
    if (_lowOnly) list = list.where((s) => s.isLow).toList();
    if (_search.trim().isNotEmpty) {
      final q = _search.trim().toLowerCase();
      list = list
          .where((s) =>
              s.label.toLowerCase().contains(q) ||
              s.brand.toLowerCase().contains(q))
          .toList();
    }
    final preview = _preview;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('স্টক (Troyee লিংক)',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Text(
            'Troyee-র কোনো API নেই — লিংক মানে ফাইল Import। Troyee থেকে Stock Summary (Closing) রিপোর্ট .xlsx / CSV নিয়ে Import করুন। .xls ফাইল সরাসরি চলবে না — Excel-এ খুলে .xlsx হিসেবে Save করুন। Import-এ বর্তমান সংখ্যা বসে (যোগ হয় না)।'),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('মোট স্টক: ${summary.totalQty} পিস',
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.bold)),
                Text('মোট DP মূল্য: ${_fmt(summary.totalDpValue)} টাকা'),
                Text('মোট MRP মূল্য: ${_fmt(summary.totalMrpValue)} টাকা'),
                Text(
                    'সম্ভাব্য লাভ (MRP - DP): ${_fmt(summary.potentialProfit)} টাকা'),
                Text('কম স্টক: ${summary.lowCount} মডেল',
                    style: TextStyle(
                        color: summary.lowCount > 0
                            ? Colors.red
                            : Colors.green,
                        fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                decoration: const InputDecoration(
                    labelText: 'খুঁজুন (মডেল / ব্র্যান্ড)',
                    prefixIcon: Icon(Icons.search)),
                onChanged: (v) => setState(() => _search = v),
              ),
            ),
            const SizedBox(width: 8),
            DropdownButton<String>(
              value: _brandFilter,
              items: ['সব', ...AppConfig.brands]
                  .map((b) => DropdownMenuItem(value: b, child: Text(b)))
                  .toList(),
              onChanged: (v) => setState(() => _brandFilter = v ?? 'সব'),
            ),
          ],
        ),
        Row(
          children: [
            FilterChip(
              label: const Text('শুধু কম স্টক'),
              selected: _lowOnly,
              onSelected: (v) => setState(() => _lowOnly = v),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: _busy ? null : _pickStockFile,
              icon: const Icon(Icons.upload_file),
              label: const Text('স্টক Import'),
            ),
          ],
        ),
        if (_fileName != null) Text('ফাইল: $_fileName'),
        if (_info != null) ...[
          const SizedBox(height: 8),
          Text(_info!, style: const TextStyle(color: Colors.green)),
        ],
        if (preview != null) ...[
          const SizedBox(height: 12),
          for (final n in preview.sheetNotes)
            Text(n, style: const TextStyle(color: Colors.orange)),
          Text(
              'Preview: ${preview.matchedRows.length} মিলেছে • ${preview.ambiguousRows.length} অস্পষ্ট • ${preview.unmatchedRows.length} মেলেনি • ${preview.errorRows.length} ভুল'),
          for (var i = 0; i < preview.rows.length; i++)
            _stockRowTile(preview.rows[i], i),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy ? null : _applyStockImport,
            child: Text(_busy
                ? 'Import হচ্ছে...'
                : 'Confirm Stock Import'),
          ),
        ],
        const SizedBox(height: 16),
        if (list.isEmpty)
          const Text('কোনো স্টক নেই — উপরে স্টক Import করুন, বা মডেলের স্টক হাতে বসান।'),
        for (final item in list)
          Card(
            child: ListTile(
              leading: item.isLow
                  ? const Icon(Icons.warning, color: Colors.red)
                  : const Icon(Icons.inventory_2),
              title: Text(item.label),
              subtitle: Text(
                  '${item.location} • DP মূল্য ${_fmt(item.dpValue)} • MRP মূল্য ${_fmt(item.mrpValue)}'
                  '${item.isLow ? ' • কম স্টক!' : ''}'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${item.qty} পিস',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                  PopupMenuButton<String>(
                    onSelected: (v) {
                      if (v == 'adjust') _adjustDialog(item);
                      if (v == 'history') _historyDialog(item);
                      if (v == 'threshold') _thresholdDialog(item);
                    },
                    itemBuilder: (ctx) => const [
                      PopupMenuItem(
                          value: 'adjust', child: Text('স্টক সমন্বয়')),
                      PopupMenuItem(
                          value: 'history', child: Text('ইতিহাস দেখুন')),
                      PopupMenuItem(
                          value: 'threshold',
                          child: Text('কম স্টকের সীমা বদলান')),
                    ],
                  ),
                ],
              ),
              onTap: () => _adjustDialog(item),
            ),
          ),
        const Text(
            'ট্যাপ = স্টক সমন্বয়। মেনু (⋮) থেকে ইতিহাস দেখা যায় আর কম স্টকের সীমা বদলানো যায়।',
            style: TextStyle(fontSize: 12, color: Colors.grey)),
      ],
    );
  }

  Widget _stockRowTile(StockImportRow row, int index) {
    final provider = context.read<AppProvider>();
    if (row.hasError) {
      return ListTile(
        leading: const Icon(Icons.error, color: Colors.red),
        title: Text(row.rawName),
        subtitle: Text('লাইন ${row.sourceLine}: ${row.error}'),
      );
    }
    if (row.isMatched) {
      final model = provider.models.firstWhere(
          (m) => m.id == row.matchedModelId,
          orElse: () => PriceModel(
              id: '', brand: '', model: row.model, dp: 0, rp: 0, mrp: 0));
      return ListTile(
        leading: const Icon(Icons.check_circle, color: Colors.green),
        title: Text('${row.rawName} → ${model.brand} ${model.model} ${model.variant}'),
        subtitle: Text(
            '${row.qty} পিস • Rate ${_fmt(row.rate)}${row.group.isEmpty ? '' : ' • ${row.group}'}'),
      );
    }
    // Ambiguous or unmatched: user picks a model, or creates one.
    final options = <DropdownMenuItem<String>>[
      for (final c in row.candidates)
        DropdownMenuItem(
            value: c.id, child: Text('${c.brand} ${c.model} ${c.variant}')),
      const DropdownMenuItem(
          value: '__new__', child: Text('＋ নতুন মডেল তৈরি করুন')),
    ];
    return ListTile(
      leading: Icon(
          row.isAmbiguous ? Icons.help : Icons.link_off,
          color: Colors.orange),
      title: Text(row.rawName),
      subtitle: Text(
          '${row.qty} পিস • Rate ${_fmt(row.rate)} • ${row.isAmbiguous ? 'একাধিক মডেল মিলেছে — বেছে দিন' : 'মেলেনি — মডেল বেছে দিন বা নতুন তৈরি করুন'}'),
      trailing: SizedBox(
        width: 180,
        child: DropdownButton<String>(
          value: _mapped[index],
          hint: const Text('মডেল বেছে দিন'),
          isExpanded: true,
          items: options,
          onChanged: (v) {
            if (v == '__new__') {
              _createModelForRow(index, row);
            } else {
              setState(() => _mapped[index] = v);
            }
          },
        ),
      ),
    );
  }
}
