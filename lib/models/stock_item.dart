/// One stock row: how many pieces of a model are on hand at a location.
/// Stock NEVER goes to retailers — no retailer view exists for it.
class StockItem {
  final String id;
  final String modelId;
  final String location;
  final int qty;
  final int lowThreshold;
  final DateTime? updatedAt;

  // Joined from the price book (filled in by StockService, not in the table).
  final String brand;
  final String model;
  final String variant;
  final double dp;
  final double rp;
  final double mrp;

  const StockItem({
    required this.id,
    required this.modelId,
    this.location = 'Main Location',
    this.qty = 0,
    this.lowThreshold = 5,
    this.updatedAt,
    this.brand = '',
    this.model = '',
    this.variant = '',
    this.dp = 0,
    this.rp = 0,
    this.mrp = 0,
  });

  bool get isLow => qty <= lowThreshold;

  /// Stock value at Dealer Price.
  double get dpValue => qty * dp;

  /// Stock value at Maximum Retail Price.
  double get mrpValue => qty * mrp;

  /// Potential profit if all stock sells at MRP.
  double get potentialProfit => qty * (mrp - dp);

  String get label =>
      '$brand $model${variant.isEmpty ? '' : ' ($variant)'}';

  static int _int(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory StockItem.fromJson(Map<String, dynamic> json) {
    return StockItem(
      id: (json['id'] ?? '').toString(),
      modelId: (json['model_id'] ?? '').toString(),
      location: (json['location'] ?? 'Main Location').toString(),
      qty: _int(json['qty']),
      lowThreshold: _int(json['low_threshold'] ?? 5),
      updatedAt: json['updated_at'] == null
          ? null
          : DateTime.tryParse(json['updated_at'].toString()),
      brand: (json['brand'] ?? '').toString(),
      model: (json['model'] ?? '').toString(),
      variant: (json['variant'] ?? '').toString(),
      dp: _num(json['dp']),
      rp: _num(json['rp']),
      mrp: _num(json['mrp']),
    );
  }

  Map<String, dynamic> toJson() => {
        'model_id': modelId,
        'location': location,
        'qty': qty,
        'low_threshold': lowThreshold,
      };

  StockItem copyWith({int? qty, int? lowThreshold}) {
    return StockItem(
      id: id,
      modelId: modelId,
      location: location,
      qty: qty ?? this.qty,
      lowThreshold: lowThreshold ?? this.lowThreshold,
      updatedAt: updatedAt,
      brand: brand,
      model: model,
      variant: variant,
      dp: dp,
      rp: rp,
      mrp: mrp,
    );
  }
}

/// One stock change: qty_before -> qty_after, with a reason.
/// reason: purchase | sale | return | adjustment | import | delivery
class StockHistory {
  final String id;
  final String modelId;
  final String location;
  final int qtyBefore;
  final int qtyAfter;
  final int change;
  final String reason;
  final String reference;
  final DateTime? createdAt;

  const StockHistory({
    required this.id,
    required this.modelId,
    this.location = 'Main Location',
    this.qtyBefore = 0,
    this.qtyAfter = 0,
    this.change = 0,
    this.reason = 'adjustment',
    this.reference = '',
    this.createdAt,
  });

  static const Map<String, String> reasonLabels = {
    'purchase': 'কেনা',
    'sale': 'বিক্রি',
    'return': 'ফেরত',
    'adjustment': 'সমন্বয়',
    'import': 'Import',
    'delivery': 'ডেলিভারি',
  };

  String get reasonLabel => reasonLabels[reason] ?? reason;

  factory StockHistory.fromJson(Map<String, dynamic> json) {
    int i(dynamic v) {
      if (v == null) return 0;
      if (v is num) return v.toInt();
      return int.tryParse(v.toString()) ?? 0;
    }

    return StockHistory(
      id: (json['id'] ?? '').toString(),
      modelId: (json['model_id'] ?? '').toString(),
      location: (json['location'] ?? 'Main Location').toString(),
      qtyBefore: i(json['qty_before']),
      qtyAfter: i(json['qty_after']),
      change: i(json['change']),
      reason: (json['reason'] ?? 'adjustment').toString(),
      reference: (json['reference'] ?? '').toString(),
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
    );
  }
}
