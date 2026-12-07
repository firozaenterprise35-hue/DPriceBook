import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../providers/app_provider.dart';
import '../widgets/model_card.dart';
import 'model_detail_screen.dart';
import 'model_editor_screen.dart';

/// Price list: search + brand/status filter + model cards.
/// Long-press / edit menu: edit, duplicate, trash. Bulk edit dialog
/// adjusts DP/RP/MRP by amount or %.
class PriceListScreen extends StatefulWidget {
  const PriceListScreen({super.key});
  @override
  State<PriceListScreen> createState() => _PriceListScreenState();
}

class _PriceListScreenState extends State<PriceListScreen> {
  bool _showTrash = false;

  Future<void> _bulkEditDialog(BuildContext context) async {
    final provider = context.read<AppProvider>();
    final targets = provider.visibleModels;
    if (targets.isEmpty) return;
    final amountCtrl = TextEditingController();
    final percentCtrl = TextEditingController();
    var applyTo = 'all';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('বাল্ক এডিট — ${targets.length} মডেল'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButton<String>(
                value: applyTo,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(value: 'all', child: Text('DP + RP + MRP সব')),
                  DropdownMenuItem(value: 'dp', child: Text('শুধু DP')),
                  DropdownMenuItem(value: 'rp', child: Text('শুধু RP')),
                  DropdownMenuItem(value: 'mrp', child: Text('শুধু MRP')),
                ],
                onChanged: (v) => setS(() => applyTo = v ?? 'all'),
              ),
              TextField(
                  controller: amountCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'টাকা বাড়ান / কমান (যেমন 100 বা -50)')),
              TextField(
                  controller: percentCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'শতকরা % (যেমন 2 বা -1)')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('বাতিল')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('প্রয়োগ করুন')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final amount = double.tryParse(amountCtrl.text.trim()) ?? 0;
    final percent = double.tryParse(percentCtrl.text.trim()) ?? 0;
    final n = await provider.bulkEdit(
        targets: targets, applyTo: applyTo, amount: amount, percent: percent);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$n মডেলের দাম বদলানো হয়েছে')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final list = _showTrash ? p.trashModels : p.visibleModels;
    return Column(
      children: [
        if (p.dueTodayCount > 0 || p.dueNext7DaysCount > 0)
          Container(
            width: double.infinity,
            color: Colors.orange.shade100,
            padding: const EdgeInsets.all(8),
            child: Text(
              'আসন্ন দাম: আজ ${p.dueTodayCount}টি কার্যকর হচ্ছে • আগামী 7 দিনে ${p.dueNext7DaysCount}টি',
              textAlign: TextAlign.center,
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: 'মডেল / ব্র্যান্ড / ভ্যারিয়েন্ট খুঁজুন',
              border: OutlineInputBorder(),
            ),
            onChanged: (v) => p.setSearch(v),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              DropdownButton<String>(
                value: p.brandFilter,
                items: ['সব', ...AppConfig.brands]
                    .map((b) => DropdownMenuItem(value: b, child: Text(b)))
                    .toList(),
                onChanged: (v) => p.setBrandFilter(v ?? 'সব'),
              ),
              const SizedBox(width: 12),
              DropdownButton<String>(
                value: p.statusFilter,
                items: const [
                  DropdownMenuItem(value: 'সব', child: Text('সব স্ট্যাটাস')),
                  DropdownMenuItem(value: 'active', child: Text('চালু')),
                  DropdownMenuItem(value: 'discontinued', child: Text('বন্ধ')),
                  DropdownMenuItem(value: 'upcoming', child: Text('আসছে')),
                ],
                onChanged: (v) => p.setStatusFilter(v ?? 'সব'),
              ),
              const SizedBox(width: 12),
              FilterChip(
                label: const Text('ট্র্যাশ'),
                selected: _showTrash,
                onSelected: (v) => setState(() => _showTrash = v),
              ),
              if (p.canEdit && !_showTrash) ...[
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: () => _bulkEditDialog(context),
                  icon: const Icon(Icons.edit_note),
                  label: const Text('বাল্ক এডিট'),
                ),
              ],
            ],
          ),
        ),
        if (p.isLoading) const LinearProgressIndicator(),
        Expanded(
          child: list.isEmpty
              ? const Center(child: Text('কোনো মডেল পাওয়া যায়নি'))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (ctx, i) {
                    final m = list[i];
                    return ModelCard(
                      model: m,
                      canSeeDp: p.canSeeDp,
                      offer: p.offerFor(m),
                      effectiveRp: p.effectiveRp(m),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => ModelDetailScreen(model: m)),
                      ),
                      onEdit: p.canEdit && !_showTrash
                          ? () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => ModelEditorScreen(existing: m)),
                              )
                          : null,
                      onDelete: p.canEdit
                          ? () async {
                              if (_showTrash) {
                                if (p.role.canPermanentDelete) {
                                  final ok = await confirmDialog(
                                    context,
                                    title: 'স্থায়ীভাবে মুছবেন?',
                                    message: '${m.brand} ${m.model} আর ফেরত আসবে না।',
                                  );
                                  if (ok) await p.permanentDelete(m.id);
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                          content: Text('স্থায়ী ডিলিট শুধু মালিক করতে পারে')));
                                }
                              } else {
                                await p.softDelete(m.id);
                              }
                            }
                          : null,
                    );
                  },
                ),
        ),
        if (_showTrash)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('${p.trashModels.length} মডেল ট্র্যাশে আছে — Restore করতে কার্ডে ট্যাপ করুন',
                style: const TextStyle(color: Colors.grey)),
          ),
      ],
    );
  }
}
