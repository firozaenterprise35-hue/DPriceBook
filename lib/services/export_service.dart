import 'dart:io';
import 'dart:typed_data';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../config/app_config.dart';
import '../models/offer.dart';
import '../models/order.dart';
import '../models/price_model.dart';
import '../models/retailer.dart';

/// Export: full Excel, retailer Excel/CSV/PDF, WhatsApp text.
/// Retailer exports contain RP + MRP ONLY — DP is never included.
class ExportService {
  String _today() => DateFormat('dd-MM-yyyy').format(DateTime.now());

  Future<Directory> get _docs async =>
      await getApplicationDocumentsDirectory();

  Future<File> _write(String name, List<int> bytes) async {
    final dir = await _docs;
    final file = File('${dir.path}/$name');
    await file.writeAsBytes(bytes);
    return file;
  }

  /// Full Excel: one sheet per brand + a summary sheet.
  /// Margin (RP-DP) and profit % are written as live Excel formulas.
  Future<File> exportFullExcel(List<PriceModel> models) async {
    final excel = Excel.createExcel();
    excel.rename('Sheet1', 'সারসংক্ষেপ');
    final summary = excel['সারসংক্ষেপ'];
    summary.appendRow([
      TextCellValue('ব্র্যান্ড'),
      TextCellValue('মডেল সংখ্যা'),
      TextCellValue('মোট DP'),
      TextCellValue('মোট MRP'),
    ]);
    final byBrand = <String, List<PriceModel>>{};
    for (final m in models) {
      byBrand.putIfAbsent(m.brand, () => []).add(m);
    }
    for (final brand in AppConfig.brands) {
      final list = byBrand[brand] ?? const <PriceModel>[];
      if (list.isEmpty) continue;
      final sheet = excel[brand];
      sheet.appendRow([
        TextCellValue('মডেল'),
        TextCellValue('ভ্যারিয়েন্ট'),
        TextCellValue('DP'),
        TextCellValue('RP'),
        TextCellValue('MRP'),
        TextCellValue('লাভ (RP-DP)'),
        TextCellValue('মার্জিন %'),
      ]);
      for (var i = 0; i < list.length; i++) {
        final m = list[i];
        final row = i + 2; // 1-based, header is row 1
        sheet.appendRow([
          TextCellValue(m.model),
          TextCellValue(m.variant),
          DoubleCellValue(m.dp),
          DoubleCellValue(m.rp),
          DoubleCellValue(m.mrp),
          FormulaCellValue('D$row-C$row'),
          FormulaCellValue('IF(C$row=0,0,(D$row-C$row)/C$row*100)'),
        ]);
      }
      summary.appendRow([
        TextCellValue(brand),
        IntCellValue(list.length),
        DoubleCellValue(list.fold(0.0, (s, m) => s + m.dp)),
        DoubleCellValue(list.fold(0.0, (s, m) => s + m.mrp)),
      ]);
    }
    final bytes = excel.encode()!;
    return _write('PriceBook_Full_${_today()}.xlsx', bytes);
  }

  Future<File> exportCsv(List<PriceModel> models, {bool retailer = false}) async {
    final header = retailer
        ? ['Brand', 'Model', 'Variant', 'RP', 'MRP']
        : ['Brand', 'Model', 'Variant', 'DP', 'RP', 'MRP'];
    final rows = <List<dynamic>>[header];
    for (final m in models) {
      rows.add(retailer
          ? [m.brand, m.model, m.variant, m.rp, m.mrp]
          : [m.brand, m.model, m.variant, m.dp, m.rp, m.mrp]);
    }
    final csv = const ListToCsvConverter().convert(rows);
    final name = retailer
        ? 'PriceBook_Retailer_${_today()}.csv'
        : 'PriceBook_Full_${_today()}.csv';
    return _write(name, csv.codeUnits);
  }

