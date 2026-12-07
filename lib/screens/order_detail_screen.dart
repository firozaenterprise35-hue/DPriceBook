import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/order.dart';
import '../models/retailer.dart';
import '../providers/app_provider.dart';
import '../services/export_service.dart';
import '../services/order_service.dart';

/// One order: items, totals, status buttons, PDF share/print.
/// Staff only can change status; a retailer login only views.
class OrderDetailScreen extends StatefulWidget {
  final String orderId;
  const OrderDetailScreen({super.key, required this.orderId});
  @override
  State<OrderDetailScreen> createState() => _OrderDetailScreenState();
}

class _OrderDetailScreenState extends State<OrderDetailScreen> {
  final _orders = OrderService();
  final _exports = ExportService();
  ShopOrder? _order;
  Retailer? _retailer;
  bool _busy = false;

  String _fmt(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final order = await _orders.fetchOrderDetail(widget.orderId);
    if (!mounted) return;
    Retailer? retailer;
    if (order != null) {
      final list = context.read<AppProvider>().retailers;
      final found = list.where((r) => r.id == order.retailerId).toList();
      retailer = found.isEmpty ? null : found.first;
      if (retailer == null) {
        final all = await _orders.fetchRetailers();
        final again = all.where((r) => r.id == order.retailerId).toList();
        retailer = again.isEmpty ? null : again.first;
      }
    }
    if (mounted) {
      setState(() {
        _order = order;
        _retailer = retailer;
      });
    }
  }

  Future<void> _act(Future<void> Function() fn, String done) async {
    setState(() => _busy = true);
    try {
      await fn();
      await context.read<AppProvider>().refreshOrders();
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(done)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('হয়নি: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final order = _order;
    if (order == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('অর্ডার')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text('অর্ডার ${order.orderNo}'),
        actions: [
          if (_retailer != null)
            IconButton(
              icon: const Icon(Icons.share),
              tooltip: 'PDF শেয়ার',
              onPressed: () async {
                final file = await _exports.exportOrderPdfFile(
                    order, _retailer!);
                await _exports.shareFile(file,
                    subject: 'Order ${order.orderNo}');
              },
            ),
          if (_retailer != null)
            IconButton(
              icon: const Icon(Icons.print),
              tooltip: 'প্রিন্ট',
              onPressed: () => _exports.printOrderPdf(order, _retailer!),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      'দোকান: ${order.shopName} (${order.retailerName})',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                  Text('অবস্থা: ${order.statusLabel}'),
                  if (order.createdAt != null)
                    Text(
                        'তারিখ: ${order.createdAt!.day}-${order.createdAt!.month}-${order.createdAt!.year}'),
                  if (order.note.isNotEmpty) Text('নোট: ${order.note}'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text('আইটেম',
              style: TextStyle(fontWeight: FontWeight.bold)),
          for (final i in order.items)
            ListTile(
              title: Text(i.label),
              subtitle: Text('${i.qty} পিস • RP ${_fmt(i.rp)} • MRP ${_fmt(i.mrp)}'),
              trailing: Text('${_fmt(i.lineTotal)} টাকা'),
            ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('মোট MRP: ${_fmt(order.totalMrp)} টাকা'),
                  if (order.discount > 0)
                    Text('ছাড়: -${_fmt(order.discount)} টাকা'),
                  Text('মোট RP: ${_fmt(order.totalRp)} টাকা',
                      style: const TextStyle(
                          fontSize: 18, fontWeight: FontWeight.bold)),
                  const Text(
                      'ডেলিভারি হওয়া অর্ডারের টাকাই বাকি হিসাবে যোগ হয়।'),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (p.canEdit) ...[
            if (order.canConfirm)
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _act(
                          () => _orders.confirmOrder(order,
                              byName: p.profile?.name ?? ''),
                          'অর্ডার নিশ্চিত হয়েছে — স্টক রিজার্ভ হলো',
                        ),
                child: const Text('নিশ্চিত করুন (স্টক রিজার্ভ)'),
              ),
            if (order.canDeliver) ...[
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () => _act(
                          () => _orders.deliverOrder(order,
                              byName: p.profile?.name ?? ''),
                          'ডেলিভারি হয়েছে — স্টক কমেছে, বাকিতে যোগ হয়েছে',
                        ),
                child: const Text('ডেলিভারি দিন (স্টক কমবে)'),
              ),
            ],
            if (order.canCancel) ...[
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _act(
                          () => _orders.cancelOrder(order,
                              byName: p.profile?.name ?? ''),
                          'অর্ডার বাতিল হয়েছে',
                        ),
                child: const Text('অর্ডার বাতিল করুন',
                    style: TextStyle(color: Colors.red)),
              ),
            ],
            if (order.status == 'delivered')
              const Text(
                  'ডেলিভারি হয়ে যাওয়া অর্ডার বাতিল করা যায় না। ভুল ডেলিভারি হলে স্টক স্ক্রিন থেকে ফেরত (return) হিসেবে সমন্বয় করুন।'),
          ] else
            const Text(
                'রিটেইলার হিসেবে আপনি শুধু নিজের অর্ডার দেখতে পাবেন — অবস্থা বদলাতে পারবেন না।'),
        ],
      ),
    );
  }
}
