import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../models/price_model.dart';
import '../models/scheduled_price.dart';
import '../providers/app_provider.dart';
import '../widgets/model_card.dart';
import 'model_editor_screen.dart';

/// Model detail: full prices, margins, offer, note + price-history
/// timeline + upcoming (scheduled) prices with cancel.
class ModelDetailScreen extends StatefulWidget {
  final PriceModel model;
  const ModelDetailScreen({super.key, required this.model});
  @override
  State<ModelDetailScreen> createState() => _ModelDetailScreenState();
}

class _ModelDetailScreenState extends State<ModelDetailScreen> {
  int _refreshKey = 0;

  String _date(DateTime? d) =>
      d == null ? '—' : DateFormat('dd-MM-yyyy').format(d);

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final model = widget.model;
    final offer = p.offerFor(model);
    final effRp = p.effectiveRp(model);
    return Scaffold(
      appBar: AppBar(title: Text('${model.brand} ${model.model}')),
      floatingActionButton: p.canEdit
          ? FloatingActionButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                    builder: (_) => ModelEditorScreen(existing: model)),
              ),
              child: const Icon(Icons.edit),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${model.brand} ${model.model}',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  Text(
                      'ভ্যারিয়েন্ট: ${model.variant.isEmpty ? '—' : model.variant} • কালার: ${model.color.isEmpty ? '—' : model.color}'),
                  Text('কোড: ${model.code.isEmpty ? '—' : model.code}'),
                  Text('স্ট্যাটাস: ${AppConfig.statusLabels[model.status] ?? model.status}'),
                  Text('লঞ্চ: ${_date(model.launchDate)} • ওয়ারেন্টি: ${model.warranty.isEmpty ? '—' : model.warranty}'),
                  if (model.offer.isNotEmpty) Text('অফার: ${model.offer}'),
                  if (offer != null) ...[
                    Text(
                      'চলমান অফার: ${offer.title.isEmpty ? offer.shortText : '${offer.title} — ${offer.shortText}'}',
                      style: TextStyle(
                          color: Colors.amber.shade900,
                          fontWeight: FontWeight.bold),
                    ),
                    if (effRp != model.rp)
                      Text('অফারের পর RP: ${fmt(effRp)} (আগে ${fmt(model.rp)})',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    if (offer.validTo != null)
                      Text('অফার চলবে: ${_date(offer.validTo)} পর্যন্ত'),
                  ],
                  if (model.note.isNotEmpty) Text('নোট: ${model.note}'),
                  const Divider(),
                  if (p.canSeeDp) ...[
                    Text('DP: ${fmt(model.dp)}', style: const TextStyle(fontSize: 18)),
                    Text('RP: ${fmt(model.rp)}', style: const TextStyle(fontSize: 18)),
                    Text('MRP: ${fmt(model.mrp)}', style: const TextStyle(fontSize: 18)),
                    Text(
                        'রিটেইলার লাভ: ${fmt(model.retailerProfit)} (${model.retailerMarginPercent.toStringAsFixed(1)}%)',
                        style: TextStyle(color: Colors.green.shade700, fontSize: 16)),
                  ] else ...[
                    Text('RP: ${fmt(model.rp)}', style: const TextStyle(fontSize: 18)),
                    Text('MRP: ${fmt(model.mrp)}', style: const TextStyle(fontSize: 18)),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          // ---------- Upcoming (scheduled) prices ----------
          const Text('আসন্ন দাম',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          FutureBuilder<List<ScheduledPrice>>(
            key: ValueKey(_refreshKey),
            future: p.scheduledFor(model.id),
            builder: (ctx, snap) {
              if (snap.connectionState == ConnectionState.waiting) {
                return const Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator());
              }
              final list = snap.data ?? [];
              if (list.isEmpty) {
                return const Padding(
                    padding: EdgeInsets.all(8),
                    child: Text('এই মডেলের কোনো ভবিষ্যতের দাম রাখা হয়নি'));
              }
              return Column(
                children: list
                    .map((s) => ListTile(
                          leading: const Icon(Icons.schedule),
                          title: Text(
                            p.canSeeDp
                                ? 'DP ${fmt(s.dp)} • RP ${fmt(s.rp)} • MRP ${fmt(s.mrp)}'
                                : 'RP ${fmt(s.rp)} • MRP ${fmt(s.mrp)}',
                          ),
                          subtitle: Text(
                              'কার্যকর: ${_date(s.effectiveFrom)}'
                              '${s.note.isEmpty ? '' : ' — ${s.note}'}'
                              ' • ${s.status}'),
                          trailing: p.canEdit && s.isPending
                              ? TextButton(
                                  onPressed: () async {
                                    final ok = await confirmDialog(
                                      context,
                                      title: 'আসন্ন দাম বাতিল করবেন?',
                                      message:
                                          '${_date(s.effectiveFrom)}-এর দাম আর কার্যকর হবে না।',
                                    );
                                    if (ok) {
                                      await p.cancelScheduled(s.id);
                                      if (mounted) {
                                        setState(() => _refreshKey++);
                                      }
                                    }
                                  },
                                  child: const Text('বাতিল'),
                                )
                              : null,
                        ))
                    .toList(),
              );
            },
          ),
          const SizedBox(height: 16),
          if (p.canSeeDp) ...[
            const Text('দামের ইতিহাস',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            FutureBuilder(
              future: p.historyFor(model.id),
              builder: (ctx, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Padding(
                      padding: EdgeInsets.all(16),
                      child: CircularProgressIndicator());
                }
                final history = snap.data ?? [];
                if (history.isEmpty) {
                  return const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('এখনো কোনো দাম বদল হয়নি'));
                }
                return Column(
                  children: history
                      .map((h) => ListTile(
                            leading: const Icon(Icons.history),
                            title: Text(
                                'DP ${fmt(h.newDp)} • RP ${fmt(h.newRp)} • MRP ${fmt(h.newMrp)}'),
                            subtitle: Text(
                                '${h.oldDp == null ? 'নতুন' : 'আগে DP ${fmt(h.oldDp!)} • RP ${fmt(h.oldRp!)} • MRP ${fmt(h.oldMrp!)}'}'
                                '${h.changedByName.isEmpty ? '' : ' — ${h.changedByName}'}'
                                '${h.reason.isEmpty ? '' : ' (${h.reason})'}'),
                            trailing: Text(_date(h.createdAt)),
                          ))
                      .toList(),
                );
              },
            ),
          ],
          if (p.role.name == 'retailer')
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text('দামের ইতিহাস শুধু মালিক / ম্যানেজার দেখে।'),
            ),
        ],
      ),
    );
  }
}
