import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../models/price_model.dart';
import '../providers/app_provider.dart';

/// Add / edit / duplicate a model. Validation: DP <= RP <= MRP,
/// duplicate Brand+Model+Variant is rejected.
class ModelEditorScreen extends StatefulWidget {
  final PriceModel? existing;
  const ModelEditorScreen({super.key, this.existing});
  @override
  State<ModelEditorScreen> createState() => _ModelEditorScreenState();
}

class _ModelEditorScreenState extends State<ModelEditorScreen> {
  final _form = GlobalKey<FormState>();
  late String _brand;
  late TextEditingController _model;
  late TextEditingController _code;
  late TextEditingController _variant;
  late TextEditingController _color;
  late TextEditingController _dp;
  late TextEditingController _rp;
  late TextEditingController _mrp;
  late String _status;
  late TextEditingController _warranty;
  late TextEditingController _offer;
  late TextEditingController _note;
  bool _busy = false;
  String? _error;
  // Effective Date (future price): optional.
  DateTime? _effectiveDate;
  late TextEditingController _schedDp;
  late TextEditingController _schedRp;
  late TextEditingController _schedMrp;
  late TextEditingController _schedNote;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _brand = e?.brand ?? AppConfig.brands.first;
    _model = TextEditingController(text: e?.model ?? '');
    _code = TextEditingController(text: e?.code ?? '');
    _variant = TextEditingController(text: e?.variant ?? '');
    _color = TextEditingController(text: e?.color ?? '');
    _dp = TextEditingController(text: e == null ? '' : e.dp.toString());
    _rp = TextEditingController(text: e == null ? '' : e.rp.toString());
    _mrp = TextEditingController(text: e == null ? '' : e.mrp.toString());
    _status = e?.status ?? 'active';
    _warranty = TextEditingController(text: e?.warranty ?? '');
    _offer = TextEditingController(text: e?.offer ?? '');
    _note = TextEditingController(text: e?.note ?? '');
    _schedDp = TextEditingController();
    _schedRp = TextEditingController();
    _schedMrp = TextEditingController();
    _schedNote = TextEditingController();
  }

  @override
  void dispose() {
    _model.dispose();
    _code.dispose();
    _variant.dispose();
    _color.dispose();
    _dp.dispose();
    _rp.dispose();
    _mrp.dispose();
    _warranty.dispose();
    _offer.dispose();
    _note.dispose();
    _schedDp.dispose();
    _schedRp.dispose();
    _schedMrp.dispose();
    _schedNote.dispose();
    super.dispose();
  }

  Future<void> _pickEffectiveDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _effectiveDate ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 1, now.month, now.day),
      helpText: 'কার্যকর তারিখ বেছে নিন',
    );
    if (picked != null) {
      setState(() {
        _effectiveDate = picked;
        // Prefill scheduled prices with the current ones for editing.
        if (_schedDp.text.isEmpty) _schedDp.text = _dp.text;
        if (_schedRp.text.isEmpty) _schedRp.text = _rp.text;
        if (_schedMrp.text.isEmpty) _schedMrp.text = _mrp.text;
      });
    }
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final provider = context.read<AppProvider>();
    var dp = double.parse(_dp.text.trim());
    var rp = double.parse(_rp.text.trim());
    var mrp = double.parse(_mrp.text.trim());
    if (!(dp <= rp && rp <= mrp)) {
      setState(() => _error = 'DP, RP-র বেশি হতে পারবে না; RP, MRP-র বেশি হতে পারবে না');
      return;
    }
    // --- Effective Date (future price) ---
    // Future date: scheduled prices are saved separately and the
    // current price is NOT changed yet. Today/past date: the scheduled
    // prices become the current prices immediately.
    final eff = _effectiveDate;
    double? sDp;
    double? sRp;
    double? sMrp;
    var hasScheduled = false;
    if (eff != null &&
        (_schedDp.text.trim().isNotEmpty ||
            _schedRp.text.trim().isNotEmpty ||
            _schedMrp.text.trim().isNotEmpty)) {
      sDp = double.tryParse(_schedDp.text.trim());
      sRp = double.tryParse(_schedRp.text.trim());
      sMrp = double.tryParse(_schedMrp.text.trim());
      if (sDp == null || sRp == null || sMrp == null) {
        setState(() => _error = 'ভবিষ্যতের দামে সঠিক সংখ্যা দিন (DP / RP / MRP)');
        return;
      }
      if (!(sDp <= sRp && sRp <= sMrp)) {
        setState(() => _error =
            'ভবিষ্যতের দামেও DP <= RP <= MRP হতে হবে');
        return;
      }
      hasScheduled = true;
      final today = DateTime.now();
      final todayOnly = DateTime(today.year, today.month, today.day);
      if (!eff.isAfter(todayOnly)) {
        // Today or past: apply immediately as the current price.
        dp = sDp;
        rp = sRp;
        mrp = sMrp;
        hasScheduled = false;
      }
    }
    final candidate = PriceModel(
      id: widget.existing?.id ?? '',
      brand: _brand,
      model: _model.text.trim(),
      code: _code.text.trim(),
      variant: _variant.text.trim(),
      color: _color.text.trim(),
      dp: dp,
      rp: rp,
      mrp: mrp,
      status: _status,
      launchDate: widget.existing?.launchDate,
      warranty: _warranty.text.trim(),
      offer: _offer.text.trim(),
      note: _note.text.trim(),
    );
    final duplicate = provider.models.any((m) =>
        m.id != candidate.id && m.key == candidate.key && !m.isDeleted);
    if (duplicate) {
      setState(() => _error = 'এই ব্র্যান্ড + মডেল + ভ্যারিয়েন্ট আগেই আছে');
      return;
    }
    setState(() => _busy = true);
    try {
      if (widget.existing == null) {
        await provider.addModel(candidate);
      } else {
        await provider.updateModel(widget.existing!, candidate);
      }
      if (hasScheduled && eff != null) {
        final saved = provider.models.firstWhere(
          (m) => m.key == candidate.key && !m.isDeleted,
          orElse: () => candidate,
        );
        await provider.schedulePrice(
          modelId: saved.id,
          dp: sDp!,
          rp: sRp!,
          mrp: sMrp!,
          effectiveFrom: eff,
          note: _schedNote.text.trim(),
        );
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return Scaffold(
      appBar: AppBar(title: Text(isEdit ? 'মডেল সম্পাদনা' : 'নতুন মডেল')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<String>(
              value: _brand,
              decoration: const InputDecoration(labelText: 'ব্র্যান্ড'),
              items: AppConfig.brands
                  .map((b) => DropdownMenuItem(value: b, child: Text(b)))
                  .toList(),
              onChanged: (v) => setState(() => _brand = v ?? _brand),
            ),
            TextFormField(
                controller: _model,
                decoration: const InputDecoration(labelText: 'মডেলের নাম *'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'মডেলের নাম দিন' : null),
            TextFormField(controller: _code, decoration: const InputDecoration(labelText: 'কোড')),
            TextFormField(
                controller: _variant,
                decoration: const InputDecoration(labelText: 'ভ্যারিয়েন্ট (যেমন 4+64, 8+256)')),
            TextFormField(controller: _color, decoration: const InputDecoration(labelText: 'কালার')),
            TextFormField(
                controller: _dp,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'DP *'),
                validator: (v) => double.tryParse(v ?? '') == null ? 'সঠিক সংখ্যা দিন' : null),
            TextFormField(
                controller: _rp,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'RP *'),
                validator: (v) => double.tryParse(v ?? '') == null ? 'সঠিক সংখ্যা দিন' : null),
            TextFormField(
                controller: _mrp,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'MRP *'),
                validator: (v) => double.tryParse(v ?? '') == null ? 'সঠিক সংখ্যা দিন' : null),
            DropdownButtonFormField<String>(
              value: _status,
              decoration: const InputDecoration(labelText: 'স্ট্যাটাস'),
              items: AppConfig.statuses
                  .map((s) => DropdownMenuItem(
                      value: s, child: Text(AppConfig.statusLabels[s] ?? s)))
                  .toList(),
              onChanged: (v) => setState(() => _status = v ?? 'active'),
            ),
            TextFormField(controller: _warranty, decoration: const InputDecoration(labelText: 'ওয়ারেন্টি')),
            TextFormField(controller: _offer, decoration: const InputDecoration(labelText: 'অফার')),
            TextFormField(controller: _note, decoration: const InputDecoration(labelText: 'নোট')),
            const SizedBox(height: 16),
            const Divider(),
            const Text('ভবিষ্যতের দাম — কার্যকর তারিখ (ঐচ্ছিক)',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const Text(
                'ভবিষ্যতের তারিখ দিলে এই দাম এখন বদলাবে না — ওই তারিখে নিজে নিজে চালু হবে। আজকের বা গত তারিখ দিলে এখনই চালু হবে।'),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(_effectiveDate == null
                      ? 'কোনো তারিখ বেছে নেওয়া হয়নি'
                      : 'কার্যকর: ${_effectiveDate!.day}-${_effectiveDate!.month}-${_effectiveDate!.year}'),
                ),
                OutlinedButton(
                  onPressed: _pickEffectiveDate,
                  child: const Text('তারিখ বেছে নিন'),
                ),
                if (_effectiveDate != null)
                  IconButton(
                    icon: const Icon(Icons.clear),
                    tooltip: 'তারিখ বাদ দিন',
                    onPressed: () => setState(() {
                      _effectiveDate = null;
                      _schedDp.clear();
                      _schedRp.clear();
                      _schedMrp.clear();
                      _schedNote.clear();
                    }),
                  ),
              ],
            ),
            if (_effectiveDate != null) ...[
              TextFormField(
                  controller: _schedDp,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'ভবিষ্যতের DP')),
              TextFormField(
                  controller: _schedRp,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'ভবিষ্যতের RP')),
              TextFormField(
                  controller: _schedMrp,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'ভবিষ্যতের MRP')),
              TextFormField(
                  controller: _schedNote,
                  decoration: const InputDecoration(labelText: 'নোট (ঐচ্ছিক)')),
            ],
            const SizedBox(height: 12),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(_busy ? 'সেভ হচ্ছে...' : 'সেভ করুন'),
            ),
            if (isEdit) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () async {
                  // Duplicate as a new variant: same model, empty variant.
                  final provider = context.read<AppProvider>();
                  final copy = widget.existing!.copyWith(id: '', variant: '');
                  await provider.addModel(copy);
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('এই মডেল ডুপ্লিকেট করে নতুন ভ্যারিয়েন্ট বানান'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
