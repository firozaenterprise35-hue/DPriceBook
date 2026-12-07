import '../models/price_model.dart';
import '../models/stock_item.dart';
import 'audit_service.dart';
import 'supabase_service.dart';

/// Stock (gudam hisab) against Supabase Postgres.
///
/// Staff only — retailers never query these tables (RLS blocks them
/// too). Stock value is qty x DP, so it must never reach a retailer.
class StockService {
  static const _table = 'stock_items';
  static const _historyTable = 'stock_history';

  /// All stock rows, joined with the price book for brand / model /
  /// DP / RP / MRP. Only rows whose model still exists are returned.
  Future<List<StockItem>> fetchStock() async {
    final client = SupabaseService.client;
    final stockRows = await client.from(_table).select().order('updated_at');
    final modelRows = await client
        .from('models')
        .select('id, brand, model, variant, dp, rp, mrp')
        .eq('is_deleted', false);
    final byId = <String, Map<String, dynamic>>{};
    for (final raw in (modelRows as List)) {
      final m = Map<String, dynamic>.from(raw as Map);
      byId[(m['id'] ?? '').toString()] = m;
    }
    final out = <StockItem>[];
    for (final raw in (stockRows as List)) {
      final row = Map<String, dynamic>.from(raw as Map);
      final model = byId[(row['model_id'] ?? '').toString()];
      if (model == null) continue;
      out.add(StockItem.fromJson({
        ...row,
        'brand': model['brand'],
        'model': model['model'],
        'variant': model['variant'],
        'dp': model['dp'],
        'rp': model['rp'],
        'mrp': model['mrp'],
      }));
    }
    out.sort((a, b) =>
        '${a.brand} ${a.model} ${a.variant}'
            .compareTo('${b.brand} ${b.model} ${b.variant}'));
    return out;
  }

  /// Stock row for one model + location, or null.
  Future<StockItem?> stockFor(String modelId,
      {String location = 'Main Location'}) async {
    final row = await SupabaseService.client
        .from(_table)
        .select()
        .eq('model_id', modelId)
        .eq('location', location)
        .maybeSingle();
    if (row == null) return null;
    return StockItem.fromJson(Map<String, dynamic>.from(row as Map));
  }

  /// Qty reserved by confirmed (not yet delivered) orders.
  Future<int> reservedQty(String modelId) async {
    final rows = await SupabaseService.client
        .from('order_items')
        .select('qty, orders!inner(status)')
        .eq('model_id', modelId)
        .eq('orders.status', 'confirmed');
    var total = 0;
    for (final raw in (rows as List)) {
      final m = Map<String, dynamic>.from(raw as Map);
      final q = m['qty'];
      total += q is num ? q.toInt() : int.tryParse('$q') ?? 0;
    }
    return total;
  }

  /// Sellable right now = on hand - confirmed reservations.
  Future<int> availableQty(String modelId,
      {String location = 'Main Location'}) async {
    final stock = await stockFor(modelId, location: location);
    final onHand = stock?.qty ?? 0;
    final reserved = await reservedQty(modelId);
    final avail = onHand - reserved;
    return avail < 0 ? 0 : avail;
  }

  /// Set the on-hand qty (Troyee closing Import writes the snapshot,
  /// it does NOT add). Writes stock_history + audit.
  Future<void> setStock({
    required String modelId,
    required int qty,
    String location = 'Main Location',
    String reason = 'adjustment',
    String reference = '',
    String byName = '',
  }) async {
    if (qty < 0) throw ArgumentError('স্টক 0-এর কম হতে পারবে না');
    final client = SupabaseService.client;
    final before = await stockFor(modelId, location: location);
    final beforeQty = before?.qty ?? 0;
    await client.from(_table).upsert(
      {
        'model_id': modelId,
        'location': location,
        'qty': qty,
        'updated_by': client.auth.currentUser?.id,
      },
      onConflict: 'model_id,location',
    );
    await _insertHistory(
      modelId: modelId,
      location: location,
      before: beforeQty,
      after: qty,
      reason: reason,
      reference: reference,
    );
    await AuditService().log(
      action: reason == 'import' ? 'stock_import' : 'stock_adjust',
      entityType: 'stock',
      entityId: modelId,
      userName: byName,
      details: {
        'location': location,
        'before': beforeQty,
        'after': qty,
        'reason': reason,
        'reference': reference,
      },
    );
  }

  /// Add (or subtract) qty. Negative delta never goes below 0.
  Future<int> adjustStock({
    required String modelId,
    required int delta,
    String location = 'Main Location',
    String reason = 'adjustment',
    String reference = '',
    String byName = '',
  }) async {
    final before = await stockFor(modelId, location: location);
    final beforeQty = before?.qty ?? 0;
    var after = beforeQty + delta;
    if (after < 0) after = 0;
    await setStock(
      modelId: modelId,
      qty: after,
      location: location,
      reason: reason,
      reference: reference,
      byName: byName,
    );
    return after;
  }

