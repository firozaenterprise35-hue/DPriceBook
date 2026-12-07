import 'dart:convert';
import 'dart:typed_data';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import '../config/app_config.dart';
import '../models/price_model.dart';
import 'import_service.dart';
import 'stock_service.dart';

/// One parsed Troyee stock row before it is applied.
class StockImportRow {
  final String rawName; // as printed in the Troyee report
  final String group; // e.g. Smartphone / Live Demo / mobile Set
  final String model; // name without the in-name variant
  final String variant; // e.g. 4+128
  final int qty;
  final double rate; // Troyee Rate (purchase rate, ~ DP)
  final String brand;
  final String location;
  final int sourceLine;

  /// matched | ambiguous | unmatched | error
  final String matchStatus;
  final String? matchedModelId;
  final List<PriceModel> candidates;
  final String? error;

  const StockImportRow({
    required this.rawName,
    this.group = '',
    required this.model,
    this.variant = '',
    required this.qty,
    this.rate = 0,
    this.brand = '',
    this.location = 'Main Location',
    required this.sourceLine,
    this.matchStatus = 'unmatched',
    this.matchedModelId,
    this.candidates = const [],
    this.error,
  });

  bool get hasError => error != null;
  bool get isMatched => matchStatus == 'matched';
  bool get isAmbiguous => matchStatus == 'ambiguous';

  StockImportRow copyWith({
    String? matchStatus,
    String? matchedModelId,
    List<PriceModel>? candidates,
    String? error,
    String? brand,
  }) {
    return StockImportRow(
      rawName: rawName,
      group: group,
      model: model,
      variant: variant,
      qty: qty,
      rate: rate,
      brand: brand ?? this.brand,
      location: location,
      sourceLine: sourceLine,
      matchStatus: matchStatus ?? this.matchStatus,
      matchedModelId: matchedModelId ?? this.matchedModelId,
      candidates: candidates ?? this.candidates,
      error: error ?? this.error,
    );
  }
}

class StockImportPreview {
  final List<StockImportRow> rows;
  final List<String> sheetNotes;
  final String detectedBrand;
  const StockImportPreview({
    required this.rows,
    this.sheetNotes = const [],
    this.detectedBrand = '',
  });

  List<StockImportRow> get matchedRows =>
      rows.where((r) => r.isMatched).toList();
  List<StockImportRow> get ambiguousRows =>
      rows.where((r) => r.isAmbiguous).toList();
  List<StockImportRow> get unmatchedRows => rows
      .where((r) => !r.isMatched && !r.isAmbiguous && !r.hasError)
      .toList();
  List<StockImportRow> get errorRows => rows.where((r) => r.hasError).toList();
}

/// Troyee closing-stock Import.
///
/// Troyee Enterprise has NO public API, so this is a FILE import:
/// the Troyee "Stock Summary (Groupwise) — Closing" report, saved as
/// .xlsx or .csv, is read here and matched to PriceBook models.
///
/// The real Troyee files are .xls (old BIFF format) — the Flutter
/// `excel` package cannot read .xls at all, so a .xls file is
/// refused with a clear message: open it in Excel and Save As .xlsx
/// (or export CSV from Troyee). .xlsx / .csv work directly.
///
/// Real Troyee layout (from the 2026-11-25 files):
///   sheet 'INV_STOCK_SUMMARY_CLOSING.rpt', title rows on top,
///   header rows "Particulars" / "Qty | Rate | Value",
///   group rows ("Smartphone", "Live Demo", "mobile Set"),
///   item rows "X5c(4+128) | 12 | pcs | 15140 | 181680",
///   "Sub Total" / "Grand Total" rows and a "Printed From Troyee..."
///   footer. Item names may carry the variant in brackets
///   ("X5c(4+128)", "Smart 20(4+128)") and demo units are
///   prefixed "Live Demo " / "live ".
/// A plain template CSV (Brand,Model,Variant,Qty,Location,Rate)
/// is read the same way, by header search.
class StockImportService {
  static const _nameHeaders = [
    'particulars',
    'item',
    'item name',
    'model name',
    'product name',
    'model',
  ];
  static const _qtyHeaders = ['qty', 'quantity', 'stock', 'qty (pcs)'];
  static const _rateHeaders = ['rate', 'purchase rate', 'cost'];
  static const _locationHeaders = ['location', 'godown', 'store'];
  static const _brandHeaders = ['brand'];

  static const _skipContains = [
    'sub total',
    'grand total',
    'particulars',
    'stock summary',
    'printed from',
    'closing',
    'address',
    '(in bdt)',
    'report dt',
    'qty',
  ];

  final _priceImport = ImportService();

  String inferBrand(String fileName, String sheetName) =>
      _priceImport.inferBrandFromName(fileName, sheetName);

