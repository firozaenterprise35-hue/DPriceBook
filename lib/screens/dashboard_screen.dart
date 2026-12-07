import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../providers/app_provider.dart';
import '../widgets/model_card.dart';
import 'model_detail_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  int _todayChanges = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final changes = await context.read<AppProvider>().todayChanges();
      if (mounted) setState(() => _todayChanges = changes.length);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final brands = p.models.map((m) => m.brand).toSet().length;
    final margins = p.brandAverageMargin;
    return RefreshIndicator(
      onRefresh: () => p.refresh(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('নমস্কার, ${p.profile?.name ?? ''} (${p.role.label})',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          // Supabase সংযোগ অবস্থা (Settings → Supabase সংযোগ থেকে আসে)।
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              Icons.cloud,
              color: p.lastConnectionCheck?.connected == true
                  ? Colors.green
                  : Colors.grey,
            ),
            title: Text(p.lastConnectionCheck == null
                ? 'Supabase: যাচাই হয়নি'
                : p.lastConnectionCheck!.connected
                    ? 'Supabase: সংযুক্ত'
                    : 'Supabase: সংযোগ ব্যর্থ'),
            subtitle: Text(p.lastConnectionCheck == null
                ? 'Settings → Supabase সংযোগ থেকে পরীক্ষা করুন'
                : 'উৎস: ${p.connectionSource} • ${p.lastConnectionCheck!.totalMs}ms'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _stat('ব্র্যান্ড', '$brands', Icons.store),
              _stat('মডেল', '${p.visibleModels.length}', Icons.phone_android),
              _stat('আজকের দাম বদল', '$_todayChanges', Icons.change_circle),
            ],
          ),
          const SizedBox(height: 16),
          // Effective Date: prices becoming live today / next 7 days.
          Card(
            color: p.dueTodayCount > 0
                ? Colors.orange.shade50
                : Colors.green.shade50,
            child: ListTile(
              leading: const Icon(Icons.schedule),
              title: Text(
                  'আসন্ন দাম: আজ ${p.dueTodayCount}টি কার্যকর হচ্ছে • আগামী 7 দিনে ${p.dueNext7DaysCount}টি'),
              subtitle: p.scheduledPending.isEmpty
                  ? const Text('কোনো ভবিষ্যতের দাম রাখা হয়নি')
                  : Text(p.scheduledPending
                      .take(3)
                      .map((s) =>
                          '${s.brand} ${s.model} — ${s.effectiveFrom.day}-${s.effectiveFrom.month}-${s.effectiveFrom.year}')
                      .join('\n')),
              isThreeLine: p.scheduledPending.length > 1,
            ),
          ),
          const SizedBox(height: 16),
          // Phase 3: stock summary (staff only — stock has DP value).
          if (p.canSeeDp) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('স্টক (Troyee লিংক)',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    Text('মোট: ${p.stockSummary.totalQty} পিস'),
                    Text(
                        'DP মূল্য: ${p.stockSummary.totalDpValue % 1 == 0 ? p.stockSummary.totalDpValue.toInt().toString() : p.stockSummary.totalDpValue.toStringAsFixed(2)} টাকা'),
                    Text(
                        'MRP মূল্য: ${p.stockSummary.totalMrpValue % 1 == 0 ? p.stockSummary.totalMrpValue.toInt().toString() : p.stockSummary.totalMrpValue.toStringAsFixed(2)} টাকা'),
                    Text(
                        'সম্ভাব্য লাভ: ${p.stockSummary.potentialProfit % 1 == 0 ? p.stockSummary.potentialProfit.toInt().toString() : p.stockSummary.potentialProfit.toStringAsFixed(2)} টাকা'),
                    Text('কম স্টক: ${p.stockSummary.lowCount} মডেল',
                        style: TextStyle(
                            color: p.stockSummary.lowCount > 0
                                ? Colors.red
                                : Colors.green,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('বাকি হিসাব',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    Text(
                        'মোট বাকি: ${p.totalOutstanding % 1 == 0 ? p.totalOutstanding.toInt().toString() : p.totalOutstanding.toStringAsFixed(2)} টাকা',
                        style: const TextStyle(fontSize: 20)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          // Phase 3: a retailer login sees only their own due.
          if (!p.canSeeDp && p.myDue != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('আমার বাকি',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    Text(
                        'বাকি: ${p.myDue!.remainingDue % 1 == 0 ? p.myDue!.remainingDue.toInt().toString() : p.myDue!.remainingDue.toStringAsFixed(2)} টাকা',
                        style: const TextStyle(fontSize: 20)),
                    Text(
                        'অর্ডার ${p.myDue!.totalOrders % 1 == 0 ? p.myDue!.totalOrders.toInt().toString() : p.myDue!.totalOrders.toStringAsFixed(2)} • জমা ${p.myDue!.totalPaid % 1 == 0 ? p.myDue!.totalPaid.toInt().toString() : p.myDue!.totalPaid.toStringAsFixed(2)} টাকা'),
                  ],
                ),
              ),
            ),
          if (p.canSeeDp) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('গড় মার্জিন (সব ব্র্যান্ড)',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    Text('${p.averageMargin.toStringAsFixed(1)}%',
                        style: const TextStyle(fontSize: 28)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text('ব্র্যান্ডভিত্তিক গড় মার্জিন',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final brand in AppConfig.brands)
              if (margins.containsKey(brand))
                ListTile(
                  title: Text(brand),
                  trailing: Text('${margins[brand]!.toStringAsFixed(1)}%'),
                ),
            const SizedBox(height: 16),
            const Text('সবচেয়ে লাভের 5 মডেল',
                style: TextStyle(fontWeight: FontWeight.bold)),
            for (final m in p.topProfitModels)
              ModelCard(
                model: m,
                canSeeDp: true,
                offer: p.offerFor(m),
                effectiveRp: p.effectiveRp(m),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => ModelDetailScreen(model: m)),
                ),
              ),
          ] else
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                    'রিটেইলার হিসেবে আপনি RP আর MRP দেখতে পাবেন। DP আর মার্জিন শুধু মালিক / ম্যানেজার দেখে।'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _stat(String label, String value, IconData icon) {
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              Icon(icon),
              Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              Text(label, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
