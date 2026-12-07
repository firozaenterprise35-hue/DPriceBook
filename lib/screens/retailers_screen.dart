import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/profile.dart';
import '../models/retailer.dart';
import '../providers/app_provider.dart';
import '../services/auth_service.dart';
import '../services/order_service.dart';

/// Retailers (staff only): shop customers with opening due.
/// A row can be linked to a login account (user_id) — then that
/// retailer signs in and sees only their own orders / dues.
class RetailersScreen extends StatefulWidget {
  const RetailersScreen({super.key});
  @override
  State<RetailersScreen> createState() => _RetailersScreenState();
}

class _RetailersScreenState extends State<RetailersScreen> {
  final _orders = OrderService();
  final _auth = AuthService();
  String _search = '';

  Future<void> _editDialog([Retailer? existing]) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final shopCtrl = TextEditingController(text: existing?.shopName ?? '');
    final phoneCtrl = TextEditingController(text: existing?.phone ?? '');
    final addressCtrl = TextEditingController(text: existing?.address ?? '');
    final dueCtrl = TextEditingController(
        text: existing == null ? '0' : '${existing.openingDue}');
    String? linkedUserId = existing?.userId;
    List<Profile> retailerAccounts = [];
    try {
      final profiles = await _auth.listProfiles();
      retailerAccounts =
          profiles.where((p) => p.role == UserRole.retailer).toList();
    } catch (_) {}
    final provider = context.read<AppProvider>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? 'নতুন রিটেইলার' : 'রিটেইলার সম্পাদনা'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                    controller: nameCtrl,
                    decoration:
                        const InputDecoration(labelText: 'নাম (যেমন: রাজু)')),
                TextField(
                    controller: shopCtrl,
                    decoration: const InputDecoration(
                        labelText: 'দোকানের নাম (যেমন: রাজু টেলিকম)')),
                TextField(
                    controller: phoneCtrl,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'ফোন')),
                TextField(
                    controller: addressCtrl,
                    decoration:
                        const InputDecoration(labelText: 'ঠিকানা (ঐচ্ছিক)')),
                TextField(
                  controller: dueCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'আগের বাকি (টাকা, নতুন হলে 0)'),
                ),
                if (retailerAccounts.isNotEmpty)
                  DropdownButtonFormField<String>(
                    value: linkedUserId,
                    hint: const Text(
                        'লগইন অ্যাকাউন্ট (ঐচ্ছিক — জুড়লে সে নিজের অর্ডার/বাকি দেখবে)'),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem(
                          value: null, child: Text('কোনো অ্যাকাউন্ট নয়')),
                      for (final p in retailerAccounts)
                        DropdownMenuItem(
                            value: p.id,
                            child: Text('${p.name} (${p.phone})')),
                    ],
                    onChanged: (v) => setS(() => linkedUserId = v),
                  ),
              ],
            ),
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
    final openingDue = double.tryParse(dueCtrl.text.trim()) ?? 0;
    if (nameCtrl.text.trim().isEmpty || shopCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('নাম আর দোকানের নাম দিতে হবে')));
      return;
    }
    final retailer = Retailer(
      id: existing?.id ?? '',
      name: nameCtrl.text.trim(),
      shopName: shopCtrl.text.trim(),
      phone: phoneCtrl.text.trim(),
      address: addressCtrl.text.trim(),
      userId: linkedUserId,
      openingDue: openingDue < 0 ? 0 : openingDue,
    );
    try {
      if (existing == null) {
        await _orders.addRetailer(retailer,
            byName: provider.profile?.name ?? '');
      } else {
        await _orders.updateRetailer(retailer,
            byName: provider.profile?.name ?? '');
      }
      await provider.refreshRetailers();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('সেভ হয়নি: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    var list = p.retailers;
    if (_search.trim().isNotEmpty) {
      final q = _search.trim().toLowerCase();
      list = list
          .where((r) =>
              r.name.toLowerCase().contains(q) ||
              r.shopName.toLowerCase().contains(q) ||
              r.phone.contains(q))
          .toList();
    }
    final dueById = {for (final d in p.dues) d.retailerId: d};
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('রিটেইলার',
                  style:
                      TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ),
            FilledButton.icon(
              onPressed: () => _editDialog(),
              icon: const Icon(Icons.add),
              label: const Text('নতুন রিটেইলার'),
            ),
          ],
        ),
        const Text(
            'দোকানদারদের খাতা। "আগের বাকি" মানে এই অ্যাপের বাইরের পুরনো বাকি। লগইন অ্যাকাউন্ট জুড়ে দিলে ওই দোকানদার অ্যাপে লগইন করে নিজের অর্ডার আর বাকি দেখতে পাবে (DP কখনো দেখবে না)।'),
        const SizedBox(height: 12),
        TextField(
          decoration: const InputDecoration(
              labelText: 'খুঁজুন (নাম / দোকান / ফোন)',
              prefixIcon: Icon(Icons.search)),
          onChanged: (v) => setState(() => _search = v),
        ),
        const SizedBox(height: 8),
        if (list.isEmpty) const Text('কোনো রিটেইলার নেই — উপরে নতুন যোগ করুন।'),
        for (final r in list)
          Card(
            child: ListTile(
              leading: const Icon(Icons.store),
              title: Text(r.displayName),
              subtitle: Text(
                  '${r.phone}${r.address.isEmpty ? '' : ' • ${r.address}'}\n'
                  'বাকি: ${dueById[r.id] == null ? '—' : '${dueById[r.id]!.remainingDue} টাকা'}'
                  '${r.userId == null ? '' : ' • লগইন অ্যাকাউন্ট জোড়া আছে'}'),
              isThreeLine: true,
              trailing: IconButton(
                icon: const Icon(Icons.edit),
                tooltip: 'সম্পাদনা',
                onPressed: () => _editDialog(r),
              ),
            ),
          ),
      ],
    );
  }
}