  String _cell(dynamic cell) {
    if (cell == null) return '';
    final v = cell is Data ? cell.value : cell;
    if (v == null) return '';
    if (v is TextCellValue) return v.value.trim();
    if (v is DoubleCellValue) {
      return v.value % 1 == 0 ? v.value.toInt().toString() : v.value.toString();
    }
    if (v is IntCellValue) return v.value.toString();
    if (v is BoolCellValue) return v.value.toString();
    if (v is DateTime) return v.toIso8601String().split('T').first;
    return v.toString().trim();
  }

  int? _parseQty(String s) {
    final t = s
        .replaceAll(',', '')
        .replaceAll('pcs', '')
        .replaceAll('পিস', '')
        .trim();
    if (t.isEmpty) return null;
    final d = double.tryParse(t);
    if (d == null) return null;
    return d.toInt();
  }

  double? _parseRate(String s) {
    final t = s.replaceAll(',', '').replaceAll('৳', '').trim();
    if (t.isEmpty) return null;
    return double.tryParse(t);
  }

  bool _isSkipRow(String name) {
    final lower = name.toLowerCase().trim();
    if (lower.isEmpty) return true;
    for (final p in _skipContains) {
      if (lower.contains(p)) return true;
    }
    return false;
  }

  /// Parse a stock CSV file.
  StockImportPreview parseCsv(
    Uint8List bytes, {
    required String fileName,
    String manualBrand = '',
    String location = 'Main Location',
  }) {
    final text =
        utf8.decode(bytes, allowMalformed: true).replaceAll('\uFEFF', '');
    final table = const CsvToListConverter().convert(text);
    final rows = _rowsFromTable(
      table.map((r) => r.map((c) => c?.toString() ?? '').toList()).toList(),
      fileName: fileName,
      sheetName: '',
      manualBrand: manualBrand,
      location: location,
    );
    return rows;
  }

  /// Parse a stock .xlsx file (all sheets). A .xls file is refused
  /// with a clear message — it must be saved as .xlsx first.
  StockImportPreview parseExcel(
    Uint8List bytes, {
    required String fileName,
    String manualBrand = '',
    String location = 'Main Location',
  }) {
    if (fileName.toLowerCase().endsWith('.xls')) {
      throw const FormatException(
          'এই ফাইল .xls (পুরনো ফরম্যাট) — Flutter-এর excel প্যাকেজ .xls পড়তে পারে না। '
          'ফাইলটি Excel-এ খুলে File > Save As > .xlsx হিসেবে সংরক্ষণ করুন, তারপর আবার Import করুন। '
          'অথবা Troyee থেকে CSV নিয়ে Import করুন।');
    }
    final excel = Excel.decodeBytes(bytes);
    final allRows = <StockImportRow>[];
    final notes = <String>[];
    var detected = '';
    var lineOffset = 0;
    for (final sheetName in excel.tables.keys) {
      final table = excel.tables[sheetName]!;
      final stringRows =
          table.rows.map((row) => row.map((c) => _cell(c)).toList()).toList();
      final preview = _rowsFromTable(
        stringRows,
        fileName: fileName,
        sheetName: sheetName,
        manualBrand: manualBrand,
        location: location,
        lineOffset: lineOffset,
      );
      lineOffset += stringRows.length;
      if (preview.rows.isEmpty && preview.sheetNotes.isNotEmpty) {
        notes.addAll(preview.sheetNotes);
      } else {
        allRows.addAll(preview.rows);
        notes.addAll(preview.sheetNotes);
        if (detected.isEmpty) detected = preview.detectedBrand;
      }
    }
    if (allRows.isEmpty && notes.isEmpty) {
      notes.add('ফাইলে কোনো স্টক পাওয়া যায়নি');
    }
    return StockImportPreview(
        rows: allRows, sheetNotes: notes, detectedBrand: detected);
  }

