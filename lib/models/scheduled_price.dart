/// A price that becomes active on [effectiveFrom].
/// The current price is NOT changed until that date — applyDueScheduled()
/// in PriceService moves it to the live price (once only).
class ScheduledPrice {
  final String id;
  final String modelId;
  final String brand;
  final String model;
  final String variant;
  final double dp;
  final double rp;
  final double mrp;
  final DateTime effectiveFrom; // date only
  final String note;
  final String status; // pending | active | cancelled | applied

  final DateTime? createdAt;

  const ScheduledPrice({
    required this.id,
    required this.modelId,
    this.brand = '',
    this.model = '',
    this.variant = '',
    required this.dp,
    required this.rp,
    required this.mrp,
    required this.effectiveFrom,
    this.note = '',
    this.status = 'pending',
    this.createdAt,
  });

  bool get isPending => status == 'pending';

  bool get isDue {
    final today = DateTime.now();
    final d = DateTime(today.year, today.month, today.day);
    return isPending && !effectiveFrom.isAfter(d);
  }

  bool get isWithin7Days {
    if (!isPending) return false;
    final today = DateTime.now();
    final d = DateTime(today.year, today.month, today.day);
    final diff = effectiveFrom.difference(d).inDays;
    return diff >= 0 && diff <= 7;
  }

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  static DateTime _date(dynamic v) {
    final parsed = v == null ? null : DateTime.tryParse(v.toString());
    if (parsed == null) return DateTime.now();
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  factory ScheduledPrice.fromJson(Map<String, dynamic> json) {
    return ScheduledPrice(
      id: (json['id'] ?? '').toString(),
      modelId: (json['model_id'] ?? '').toString(),
      brand: (json['brand'] ?? '').toString(),
      model: (json['model'] ?? '').toString(),
      variant: (json['variant'] ?? '').toString(),
      dp: _num(json['dp']),
      rp: _num(json['rp']),
      mrp: _num(json['mrp']),
      effectiveFrom: _date(json['effective_from']),
      note: (json['note'] ?? '').toString(),
      status: (json['status'] ?? 'pending').toString(),
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
    );
  }

  /// Retailer view rows (retailer_scheduled_prices) have no DP.
  factory ScheduledPrice.fromRetailerJson(Map<String, dynamic> json) {
    final s = ScheduledPrice.fromJson(json);
    return s.copyWith(dp: 0);
  }

  Map<String, dynamic> toJson() => {
        'model_id': modelId,
        'dp': dp,
        'rp': rp,
        'mrp': mrp,
        'effective_from': effectiveFrom.toIso8601String().split('T').first,
        'note': note,
        'status': status,
      };

  ScheduledPrice copyWith({
    String? id,
    String? modelId,
    String? brand,
    String? model,
    String? variant,
    double? dp,
    double? rp,
    double? mrp,
    DateTime? effectiveFrom,
    String? note,
    String? status,
    DateTime? createdAt,
  }) {
    return ScheduledPrice(
      id: id ?? this.id,
      modelId: modelId ?? this.modelId,
      brand: brand ?? this.brand,
      model: model ?? this.model,
      variant: variant ?? this.variant,
      dp: dp ?? this.dp,
      rp: rp ?? this.rp,
      mrp: mrp ?? this.mrp,
      effectiveFrom: effectiveFrom ?? this.effectiveFrom,
      note: note ?? this.note,
      status: status ?? this.status,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
