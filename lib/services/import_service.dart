import 'dart:convert';
import 'dart:typed_data';
import 'package:csv/csv.dart';
import 'package:excel/excel.dart';
import '../config/app_config.dart';
import '../models/price_model.dart';

/// One parsed row before it is applied.
class ImportRow {
  final PriceModel model;
  final bool isUpdate; // false = new model
  final bool mrpAssumed; // MRP was missing → MRP = RP
  final String? error;
  final int sourceLine;
  /// Effective From date from the file (if any). When set and in the
  /// future, the row is a SCHEDULED price, not an immediate overwrite.
  final DateTime? effectiveFrom;

  const ImportRow({
    required this.model,
    this.isUpdate = false,
    this.mrpAssumed = false,
    this.error,
    required this.sourceLine,
    this.effectiveFrom,
  });

  bool get hasError => error != null;

  bool get isScheduled {
    if (effectiveFrom == null) return false;
    final today = DateTime.now();
    final d = DateTime(today.year, today.month, today.day);
    return effectiveFrom!.isAfter(d);
  }
}

class ImportPreview {
  final List<ImportRow> rows;
  final List<String> sheetNotes; // e.g. empty-sheet reports
  final String detectedBrand;
  const ImportPreview({
    required this.rows,
    this.sheetNotes = const [],
    this.detectedBrand = '',
  });

  List<ImportRow> get newRows => rows.where((r) => !r.hasError && !r.isUpdate).toList();
  List<ImportRow> get updateRows => rows.where((r) => !r.hasError && r.isUpdate).toList();
  List<ImportRow> get errorRows => rows.where((r) => r.hasError).toList();

  /// Rows whose Effective From date is in the future — saved as
  /// scheduled prices, current price untouched.
  List<ImportRow> get scheduledRows =>
      rows.where((r) => !r.hasError && r.isScheduled).toList();
}

/// Company-file import (Excel .xlsx + CSV).
///
/// Handles BOTH:
///  (a) template CSV with a Brand column, and
///  (b) company files with NO Brand column — brand is inferred from the
///      file name / sheet name, or picked manually by the user.
///
/// Company header variants recognised (case-insensitive, whole-sheet
/// header search so title rows above the header are fine):
///   Model Name / Product Name / Model
///   Varient (misspelt) / Variant
///   SL No (ignored), DP / RP / MRP
/// All sheets are read (not just the first); an empty sheet is reported
/// separately instead of failing silently (e.g. Samsung "Update").
/// "A100C (3+128)" is split into model "A100C" + variant "3+128".
/// MRP-less rows (Itel V110 / V112) do NOT error: MRP = RP, flagged.
class ImportService {
  static const _modelHeaders = ['model name', 'product name', 'model'];
  static const _variantHeaders = ['varient', 'variant', 'ram/rom', 'ram + rom'];
  static const _dpHeaders = ['dp', 'dealer price', 'd.p.'];
  static const _rpHeaders = ['rp', 'retailer price', 'retail price', 'r.p.'];
  static const _mrpHeaders = ['mrp', 'm.r.p.', 'maximum retail price'];
  static const _brandHeaders = ['brand'];
  static const _codeHeaders = ['code', 'model code'];
  static const _colorHeaders = ['color', 'colour'];
  // Effective From: optional. Future date = scheduled price.
  static const _effectiveHeaders = [
    'effective from',
    'effective date',
    'effective_from',
    'effective',
    'কার্যকর তারিখ'
  ];

  String inferBrandFromName(String fileName, String sheetName) {
    final hay = '${fileName.toLowerCase()} ${sheetName.toLowerCase()}';
    for (final b in AppConfig.brands) {
      final key = b.toLowerCase().split('/').first; // Realme from Realme/Xiaomi
      if (hay.contains(key)) return b;
      if (b == 'Realme/Xiaomi' &&
          (hay.contains('realme') || hay.contains('xiaomi') || hay.contains('mi'))) {
        return b;
      }
    }
    return '';
  }

  /// Split "A100C (3+128)" → ("A100C", "3+128"). Otherwise ("name", "").
  (String, String) splitInNameVariant(String raw) {
    final m = RegExp(r'^(.*?)\s*\(([^)]+)\)\s*$').firstMatch(raw.trim());
    if (m == null) return (raw.trim(), '');
    final inside = m.group(2)!.trim();
    // Only treat it as a variant when it looks like RAM+ROM (contains + or GB).
    if (inside.contains('+') || inside.toLowerCase().contains('gb')) {
      return (m.group(1)!.trim(), inside);
    }
    return (raw.trim(), '');
  }