  StockImportPreview _rowsFromTable(
    List<List<String>> table, {
    required String fileName,
    required String sheetName,
    String manualBrand = '',
    String location = 'Main Location',
    int lineOffset = 0,
  }) {
    final detectedBrand = manualBrand.isNotEmpty
        ? manualBrand
        : inferBrand(fileName, sheetName);

    // --- Mode 1: a real header row (template CSV / converted sheet) ---
    var headerIdx = -1;
    Map<String, int> cols = {};
    for (var i = 0; i < table.length && i < 30; i++) {
      final map = <String, int>{};
      for (var j = 0; j < table[i].length; j++) {
        final h = table[i][j].trim().toLowerCase();
        if (h.isNotEmpty) map[h] = j;
      }
      final hasName = _nameHeaders.any(map.containsKey);
      final hasQty = _qtyHeaders.any(map.containsKey);
      if (hasName && hasQty) {
        headerIdx = i;
        cols = map;
        break;
      }
    }
    if (headerIdx >= 0) return _rowsFromHeaderTable(
      table,
      headerIdx,
      cols,
      detectedBrand: detectedBrand,
      location: location,
      lineOffset: lineOffset,
    );

    // --- Mode 2: Troyee report layout (no usable header row) ---
    // Item row = col0 = name, col1 = numeric qty, col2 = 'pcs',
    // col3 = rate, col4 = value. Group row = only col0 filled.
    final rows = <StockImportRow>[];
    var group = '';
    for (var i = 0; i < table.length; i++) {
      final r = table[i];
      if (r.isEmpty || r.every((c) => c.trim().isEmpty)) continue;
      final first = r[0].trim();
      final rest = r.length > 1 ? r.sublist(1) : const <String>[];
      final restEmpty = rest.every((c) => c.trim().isEmpty);
      if (restEmpty) {
        // A lone label: a group header ("Smartphone", "Live Demo")
        // or a title / footer line. Keep groups, skip the rest.
        if (!_isSkipRow(first) && !first.contains(' to ') && first.length < 40) {
          group = first;
        }
        continue;
      }
      if (_isSkipRow(first)) continue;
      final qty = r.length > 1 ? _parseQty(r[1]) : null;
      if (qty == null) continue; // not an item row (e.g. "Qty | Rate | Value")
      final rate = r.length > 3 ? _parseRate(r[3]) ?? 0 : 0;
      final (modelName, inNameVariant) =
          _priceImport.splitInNameVariant(first);
      rows.add(StockImportRow(
        rawName: first,
        group: group,
        model: modelName,
        variant: inNameVariant,
        qty: qty,
        rate: rate,
        brand: detectedBrand,
        location: location,
        sourceLine: lineOffset + i + 1,
      ));
    }
    if (rows.isEmpty) {
      final label = sheetName.isEmpty ? fileName : '$fileName / $sheetName';
      return StockImportPreview(
        rows: const [],
        sheetNotes: ['$label: খালি শিট — কোনো স্টক পাওয়া যায়নি'],
        detectedBrand: detectedBrand,
      );
    }
    return StockImportPreview(rows: rows, detectedBrand: detectedBrand);
  }

  StockImportPreview _rowsFromHeaderTable(
    List<List<String>> table,
    int headerIdx,
    Map<String, int> cols, {
    required String detectedBrand,
    required String location,
    required int lineOffset,
  }) {
    int find(List<String> candidates) {
      for (final c in candidates) {
        if (cols.containsKey(c)) return cols[c]!;
      }
      return -1;
    }

    final nameCol = find(_nameHeaders);
    final qtyCol = find(_qtyHeaders);
    final rateCol = find(_rateHeaders);
    final locationCol = find(_locationHeaders);
    final brandCol = find(_brandHeaders);
    final rows = <StockImportRow>[];
    String cellAt(List<String> r, int col) =>
        (col >= 0 && col < r.length) ? r[col].trim() : '';
    for (var i = headerIdx + 1; i < table.length; i++) {
      final r = table[i];
      if (r.every((c) => c.trim().isEmpty)) continue;
      final rawName = cellAt(r, nameCol);
      if (rawName.isEmpty || _isSkipRow(rawName)) continue;
      final qty = _parseQty(cellAt(r, qtyCol));
      if (qty == null) {
        rows.add(StockImportRow(
          rawName: rawName,
          model: rawName,
          qty: 0,
          brand: detectedBrand,
          location: location,
          sourceLine: lineOffset + i + 1,
          matchStatus: 'error',
          error: 'Qty সংখ্যা নয়',
        ));
        continue;
      }
      final (modelName, inNameVariant) =
          _priceImport.splitInNameVariant(rawName);
      rows.add(StockImportRow(
        rawName: rawName,
        model: modelName,
        variant: inNameVariant,
        qty: qty,
        rate: rateCol >= 0 ? _parseRate(cellAt(r, rateCol)) ?? 0 : 0,
        brand: brandCol >= 0 && cellAt(r, brandCol).isNotEmpty
            ? cellAt(r, brandCol)
            : detectedBrand,
        location: locationCol >= 0 && cellAt(r, locationCol).isNotEmpty
            ? cellAt(r, locationCol)
            : location,
        sourceLine: lineOffset + i + 1,
      ));
    }
    return StockImportPreview(rows: rows, detectedBrand: detectedBrand);
  }

  /// Match every row against the price book. Exactly one candidate
  /// = matched, several = ambiguous, none = unmatched.
  StockImportPreview markMatches(
      StockImportPreview preview, List<PriceModel> models) {
    final rows = preview.rows.map((row) {
      if (row.hasError) return row;
      final candidates = matchModelsForStockRow(models, row.rawName, row.variant);
      if (candidates.length == 1) {
        return row.copyWith(
          matchStatus: 'matched',
          matchedModelId: candidates.first.id,
          candidates: candidates,
        );
      }
      if (candidates.length > 1) {
        return row.copyWith(
          matchStatus: 'ambiguous',
          candidates: candidates,
        );
      }
      return row.copyWith(matchStatus: 'unmatched');
    }).toList();
    return StockImportPreview(
      rows: rows,
      sheetNotes: preview.sheetNotes,
      detectedBrand: preview.detectedBrand,
    );
  }
}
