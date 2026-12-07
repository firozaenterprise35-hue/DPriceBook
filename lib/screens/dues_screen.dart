import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/payment.dart';
import '../providers/app_provider.dart';
import '../services/dues_service.dart';

/// Dues / Baki Hisab (staff sees all retailers, a retailer login
/// sees only their own due — RLS on the view enforces it).
/// বাকি = আগের বাকি + ডেলিভারি হওয়া অর্ডার - জমা।
class DuesScreen extends StatefulWidget {
  const DuesScreen({super.key});
  @override
  State<DuesScreen> createState() => _DuesScreenState();
}

class _DuesScreenState extends State<DuesScreen> {
  String _search = '';

  String _fmt(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    var list = p.dues;
    if (_search.trim().isNotEmpty) {
      final q = _search.trim().toLowerCase();
      list = list
          .where((d) =>
              d.retailerName.toLowerCase().contains(q) ||
              d.shopName.toLowerCase().contains(q))
          .toList();
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('বাকি হিসাব',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Text(
            'বাকি = আগের বাকি + ডেলিভারি হওয়া অর্ডার − জমা। অপেক্ষায় / নিশ্চিত অর্ডার এখনো বাকি নয়।'),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
                'মোট বাকি: ${_fmt(p.totalOutstanding)} টাকা',
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          decoration: const InputDecoration(
              labelText: 'খুঁজুন (দোকান / নাম)',
              prefixIcon: Icon(Icons.search)),
          onChanged: (v) => setState(() => _search = v),
        ),
        const SizedBox(height: 8),
        if (list.isEmpty) const Text('কোনো বাকি নেই।'),
        for (final d in list)
          Card(
            child: ListTile(
              leading: Icon(
                d.remainingDue > 0 ? Icons.warning : Icons.check_circle,
                color: d.remainingDue > 0 ? Colors.red : Colors.green,
              ),
              title: Text(
                  d.shopName.isEmpty ? d.retailerName : d.shopName),
              subtitle: Text(
                  'অর্ডার ${_fmt(d.totalOrders)} • জমা ${_fmt(d.totalPaid)}'
                  '${d.lastPaymentAt == null ? '' : ' • শেষ জমা ${d.lastPaymentAt!.day}-${d.lastPaymentAt!.month}-${d.lastPaymentAt!.year}'}'),
              trailing: Text('${_fmt(d.remainingDue)} টাকা',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              onTap: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => LedgerScreen(retailerId: d.retailerId)),
                );
                if (mounted) await p.refreshDues();
              },
            ),
          ),
      ],
    );
  }
}

/// One retailer's ledger: running balance timeline + open orders +
/// "টাকা জমা" form + WhatsApp due reminder.
class LedgerScreen extends StatefulWidget {
  final String retailerId;
  const LedgerScreen({super.key, required this.retailerId});
  @override
  State<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends State<LedgerScreen> {
  final _dues = DuesService();
  List<LedgerEntry> _entries = [];
  RetailerDue? _due;
  bool _loading = true;

  String _fmt(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);

  String _date(DateTime d) => '${d.day}-${d.month}-${d.year}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final due = await _dues.retailerDue(widget.retailerId);
    final entries = await _dues.ledger(widget.retailerId);
    if (mounted) {
      setState(() {
        _due = due;
        _entries = entries;
        _loading = false;
      });
    }
  }

