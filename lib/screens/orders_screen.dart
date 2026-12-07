import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/order.dart';
import '../providers/app_provider.dart';
import 'order_create_screen.dart';
import 'order_detail_screen.dart';

/// Order list: status filter + search by order no / shop.
/// Staff sees all orders; a retailer login sees only their own
/// (RLS on the orders table enforces it).
class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  String _statusFilter = 'সব';
  String _search = '';

  String _fmt(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    var list = p.orders;
    if (_statusFilter != 'সব') {
      list = list.where((o) => o.statusLabel == _statusFilter).toList();
    }
    if (_search.trim().isNotEmpty) {
      final q = _search.trim().toLowerCase();
      list = list
          .where((o) =>
              o.orderNo.toLowerCase().contains(q) ||
              o.shopName.toLowerCase().contains(q) ||
              o.retailerName.toLowerCase().contains(q))
          .toList();
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('অর্ডার',
                  style:
                      TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            if (p.canEdit)
              FilledButton.icon(
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => const OrderCreateScreen()),
                  );
                  if (mounted) await p.refreshOrders();
                },
                icon: const Icon(Icons.add),
                label: const Text('নতুন অর্ডার'),
              ),
          ],
        ),
        const Text(
            'অপেক্ষায় → নিশ্চিত (স্টক রিজার্ভ) → ডেলিভারি (স্টক কমে, বাকিতে যোগ হয়)। ডেলিভারি হওয়া অর্ডার বাতিল করা যায় না।'),
        const SizedBox(height: 12),
        TextField(
          decoration: const InputDecoration(
              labelText: 'খুঁজুন (অর্ডার নম্বর / দোকান)',
              prefixIcon: Icon(Icons.search)),
          onChanged: (v) => setState(() => _search = v),
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: _statusFilter,
          items: ['সব', ...ShopOrder.statusLabels.values]
              .map((s) => DropdownMenuItem(value: s, child: Text(s)))
              .toList(),
          onChanged: (v) => setState(() => _statusFilter = v ?? 'সব'),
          decoration: const InputDecoration(labelText: 'অবস্থা'),
        ),
        const SizedBox(height: 8),
        if (list.isEmpty) const Text('কোনো অর্ডার নেই।'),
        for (final o in list)
          Card(
            child: ListTile(
              leading: Icon(
                o.status == 'delivered'
                    ? Icons.check_circle
                    : o.status == 'cancelled'
                        ? Icons.cancel
                        : Icons.receipt_long,
                color: o.status == 'delivered'
                    ? Colors.green
                    : o.status == 'cancelled'
                        ? Colors.red
                        : Colors.blue,
              ),
              title: Text('${o.orderNo} — ${o.shopName}'),
              subtitle: Text(
                  '${o.statusLabel} • ${o.totalQty} পিস • মোট RP ${_fmt(o.totalRp)} টাকা'
                  '${o.createdAt == null ? '' : ' • ${o.createdAt!.day}-${o.createdAt!.month}-${o.createdAt!.year}'}'),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => OrderDetailScreen(orderId: o.id)),
                );
                if (mounted) await p.refreshOrders();
              },
            ),
          ),
      ],
    );
  }
}
