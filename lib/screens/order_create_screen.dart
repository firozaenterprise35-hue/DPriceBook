import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/order.dart';
import '../models/price_model.dart';
import '../providers/app_provider.dart';
import '../services/order_service.dart';
import '../services/stock_service.dart';

/// Create a new order: pick a retailer, add models with a qty picker
/// (available stock is shown), live totals, then save as pending.
/// Line RP is the model's RP after today's active offer.
class OrderCreateScreen extends StatefulWidget {
  const OrderCreateScreen({super.key});
  @override
  State<OrderCreateScreen> createState() => _OrderCreateScreenState();
}

class _OrderCreateScreenState extends State<OrderCreateScreen> {
  final _orders = OrderService();
  final _stock = StockService();
  String? _retailerId;
  final List<OrderDraftItem> _items = [];
  final _discountCtrl = TextEditingController(text: '0');
  final _noteCtrl = TextEditingController();
  Map<String, int> _available = {};
  bool _busy = false;
  bool _loadingStock = false;

  String _fmt(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);

  Future<void> _loadAvailable() async {
    setState(() => _loadingStock = true);
    final map = <String, int>{};
    for (final m in context.read<AppProvider>().models) {
      try {
        map[m.id] = await _stock.availableQty(m.id);
      } catch (_) {
        map[m.id] = 0;
      }
    }
    if (mounted) setState(() {
      _available = map;
      _loadingStock = false;
    });
  }

  double get _itemsTotal =>
      _items.fold(0.0, (s, i) => s + i.lineTotal);
  double get _discount => double.tryParse(_discountCtrl.text.trim()) ?? 0;

  Future<void> _pickModel() async {
    final provider = context.read<AppProvider>();
    final models = provider.models.where((m) => !m.isDeleted).toList();
    final picked = await showDialog<PriceModel>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('মডেল বেছে নিন'),
        content: SizedBox(
          width: double.maxFinite,
          height: 400,
          child: ListView(
            children: models.map((m) {
              final avail = _available[m.id] ?? 0;
              final effRp = provider.effectiveRp(m);
              return ListTile(
                title: Text('${m.brand} ${m.model} ${m.variant}'),
                subtitle: Text(
                    'RP ${_fmt(effRp)} • MRP ${_fmt(m.mrp)} • পাওয়া যাবে $avail পিস'),
                enabled: avail > 0 &&
                    !_items.any((i) => i.modelId == m.id),
                onTap: () => Navigator.pop(ctx, m),
              );
            }).toList(),
          ),
        ),
      ),
    );
    if (picked == null) return;
    final effRp = provider.effectiveRp(picked);
    setState(() => _items.add(OrderDraftItem(
          modelId: picked.id,
          label:
              '${picked.brand} ${picked.model} ${picked.variant}',
          rp: effRp,
          mrp: picked.mrp,
          qty: 1,
        )));
  }

  Future<void> _save() async {
    if (_retailerId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('রিটেইলার বেছে নিন')));
      return;
    }
    if (_items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('অন্তত 1টি মডেল যোগ করুন')));
      return;
    }
    setState(() => _busy = true);
    try {
      final provider = context.read<AppProvider>();
      await _orders.createOrder(
        retailerId: _retailerId!,
        items: _items,
        discount: _discount,
        note: _noteCtrl.text.trim(),
        byName: provider.profile?.name ?? '',
      );
      await provider.refreshOrders();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('অর্ডার হয়নি: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadAvailable());
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final totalRp = _itemsTotal - _discount;
    return Scaffold(
      appBar: AppBar(title: const Text('নতুন অর্ডার')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButtonFormField<String>(
            value: _retailerId,
            hint: const Text('রিটেইলার বেছে নিন'),
            isExpanded: true,
            items: p.retailers
                .map((r) => DropdownMenuItem(
                    value: r.id, child: Text(r.displayName)))
                .toList(),
            onChanged: (v) => setState(() => _retailerId = v),
          ),
          if (p.retailers.isEmpty)
            const Text(
                'কোনো রিটেইলার নেই — আগে Retailers ট্যাব থেকে রিটেইলার যোগ করুন।'),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('মডেল',
                  style: TextStyle(fontWeight: FontWeight.bold)),
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _loadingStock ? null : _pickModel,
                icon: const Icon(Icons.add),
                label: const Text('মডেল যোগ করুন'),
              ),
            ],
          ),
          if (_loadingStock)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('স্টক দেখা হচ্ছে...'),
            ),
          for (final item in _items)
            Card(
              child: ListTile(
                title: Text(item.label),
                subtitle: Text(
                    'RP ${_fmt(item.rp)} • MRP ${_fmt(item.mrp)} • পাওয়া যাবে ${_available[item.modelId] ?? 0} পিস'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.remove),
                      onPressed: item.qty <= 1
                          ? null
                          : () => setState(() => item.qty--),
                    ),
                    Text('${item.qty}',
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    IconButton(
                      icon: const Icon(Icons.add),
                      onPressed: item.qty >=
                              (_available[item.modelId] ?? 0)
                          ? null
                          : () => setState(() => item.qty++),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete),
                      onPressed: () => setState(() => _items.remove(item)),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _discountCtrl,
            keyboardType: TextInputType.number,
            decoration:
                const InputDecoration(labelText: 'ছাড় (টাকা, না থাকলে 0)'),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            controller: _noteCtrl,
            decoration:
                const InputDecoration(labelText: 'নোট (ঐচ্ছিক)'),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('মোট RP: ${_fmt(_itemsTotal)} টাকা'),
                  if (_discount > 0)
                    Text('ছাড়: -${_fmt(_discount)} টাকা'),
                  Text(
                      'দিতে হবে: ${_fmt(totalRp < 0 ? 0 : totalRp)} টাকা',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                  const Text(
                      'এই অর্ডার প্রথমে "অপেক্ষায়" থাকবে। নিশ্চিত করলে স্টক রিজার্ভ হবে, ডেলিভারি দিলে স্টক কমবে আর বাকিতে যোগ হবে।'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(_busy ? 'সেভ হচ্ছে...' : 'অর্ডার সেভ করুন'),
          ),
        ],
      ),
    );
  }
}