  Future<void> _paymentDialog() async {
    final amountCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    String method = 'cash';
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('টাকা জমা'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                decoration:
                    const InputDecoration(labelText: 'টাকার পরিমাণ'),
              ),
              DropdownButtonFormField<String>(
                value: method,
                items: Payment.methodLabels.entries
                    .map((e) => DropdownMenuItem(
                        value: e.key, child: Text(e.value)))
                    .toList(),
                onChanged: (v) => setS(() => method = v ?? 'cash'),
                decoration: const InputDecoration(labelText: 'মাধ্যম'),
              ),
              TextField(
                controller: refCtrl,
                decoration: const InputDecoration(
                    labelText: 'রেফারেন্স (ঐচ্ছিক — বিকাশ TrxID ইত্যাদি)'),
              ),
              TextField(
                controller: noteCtrl,
                decoration:
                    const InputDecoration(labelText: 'নোট (ঐচ্ছিক)'),
              ),
              ListTile(
                title: Text('তারিখ: ${_date(date)}'),
                trailing: const Icon(Icons.calendar_today),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: date,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now(),
                  );
                  if (picked != null) setS(() => date = picked);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('বাতিল')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('জমা করুন')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final amount = double.tryParse(amountCtrl.text.trim());
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('0-এর বেশি টাকা লিখুন')));
      return;
    }
    try {
      final provider = context.read<AppProvider>();
      await _dues.recordPayment(
        retailerId: widget.retailerId,
        amount: amount,
        method: method,
        reference: refCtrl.text.trim(),
        receivedAt: date,
        note: noteCtrl.text.trim(),
        byName: provider.profile?.name ?? '',
      );
      await provider.refreshDues();
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('জমা হয়নি: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final due = _due;
    final retailer = p.retailers
        .where((r) => r.id == widget.retailerId)
        .toList();
    final name = retailer.isEmpty
        ? (due?.shopName ?? '')
        : retailer.first.displayName;
    return Scaffold(
      appBar: AppBar(title: Text('খাতা — $name')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('আগের বাকি: ${_fmt(due?.openingDue ?? 0)} টাকা'),
                        Text(
                            'ডেলিভারি হওয়া অর্ডার: ${_fmt(due?.totalOrders ?? 0)} টাকা'),
                        Text('মোট জমা: ${_fmt(due?.totalPaid ?? 0)} টাকা'),
                        Text(
                            'বাকি: ${_fmt(due?.remainingDue ?? 0)} টাকা',
                            style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: p.canEdit ? _paymentDialog : null,
                      icon: const Icon(Icons.payments),
                      label: const Text('টাকা জমা'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: due == null
                          ? null
                          : () => Share.share(_dues.dueReminderText(
                                shopName: due.shopName,
                                retailerName: due.retailerName,
                                remainingDue: due.remainingDue,
                                totalOrders: due.totalOrders,
                                totalPaid: due.totalPaid,
                              )),
                      icon: const Icon(Icons.share),
                      label: const Text('WhatsApp-এ বাকির মেসেজ'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text('খাতা (পুরনো থেকে নতুন)',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                for (final e in _entries)
                  ListTile(
                    leading: Icon(
                      e.kind == 'order'
                          ? Icons.receipt_long
                          : e.kind == 'payment'
                              ? Icons.payments
                              : Icons.account_balance_wallet,
                      color: e.kind == 'payment'
                          ? Colors.green
                          : e.kind == 'order'
                              ? Colors.blue
                              : Colors.grey,
                    ),
                    title: Text(e.title),
                    subtitle: Text(
                        '${_date(e.date)}${e.subtitle.isEmpty ? '' : ' • ${e.subtitle}'}'),
                    trailing: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (e.inAmount > 0)
                          Text('+${_fmt(e.inAmount)}',
                              style:
                                  const TextStyle(color: Colors.red)),
                        if (e.outAmount > 0)
                          Text('-${_fmt(e.outAmount)}',
                              style:
                                  const TextStyle(color: Colors.green)),
                        Text('বাকি ${_fmt(e.balanceAfter)}',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold)),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                FutureBuilder(
                  future: _dues.openOrders(widget.retailerId),
                  builder: (ctx, snap) {
                    final open = snap.data ?? [];
                    if (open.isEmpty) {
                      return const Text('কোনো চলমান অর্ডার নেই।');
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('চলমান অর্ডার (এখনো বাকিতে যোগ হয়নি)',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        for (final o in open)
                          ListTile(
                            title: Text('${o.orderNo} — ${o.statusLabel}'),
                            trailing: Text('${_fmt(o.totalRp)} টাকা'),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
    );
  }
}
