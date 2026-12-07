import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../models/offer.dart';
import '../providers/app_provider.dart';
import '../widgets/model_card.dart';

/// Offer / Scheme Manager.
/// Retailers see active offers read-only. Owner/manager can add, edit,
/// deactivate/reactivate, and (owner only) permanently delete.
/// A scheme applies to one model, one brand, or all models.
class OffersScreen extends StatefulWidget {
  const OffersScreen({super.key});
  @override
  State<OffersScreen> createState() => _OffersScreenState();
}

class _OffersScreenState extends State<OffersScreen> {
  bool _showExpired = false;
  bool _loading = true;
  List<Offer> _offers = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list =
        await context.read<AppProvider>().allOffers(includeInactive: true);
    if (mounted) setState(() {
      _offers = list;
      _loading = false;
    });
  }

  String _date(DateTime? d) =>
      d == null ? '—' : DateFormat('dd-MM-yyyy').format(d);

  String _scope(Offer o) {
    if (o.modelId != null && o.modelId!.isNotEmpty) {
      return o.modelName.isEmpty ? 'মডেল' : '${o.modelName} ${o.variant}';
    }
    if (o.brand != null && o.brand!.isNotEmpty) return '${o.brand} ব্র্যান্ড';
    return 'সব মডেল';
  }

  Future<void> _openForm({Offer? existing}) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _OfferFormDialog(existing: existing),
    );
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final today = DateTime.now();
    final visible = _offers.where((o) {
      if (_showExpired) return !o.isActive || o.isExpired;
      return o.isValidOn(today);
    }).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('অফার / স্কিম')),
      floatingActionButton: p.canEdit
          ? FloatingActionButton(
              onPressed: () => _openForm(),
              tooltip: 'নতুন অফার',
              child: const Icon(Icons.add),
            )
          : null,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                FilterChip(
                  label: const Text('চলমান'),
                  selected: !_showExpired,
                  onSelected: (_) => setState(() => _showExpired = false),
                ),
                const SizedBox(width: 8),
                FilterChip(
                  label: const Text('বন্ধ / মেয়াদ শেষ'),
                  selected: _showExpired,
                  onSelected: (_) => setState(() => _showExpired = true),
                ),
              ],
            ),
          ),
          if (_loading) const LinearProgressIndicator(),
          Expanded(
            child: visible.isEmpty
                ? const Center(child: Text('কোনো অফার পাওয়া যায়নি'))
                : ListView.builder(
                    itemCount: visible.length,
                    itemBuilder: (ctx, i) {
                      final o = visible[i];
                      return Card(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        child: ListTile(
                          leading: const Icon(Icons.local_offer,
                              color: Colors.amber),
                          title: Text(
                              o.title.isEmpty ? o.shortText : o.title,
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text(
                            '${o.typeLabel}: ${o.shortText}\n'
                            'প্রযোজ্য: ${_scope(o)}\n'
                            'মেয়াদ: ${_date(o.validFrom)} — ${_date(o.validTo)}'
                            '${o.note.isEmpty ? '' : '\n${o.note}'}',
                          ),
                          isThreeLine: true,
                          trailing: p.canEdit
                              ? PopupMenuButton<String>(
                                  onSelected: (v) async {
                                    if (v == 'edit') {
                                      await _openForm(existing: o);
                                    } else if (v == 'toggle') {
                                      if (o.isActive) {
                                        await p.deactivateOffer(o.id);
                                      } else {
                                        await p.reactivateOffer(o.id);
                                      }
                                      await _load();
                                    } else if (v == 'delete') {
                                      final ok = await confirmDialog(
                                        context,
                                        title: 'অফার মুছবেন?',
                                        message: '${o.title} স্থায়ীভাবে মুছে যাবে।',
                                      );
                                      if (ok == true) {
                                        if (p.role.name == 'owner') {
                                          await p.deleteOffer(o.id);
                                          await _load();
                                        } else if (context.mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(const SnackBar(
                                                  content: Text(
                                                      'স্থায়ী ডিলিট শুধু মালিক করতে পারে')));
                                        }
                                      }
                                    }
                                  },
                                  itemBuilder: (_) => [
                                    const PopupMenuItem(
                                        value: 'edit',
                                        child: Text('সম্পাদনা')),
                                    PopupMenuItem(
                                        value: 'toggle',
                                        child: Text(o.isActive
                                            ? 'বন্ধ করুন'
                                            : 'আবার চালু করুন')),
                                    const PopupMenuItem(
                                        value: 'delete',
                                        child: Text('স্থায়ীভাবে মুছুন')),
                                  ],
                                )
                              : null,
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Add / edit offer form. Type-specific fields appear per type.
class _OfferFormDialog extends StatefulWidget {
  final Offer? existing;
  const _OfferFormDialog({this.existing});
  @override
  State<_OfferFormDialog> createState() => _OfferFormDialogState();
}

class _OfferFormDialogState extends State<_OfferFormDialog> {
  final _title = TextEditingController();
  final _value = TextEditingController();
  final _buy = TextEditingController();
  final _get = TextEditingController();
  final _note = TextEditingController();
  String _type = 'percent_discount';
  String _scope = 'all'; // all | brand | model
  String? _brand;
  String? _modelId;
  DateTime? _from;
  DateTime? _to;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _title.text = e.title;
      _value.text = e.value % 1 == 0
          ? e.value.toInt().toString()
          : e.value.toString();
      _buy.text = e.buyQty == 0 ? '' : '${e.buyQty}';
      _get.text = e.getQty == 0 ? '' : '${e.getQty}';
      _note.text = e.note;
      _type = e.type;
      _from = e.validFrom;
      _to = e.validTo;
      if (e.modelId != null && e.modelId!.isNotEmpty) {
        _scope = 'model';
        _modelId = e.modelId;
      } else if (e.brand != null && e.brand!.isNotEmpty) {
        _scope = 'brand';
        _brand = e.brand;
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _value.dispose();
    _buy.dispose();
    _get.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate(bool isFrom) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: (isFrom ? _from : _to) ?? DateTime.now(),
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) {
      setState(() {
        if (isFrom) {
          _from = picked;
        } else {
          _to = picked;
        }
      });
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final provider = context.read<AppProvider>();
      final offer = Offer(
        id: widget.existing?.id ?? '',
        brand: _scope == 'brand' ? _brand : null,
        modelId: _scope == 'model' ? _modelId : null,
        title: _title.text.trim(),
        type: _type,
        value: double.tryParse(_value.text.trim()) ?? 0,
        buyQty: int.tryParse(_buy.text.trim()) ?? 0,
        getQty: int.tryParse(_get.text.trim()) ?? 0,
        validFrom: _from,
        validTo: _to,
        isActive: widget.existing?.isActive ?? true,
        note: _note.text.trim(),
      );
      if (widget.existing == null) {
        await provider.addOffer(offer);
      } else {
        await provider.updateOffer(offer);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final models = provider.models.where((m) => !m.isDeleted).toList();
    return AlertDialog(
      title: Text(widget.existing == null ? 'নতুন অফার' : 'অফার সম্পাদনা'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: _title,
                decoration:
                    const InputDecoration(labelText: 'অফারের নাম (যেমন: ঈদ অফার)')),
            DropdownButtonFormField<String>(
              value: _type,
              decoration: const InputDecoration(labelText: 'অফারের ধরন'),
              items: Offer.typeLabels.entries
                  .map((e) =>
                      DropdownMenuItem(value: e.key, child: Text(e.value)))
                  .toList(),
              onChanged: (v) => setState(() => _type = v ?? 'percent_discount'),
            ),
            if (_type == 'percent_discount')
              TextField(
                  controller: _value,
                  keyboardType: TextInputType.number,
                  decoration:
                      const InputDecoration(labelText: 'ছাড় % (1–99)')),
            if (_type == 'flat_discount' || _type == 'cashback')
              TextField(
                  controller: _value,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                      labelText: _type == 'cashback'
                          ? 'ক্যাশব্যাক (টাকা)'
                          : 'ছাড় (টাকা)')),
            if (_type == 'buy_x_get_y')
              Row(
                children: [
                  Expanded(
                      child: TextField(
                          controller: _buy,
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: 'কিনলে (টি)'))),
                  const SizedBox(width: 8),
                  Expanded(
                      child: TextField(
                          controller: _get,
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: 'ফ্রি (টি)'))),
                ],
              ),
            DropdownButtonFormField<String>(
              value: _scope,
              decoration: const InputDecoration(labelText: 'কার জন্য প্রযোজ্য'),
              items: const [
                DropdownMenuItem(value: 'all', child: Text('সব মডেল')),
                DropdownMenuItem(value: 'brand', child: Text('এক ব্র্যান্ড')),
                DropdownMenuItem(value: 'model', child: Text('এক মডেল')),
              ],
              onChanged: (v) => setState(() => _scope = v ?? 'all'),
            ),
            if (_scope == 'brand')
              DropdownButtonFormField<String>(
                value: _brand,
                decoration: const InputDecoration(labelText: 'ব্র্যান্ড'),
                items: AppConfig.brands
                    .map((b) => DropdownMenuItem(value: b, child: Text(b)))
                    .toList(),
                onChanged: (v) => setState(() => _brand = v),
              ),
            if (_scope == 'model')
              DropdownButtonFormField<String>(
                // The saved model may have been deleted since — fall
                // back to null instead of crashing the dropdown.
                value: models.any((m) => m.id == _modelId) ? _modelId : null,
                decoration: const InputDecoration(labelText: 'মডেল'),
                items: models
                    .map((m) => DropdownMenuItem(
                        value: m.id,
                        child: Text('${m.brand} ${m.model} ${m.variant}')))
                    .toList(),
                onChanged: (v) => setState(() => _modelId = v),
              ),
            Row(
              children: [
                Expanded(
                    child: TextButton(
                        onPressed: () => _pickDate(true),
                        child: Text(_from == null
                            ? 'শুরু (ঐচ্ছিক)'
                            : 'শুরু: ${_from!.day}-${_from!.month}-${_from!.year}'))),
                Expanded(
                    child: TextButton(
                        onPressed: () => _pickDate(false),
                        child: Text(_to == null
                            ? 'শেষ (ঐচ্ছিক)'
                            : 'শেষ: ${_to!.day}-${_to!.month}-${_to!.year}'))),
              ],
            ),
            TextField(
                controller: _note,
                decoration:
                    const InputDecoration(labelText: 'নোট (উপহারের নাম ইত্যাদি)')),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('বাতিল')),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_busy ? 'সেভ হচ্ছে...' : 'সেভ করুন'),
        ),
      ],
    );
  }
}