  /// Change the low-stock threshold for one model.
  Future<void> setLowThreshold({
    required String modelId,
    required int threshold,
    String location = 'Main Location',
  }) async {
    if (threshold < 0) {
      throw ArgumentError('কম স্টকের সীমা 0-এর কম হতে পারবে না');
    }
    final before = await stockFor(modelId, location: location);
    if (before == null) {
      await SupabaseService.client.from(_table).insert({
        'model_id': modelId,
        'location': location,
        'qty': 0,
        'low_threshold': threshold,
      });
      return;
    }
    await SupabaseService.client
        .from(_table)
        .update({'low_threshold': threshold})
        .eq('id', before.id);
  }

  /// History timeline for one model (newest first).
  Future<List<StockHistory>> historyFor(String modelId,
      {int limit = 50}) async {
    final rows = await SupabaseService.client
        .from(_historyTable)
        .select()
        .eq('model_id', modelId)
        .order('created_at', ascending: false)
        .limit(limit);
    return (rows as List)
        .map((e) => StockHistory.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> _insertHistory({
    required String modelId,
    required String location,
    required int before,
    required int after,
    required String reason,
    String reference = '',
  }) async {
    await SupabaseService.client.from(_historyTable).insert({
      'model_id': modelId,
      'location': location,
      'qty_before': before,
      'qty_after': after,
      'change': after - before,
      'reason': reason,
      'reference': reference,
      'created_by': SupabaseService.client.auth.currentUser?.id,
    });
  }
}

/// Dashboard stock totals (computed in Dart from joined rows).
class StockSummary {
  final int totalQty;
  final double totalDpValue;
  final double totalMrpValue;
  final int lowCount;
  const StockSummary({
    this.totalQty = 0,
    this.totalDpValue = 0,
    this.totalMrpValue = 0,
    this.lowCount = 0,
  });

  double get potentialProfit => totalMrpValue - totalDpValue;

  factory StockSummary.fromItems(List<StockItem> items) {
    var qty = 0;
    var dp = 0.0;
    var mrp = 0.0;
    var low = 0;
    for (final s in items) {
      qty += s.qty;
      dp += s.dpValue;
      mrp += s.mrpValue;
      if (s.isLow) low++;
    }
    return StockSummary(
        totalQty: qty, totalDpValue: dp, totalMrpValue: mrp, lowCount: low);
  }
}

/// Helper used by the stock import: a price-book model looked up by
/// the normalised key built from a Troyee row name.
PriceModel? findModelForStockRow(
  List<PriceModel> models,
  String rawName,
  String variant,
) {
  final candidates = matchModelsForStockRow(models, rawName, variant);
  return candidates.length == 1 ? candidates.first : null;
}

/// All price-book models that could match a Troyee row name.
/// Empty list = unmatched, more than one = ambiguous (user picks).
List<PriceModel> matchModelsForStockRow(
  List<PriceModel> models,
  String rawName,
  String variant,
) {
  final name = _normStockName(rawName);
  final varNorm = _normVariant(variant);
  final byKey = <PriceModel>[];
  for (final m in models) {
    final modelKeys = _modelKeys(m);
    if (!modelKeys.contains(name)) continue;
    if (varNorm.isEmpty) {
      byKey.add(m);
    } else if (_normVariant(m.variant) == varNorm) {
      byKey.add(m);
    }
  }
  // With a variant in the row, only exact variant matches count.
  // Without one, every variant of that model is a candidate.
  return byKey;
}

/// Normalised keys for a price-book model: with and without the
/// leading brand word, so "Honor 600" and "600" both match.
Set<String> _modelKeys(PriceModel m) {
  final full = _normStockName('${m.brand} ${m.model}');
  final bare = _normStockName(m.model);
  return {full, bare};
}

/// "Live Demo Hot 70" -> "hot70"; "X5c(4+128)" -> "x5c";
/// "Smart 20(4+128)" -> "smart20". Variant is split off first.
String _normStockName(String raw) {
  var s = raw.toLowerCase().trim();
  // Split off an in-name variant: "X5c(4+128)" -> "X5c".
  final paren = RegExp(r'^(.*?)\s*\([^)]+\)\s*$').firstMatch(s);
  if (paren != null) s = paren.group(1)!.trim();
  // Troyee demo units: "live demo hot 70", "live note 60".
  s = s.replaceFirst(RegExp(r'^live\s*demo\s+'), '');
  s = s.replaceFirst(RegExp(r'^live\s+'), '');
  // Keep letters + digits only: "hot-70" == "hot 70" == "hot70".
  s = s.replaceAll(RegExp(r'[^a-z0-9]'), '');
  return s;
}

String _normVariant(String variant) {
  return variant
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9+]'), '')
      .trim();
}