  /// Retailer PDF: RP + MRP only, no DP. Printable / shareable.
  Future<Uint8List> buildRetailerPdf(List<PriceModel> models) async {
    final doc = pw.Document();
    final byBrand = <String, List<PriceModel>>{};
    for (final m in models) {
      byBrand.putIfAbsent(m.brand, () => []).add(m);
    }
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Text('Firoza Enterprise — Retailer Price List (${_today()})',
                style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          ),
          for (final brand in AppConfig.brands)
            if ((byBrand[brand] ?? const []).isNotEmpty) ...[
              pw.Text(brand,
                  style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
              pw.TableHelper.fromTextArray(
                headers: ['Model', 'Variant', 'RP', 'MRP'],
                data: byBrand[brand]!
                    .map((m) => [m.model, m.variant, '${m.rp}', '${m.mrp}'])
                    .toList(),
              ),
              pw.SizedBox(height: 12),
            ],
          pw.Text('RP = Retailer Price, MRP = Maximum Retail Price.',
              style: const pw.TextStyle(fontSize: 10)),
        ],
      ),
    );
    return doc.save();
  }

  Future<void> printRetailerPdf(List<PriceModel> models) async {
    final bytes = await buildRetailerPdf(models);
    await Printing.layoutPdf(onLayout: (_) async => bytes);
  }

  Future<File> exportRetailerPdfFile(List<PriceModel> models) async {
    final bytes = await buildRetailerPdf(models);
    return _write('PriceBook_Retailer_${_today()}.pdf', bytes);
  }

  /// WhatsApp-shareable retailer price list (text, no DP).
  String retailerWhatsAppText(List<PriceModel> models, {String? brand}) {
    final buf = StringBuffer();
    buf.writeln('Firoza Enterprise — Price List (${_today()})');
    final list =
        brand == null ? models : models.where((m) => m.brand == brand).toList();
    final byBrand = <String, List<PriceModel>>{};
    for (final m in list) {
      byBrand.putIfAbsent(m.brand, () => []).add(m);
    }
    for (final b in byBrand.keys) {
      buf.writeln('\n$b:');
      for (final m in byBrand[b]!) {
        buf.writeln('${m.model} ${m.variant} — RP ${m.rp}, MRP ${m.mrp}');
      }
    }
    return buf.toString();
  }

  /// WhatsApp text with active offers: discount offers show the
  /// effective RP next to the list RP. No DP anywhere.
  String retailerWhatsAppTextWithOffers(
    List<PriceModel> models,
    List<Offer> offers, {
    String? brand,
  }) {
    final buf = StringBuffer();
    buf.writeln('Firoza Enterprise — Price List (${_today()})');
    final list =
        brand == null ? models : models.where((m) => m.brand == brand).toList();
    final byBrand = <String, List<PriceModel>>{};
    for (final m in list) {
      byBrand.putIfAbsent(m.brand, () => []).add(m);
    }
    for (final b in byBrand.keys) {
      buf.writeln('\n$b:');
      for (final m in byBrand[b]!) {
        final offer = _bestOffer(m, offers);
        final line = StringBuffer(
            '${m.model} ${m.variant} — RP ${m.rp}, MRP ${m.mrp}');
        if (offer != null) {
          final eff = offer.effectiveRp(m.rp);
          line.write(' | অফার: ${offer.shortText}');
          if (eff != m.rp) line.write(' → RP $eff');
        }
        buf.writeln(line.toString());
      }
    }
    return buf.toString();
  }

  Offer? _bestOffer(PriceModel m, List<Offer> offers) {
    final today = DateTime.now();
    final mine = offers
        .where((o) => o.isValidOn(today) && o.appliesTo(m))
        .toList();
    if (mine.isEmpty) return null;
    int rank(Offer o) {
      if (o.modelId != null && o.modelId!.isNotEmpty) return 0;
      if (o.brand != null && o.brand!.isNotEmpty) return 1;
      return 2;
    }

    mine.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return (b.createdAt ?? DateTime(2000))
          .compareTo(a.createdAt ?? DateTime(2000));
    });
    return mine.first;
  }

  /// WhatsApp price CARD (PDF, one card per brand): big header,
  /// date, RP/MRP table + active offer + effective RP per model.
  /// This is the image-like document retailers forward on WhatsApp.
  /// RP + MRP only — DP is never in it.
  Future<Uint8List> buildRetailerPriceCardPdf(
    List<PriceModel> models,
    List<Offer> offers, {
    String? brand,
  }) async {
    final doc = pw.Document();
    final list =
        brand == null ? models : models.where((m) => m.brand == brand).toList();
    final byBrand = <String, List<PriceModel>>{};
    for (final m in list) {
      byBrand.putIfAbsent(m.brand, () => []).add(m);
    }
    final brands = brand == null ? AppConfig.brands : [brand];
    for (final b in brands) {
      final rows = byBrand[b] ?? const <PriceModel>[];
      if (rows.isEmpty) continue;
      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Container(
                width: double.infinity,
                padding: const pw.EdgeInsets.all(16),
                color: PdfColors.teal900,
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text('Firoza Enterprise',
                        style: pw.TextStyle(
                            fontSize: 24,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.white)),
                    pw.Text('মোবাইল প্রাইস লিস্ট — $b',
                        style: const pw.TextStyle(
                            fontSize: 16, color: PdfColors.white)),
                    pw.Text('তারিখ: ${_today()}  •  Konabari, Gazipur',
                        style: const pw.TextStyle(
                            fontSize: 11, color: PdfColors.white)),
                  ],
                ),
              ),
              pw.SizedBox(height: 16),
              pw.TableHelper.fromTextArray(
                headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                headers: ['মডেল', 'ভ্যারিয়েন্ট', 'RP', 'MRP', 'অফার', 'অফারের পর RP'],
                data: rows.map((m) {
                  final offer = _bestOffer(m, offers);
                  final eff = offer == null ? m.rp : offer.effectiveRp(m.rp);
                  return [
                    m.model,
                    m.variant,
                    '${m.rp}',
                    '${m.mrp}',
                    offer == null ? '—' : offer.shortText,
                    offer == null ? '—' : '$eff',
                  ];
                }).toList(),
              ),
              pw.SizedBox(height: 16),
              pw.Text(
                'RP = Retailer Price, MRP = Maximum Retail Price. '
                'অফার থাকলে "অফারের পর RP" দামে কিনতে পারবেন।',
                style: const pw.TextStyle(fontSize: 10),
              ),
            ],
          ),
        ),
      );
    }
    return doc.save();
  }

  Future<File> exportRetailerPriceCardPdf(
    List<PriceModel> models,
    List<Offer> offers, {
    String? brand,
  }) async {
    final bytes =
        await buildRetailerPriceCardPdf(models, offers, brand: brand);
    final suffix = brand == null ? 'All' : brand.replaceAll('/', '-');
    return _write('PriceBook_Card_${suffix}_${_today()}.pdf', bytes);
  }

  /// Order document (PDF): retailer, order no, date, status, items
  /// with RP / MRP, discount, totals. DP is never in an order — the
  /// order itself has no DP column, so this PDF cannot leak it.
  Future<Uint8List> buildOrderPdf(ShopOrder order, Retailer retailer) async {
    final doc = pw.Document();
    final date = order.createdAt == null
        ? _today()
        : DateFormat('dd-MM-yyyy').format(order.createdAt!);
    String fmt(double v) =>
        v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Text('Firoza Enterprise — Order ${order.orderNo}',
                style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
          ),
          pw.Text('দোকান: ${retailer.shopName} (${retailer.name})'),
          pw.Text('ফোন: ${retailer.phone}'),
          if (retailer.address.isNotEmpty)
            pw.Text('ঠিকানা: ${retailer.address}'),
          pw.Text('তারিখ: $date  •  অবস্থা: ${order.statusLabel}'),
          if (order.note.isNotEmpty) pw.Text('নোট: ${order.note}'),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: ['মডেল', 'ভ্যারিয়েন্ট', 'পরিমাণ', 'RP', 'MRP', 'মোট (RP)'],
            data: order.items
                .map((i) => [
                      i.model,
                      i.variant,
                      '${i.qty}',
                      fmt(i.rp),
                      fmt(i.mrp),
                      fmt(i.lineTotal),
                    ])
                .toList(),
          ),
          pw.SizedBox(height: 12),
          pw.Text('মোট MRP: ${fmt(order.totalMrp)} টাকা'),
          if (order.discount > 0)
            pw.Text('ছাড়: -${fmt(order.discount)} টাকা'),
          pw.Text('মোট RP: ${fmt(order.totalRp)} টাকা',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 12),
          pw.Text(
            'RP = Retailer Price, MRP = Maximum Retail Price. '
            'ডেলিভারি হওয়া অর্ডারের টাকা বাকি হিসাবে যোগ হয়।',
            style: const pw.TextStyle(fontSize: 10),
          ),
        ],
      ),
    );
    return doc.save();
  }

  Future<File> exportOrderPdfFile(ShopOrder order, Retailer retailer) async {
    final bytes = await buildOrderPdf(order, retailer);
    return _write('Order_${order.orderNo}.pdf', bytes);
  }

  Future<void> printOrderPdf(ShopOrder order, Retailer retailer) async {
    final bytes = await buildOrderPdf(order, retailer);
    await Printing.layoutPdf(onLayout: (_) async => bytes);
  }

  Future<void> shareFile(File file, {String subject = 'Firoza PriceBook'}) async {
    await Share.shareXFiles([XFile(file.path)], subject: subject);
  }

  Future<void> shareText(String text) async {
    await Share.share(text);
  }
}
