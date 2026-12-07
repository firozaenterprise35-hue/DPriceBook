import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../models/offer.dart';
import '../models/price_model.dart';

String fmt(double v) => v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);

/// One model row. Retailers see RP + MRP only — DP is never rendered
/// when [canSeeDp] is false. An active offer shows as a badge with
/// the effective RP (after the offer) next to the list RP.
class ModelCard extends StatelessWidget {
  final PriceModel model;
  final bool canSeeDp;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final Offer? offer;
  final double? effectiveRp;

  const ModelCard({
    super.key,
    required this.model,
    required this.canSeeDp,
    required this.onTap,
    this.onEdit,
    this.onDelete,
    this.offer,
    this.effectiveRp,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ListTile(
        onTap: onTap,
        title: Text('${model.brand} ${model.model}',
            style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                '${model.variant.isEmpty ? '' : '${model.variant} • '}${AppConfig.statusLabels[model.status] ?? model.status}'),
            const SizedBox(height: 4),
            if (canSeeDp)
              Text('DP ${fmt(model.dp)}  •  RP ${fmt(model.rp)}  •  MRP ${fmt(model.mrp)}')
            else
              Text('RP ${fmt(model.rp)}  •  MRP ${fmt(model.mrp)}'),
            if (canSeeDp)
              Text(
                'লাভ ${fmt(model.retailerProfit)} (${model.retailerMarginPercent.toStringAsFixed(1)}%)',
                style: TextStyle(color: Colors.green.shade700),
              ),
            if (offer != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Chip(
                  label: Text(
                    'অফার: ${offer!.shortText}'
                    '${effectiveRp != null && effectiveRp != model.rp ? ' → RP ${fmt(effectiveRp!)}' : ''}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  backgroundColor: Colors.amber.shade100,
                  visualDensity: VisualDensity.compact,
                ),
              ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onEdit != null)
              IconButton(icon: const Icon(Icons.edit), onPressed: onEdit),
            if (onDelete != null)
              IconButton(
                  icon: const Icon(Icons.delete, color: Colors.red),
                  onPressed: onDelete),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  required String message,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('না')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('হ্যাঁ')),
      ],
    ),
  );
  return result ?? false;
}