  double? _parsePrice(dynamic v) {
    if (v == null) return null;
    final s = v.toString().replaceAll(',', '').replaceAll('৳', '').trim();
    if (s.isEmpty) return null;
    return double.tryParse(s);
  }

  String _cell(dynamic cell) {
    if (cell == null) return '';
    final v = cell is Data ? cell.value : cell;
    if (v == null) return '';
    if (v is TextCellValue) return v.value.trim();
    if (v is DoubleCellValue) {
      return v.value % 1 == 0 ? v.value.toInt().toString() : v.value.toString();
    }
    if (v is IntCellValue) return v.value.toString();
    if (v is FormulaCellValue) return v.formula;
    if (v is BoolCellValue) return v.value.toString();
    if (v is DateTime) return v.toIso8601String().split('T').first;
    return v.toString().trim();
  }

  /// Parse a date cell: yyyy-MM-dd, dd-MM-yyyy, dd/MM/yyyy, yyyy/MM/dd.
  DateTime? _parseDate(String s) {
    final t = s.trim();
    if (t.isEmpty) return null;
    final iso = DateTime.tryParse(t);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);
    for (final sep in ['-', '/', '.']) {
      final parts = t.split(sep);
      if (parts.length != 3) continue;
      final a = int.tryParse(parts[0]);
      final b = int.tryParse(parts[1]);
      final c = int.tryParse(parts[2]);
      if (a == null || b == null || c == null) continue;
      // yyyy-MM-dd
      if (parts[0].length == 4) {
        final d = DateTime.tryParse('$a-${b.toString().padLeft(2, '0')}-'
            '${c.toString().padLeft(2, '0')}');
        if (d != null) return d;
      }
      // dd-MM-yyyy
      if (parts[2].length == 4) {
        final d = DateTime.tryParse('$c-${b.toString().padLeft(2, '0')}-'
            '${a.toString().padLeft(2, '0')}');
        if (d != null) return d;
      }
    }
    return null;
  }

  int _findHeader(Map<String, int> cols, List<String> candidates) {
    for (final c in candidates) {
      if (cols.containsKey(c)) return cols[c]!;
    }
    return -1;
  }

  /// Parse raw CSV bytes → preview.
  ImportPreview parseCsv(
    Uint8List bytes, {
    required String fileName,
    String manualBrand = '',
  }) {
    final text = utf8.decode(bytes, allowMalformed: true).replaceAll('\uFEFF', '');
    final table = const CsvToListConverter().convert(text);
    final rows = _rowsFromTable(
      table.map((r) => r.map((c) => c?.toString() ?? '').toList()).toList(),
      fileName: fileName,
      sheetName: '',
      manualBrand: manualBrand,
    );
    return rows;
  }

  /// Parse raw .xlsx bytes → preview (all sheets).
  ImportPreview parseExcel(
    Uint8List bytes, {
    required String fileName,
    String manualBrand = '',
  }) {
    final excel = Excel.decodeBytes(bytes);
    final allRows = <ImportRow>[];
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
      notes.add('ফাইলে কোনো দাম পাওয়া যায়নি');
    }
    return ImportPreview(rows: allRows, sheetNotes: notes, detectedBrand: detected);
  }

  ImportPreview _rowsFromTable(
    List<List<String>> table, {
    required String fileName,
    required String sheetName,
    String manualBrand = '',
    int lineOffset = 0,
  }) {
    // Find the header row anywhere in the sheet (title rows allowed above).
    var headerIdx = -1;
    Map<String, int> cols = {};
    for (var i = 0; i < table.length && i < 30; i++) {
      final map = <String, int>{};
      for (var j = 0; j < table[i].length; j++) {
        final h = table[i][j].trim().toLowerCase();
        if (h.isNotEmpty) map[h] = j;
      }
      final hasModel = _modelHeaders.any(map.containsKey);
      final hasPrice = _dpHeaders.any(map.containsKey) ||
          _rpHeaders.any(map.containsKey) ||
          _mrpHeaders.any(map.containsKey);
      if (hasModel && hasPrice) {
        headerIdx = i;
        cols = map;
        break;
      }
    }
    if (headerIdx == -1) {
      final label = sheetName.isEmpty ? fileName : '$fileName / $sheetName';
      return ImportPreview(
        rows: const [],
        sheetNotes: ['$label: খালি শিট — কোনো দাম পাওয়া যায়নি'],
      );
    }

    final modelCol = _findHeader(cols, _modelHeaders);
    final variantCol = _findHeader(cols, _variantHeaders);
    final dpCol = _findHeader(cols, _dpHeaders);
    final rpCol = _findHeader(cols, _rpHeaders);
    final mrpCol = _findHeader(cols, _mrpHeaders);
    final brandCol = _findHeader(cols, _brandHeaders);
    final codeCol = _findHeader(cols, _codeHeaders);
    final colorCol = _findHeader(cols, _colorHeaders);
    final effectiveCol = _findHeader(cols, _effectiveHeaders);

    final detectedBrand =
        manualBrand.isNotEmpty ? manualBrand : inferBrandFromName(fileName, sheetName);
    final rows = <ImportRow>[];
    String cellAt(List<String> r, int col) =>
        (col >= 0 && col < r.length) ? r[col].trim() : '';

    for (var i = headerIdx + 1; i < table.length; i++) {
      final r = table[i];
      if (r.every((c) => c.trim().isEmpty)) continue;
      final lineNo = lineOffset + i + 1;
      final rawModel = cellAt(r, modelCol);
      if (rawModel.isEmpty) continue;

      final brand = brandCol >= 0 && cellAt(r, brandCol).isNotEmpty
          ? cellAt(r, brandCol)
          : detectedBrand;
      final (modelName, inNameVariant) = splitInNameVariant(rawModel);
      var variant = variantCol >= 0 ? cellAt(r, variantCol) : '';
      if (variant.isEmpty) variant = inNameVariant;

      final dp = dpCol >= 0 ? _parsePrice(cellAt(r, dpCol)) : null;
      final rp = rpCol >= 0 ? _parsePrice(cellAt(r, rpCol)) : null;
      final mrpRaw = mrpCol >= 0 ? _parsePrice(cellAt(r, mrpCol)) : null;
      final effectiveFrom =
          effectiveCol >= 0 ? _parseDate(cellAt(r, effectiveCol)) : null;

      String? error;
      if (brand.isEmpty) {
        error = 'ব্র্যান্ড বোঝা যায়নি — ফাইলের নামে ব্র্যান্ড লিখুন বা উপরে ব্র্যান্ড বেছে দিন';
      } else if (dp == null || rp == null) {
        error = 'DP বা RP খালি / সংখ্যা নয়';
      } else if (dp > rp) {
        error = 'DP, RP-র বেশি ($dp > $rp)';
      }
      final mrpAssumed = error == null && mrpRaw == null;
      final mrp = mrpRaw ?? rp ?? 0;
      if (error == null && mrp < rp) {
        error = 'MRP, RP-র কম ($mrp < $rp)';
      }

      rows.add(ImportRow(
        model: PriceModel(
          id: '',
          brand: brand,
          model: modelName,
          code: cellAt(r, codeCol),
          variant: variant,
          color: cellAt(r, colorCol),
          dp: dp ?? 0,
          rp: rp ?? 0,
          mrp: mrp,
          note: mrpAssumed ? 'MRP = RP ধরা হয়েছে (সোর্সে MRP ছিল না)' : '',
        ),
        mrpAssumed: mrpAssumed,
        error: error,
        sourceLine: lineNo,
        effectiveFrom: effectiveFrom,
      ));
    }
    return ImportPreview(rows: rows, detectedBrand: detectedBrand);
  }

  /// Mark preview rows as new vs update against existing keys.
  ImportPreview markUpdates(ImportPreview preview, Set<String> existingKeys) {
    final rows = preview.rows.map((r) {
      if (r.hasError) return r;
      return ImportRow(
        model: r.model,
        isUpdate: existingKeys.contains(r.model.key),
        mrpAssumed: r.mrpAssumed,
        error: r.error,
        sourceLine: r.sourceLine,
        effectiveFrom: r.effectiveFrom,
      );
    }).toList();
    return ImportPreview(
        rows: rows,
        sheetNotes: preview.sheetNotes,
        detectedBrand: preview.detectedBrand);
  }
}
