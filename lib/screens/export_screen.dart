import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../providers/app_provider.dart';
import '../services/audit_service.dart';
import '../services/export_service.dart';

/// Export: full Excel (one sheet per brand, live formulas), filtered
/// export, retailer Excel/CSV/PDF (RP+MRP only, NO DP), WhatsApp text,
/// print. Files are saved to the app documents folder and can be shared.
class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key});
  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  final _exports = ExportService();
  String? _lastFile;
  String? _info;
  bool _busy = false;

  Future<void> _run(Future<File> Function() task, String label) async {
    setState(() {
      _busy = true;
      _info = null;
    });
    try {
      final file = await task();
      setState(() {
        _lastFile = file.path;
        _info = '$label তৈরি হয়েছে';
      });
      await AuditService().log(
        action: 'export',
        entityType: 'file',
        entityId: file.path.split('/').last,
        userName: context.read<AppProvider>().profile?.name ?? '',
        details: {'label': label, 'models': context.read<AppProvider>().visibleModels.length},
      );
    } catch (e) {
      setState(() => _info = 'Export হয়নি: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  /// WhatsApp price card (PDF, one card per brand) — share it.
  Future<void> _shareCard({String? brand}) async {
    setState(() {
      _busy = true;
      _info = null;
    });
    try {
      final p = context.read<AppProvider>();
      final file = await _exports.exportRetailerPriceCardPdf(
        p.visibleModels,
        p.activeOffers,
        brand: brand,
      );
      await AuditService().log(
        action: 'export',
        entityType: 'file',
        entityId: file.path.split('/').last,
        userName: p.profile?.name ?? '',
        details: {
          'label': 'WhatsApp প্রাইস কার্ড',
          'brand': brand ?? 'সব',
        },
      );
      await _exports.shareFile(file, subject: 'Firoza PriceBook Card');
      setState(() => _info = 'প্রাইস কার্ড তৈরি হয়েছে — WhatsApp-এ শেয়ার করুন');
    } catch (e) {
      setState(() => _info = 'কার্ড হয়নি: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<AppProvider>();
    final models = p.visibleModels;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('Export',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        Text('${models.length} মডেল (বর্তমান ফিল্টার অনুযায়ী)'),
        const SizedBox(height: 12),
        ListTile(
          leading: const Icon(Icons.table_chart),
          title: const Text('পুরো Excel — ব্র্যান্ডভিত্তিক শিট + মার্জিন ফর্মুলা'),
          onTap: _busy ? null : () => _run(() => _exports.exportFullExcel(models), 'পুরো Excel'),
        ),
        ListTile(
          leading: const Icon(Icons.description),
          title: const Text('পুরো CSV (DP সহ)'),
          onTap: _busy ? null : () => _run(() => _exports.exportCsv(models), 'CSV'),
        ),
        const Divider(),
        const Text('রিটেইলারদের জন্য (DP ছাড়া)',
            style: TextStyle(fontWeight: FontWeight.bold)),
        ListTile(
          leading: const Icon(Icons.picture_as_pdf),
          title: const Text('রিটেইলার PDF (RP + MRP)'),
          onTap: _busy ? null : () => _run(() => _exports.exportRetailerPdfFile(models), 'রিটেইলার PDF'),
        ),
        ListTile(
          leading: const Icon(Icons.print),
          title: const Text('রিটেইলার PDF প্রিন্ট করুন'),
          onTap: _busy
              ? null
              : () async {
                  await _exports.printRetailerPdf(models);
                },
        ),
        ListTile(
          leading: const Icon(Icons.description),
          title: const Text('রিটেইলার CSV (RP + MRP)'),
          onTap: _busy
              ? null
              : () => _run(() => _exports.exportCsv(models, retailer: true), 'রিটেইলার CSV'),
        ),
        ListTile(
          leading: const Icon(Icons.share),
          title: const Text('WhatsApp-এ পাঠানোর লিস্ট (টেক্সট, অফারসহ)'),
          onTap: _busy
              ? null
              : () async {
                  await _exports.shareText(
                      _exports.retailerWhatsAppTextWithOffers(
                          models, p.activeOffers));
                  await AuditService().log(
                    action: 'export',
                    entityType: 'file',
                    userName: p.profile?.name ?? '',
                    details: {'label': 'WhatsApp লিস্ট (টেক্সট)'},
                  );
                },
        ),
        ListTile(
          leading: const Icon(Icons.image),
          title: const Text('WhatsApp ছবি/কার্ড (PDF) — সব ব্র্যান্ড'),
          subtitle: const Text('প্রতি ব্র্যান্ডের আলাদা কার্ড, RP/MRP + অফারসহ, DP ছাড়া'),
          onTap: _busy ? null : () => _shareCard(),
        ),
        const Divider(),
        const Text('ব্র্যান্ডভিত্তিক WhatsApp লিস্ট ও কার্ড',
            style: TextStyle(fontWeight: FontWeight.bold)),
        for (final brand in AppConfig.brands)
          ListTile(
            title: Text(brand),
            subtitle: const Text('টেক্সট লিস্ট + প্রাইস কার্ড (PDF)'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.image),
                  tooltip: 'প্রাইস কার্ড (PDF)',
                  onPressed: _busy ? null : () => _shareCard(brand: brand),
                ),
                IconButton(
                  icon: const Icon(Icons.share),
                  tooltip: 'টেক্সট লিস্ট',
                  onPressed: () async {
                    await _exports.shareText(
                        _exports.retailerWhatsAppTextWithOffers(
                            models, p.activeOffers,
                            brand: brand));
                  },
                ),
              ],
            ),
          ),
        if (_info != null) ...[
          const SizedBox(height: 12),
          Text(_info!, style: const TextStyle(color: Colors.green)),
          if (_lastFile != null) SelectableText('ফাইল: $_lastFile'),
          if (_lastFile != null)
            OutlinedButton.icon(
              onPressed: () => _exports.shareFile(File(_lastFile!)),
              icon: const Icon(Icons.share),
              label: const Text('ফাইল শেয়ার করুন'),
            ),
        ],
      ],
    );
  }
}
