import 'price_model.dart';

/// One offer / scheme. Scope: modelId set = that model only,
/// brand set = all models of that brand, both null = all models.
/// Types: percent_discount | flat_discount | cashback | buy_x_get_y | free_gift
class Offer {
  final String id;
  final String? brand;
  final String? modelId;
  final String modelName; // joined from retailer_offers view (may be '')
  final String variant;
  final String title;
  final String type;
  final double value;
  final int buyQty;
  final int getQty;
  final DateTime? validFrom;
  final DateTime? validTo;
  final bool isActive;
  final String note;
  final DateTime? createdAt;

  const Offer({
    required this.id,
    this.brand,
    this.modelId,
    this.modelName = '',
    this.variant = '',
    this.title = '',
    this.type = 'percent_discount',
    this.value = 0,
    this.buyQty = 0,
    this.getQty = 0,
    this.validFrom,
    this.validTo,
    this.isActive = true,
    this.note = '',
    this.createdAt,
  });

  static const Map<String, String> typeLabels = {
    'percent_discount': 'শতকরা ছাড়',
    'flat_discount': 'টাকা ছাড়',
    'cashback': 'ক্যাশব্যাক',
    'buy_x_get_y': 'কিনলে ফ্রি',
    'free_gift': 'ফ্রি উপহার',
  };

  String get typeLabel => typeLabels[type] ?? type;

  /// Active right now (is_active + inside the date window)?
  bool isValidOn(DateTime day) {
    if (!isActive) return false;
    final d = DateTime(day.year, day.month, day.day);
    if (validFrom != null) {
      final f = DateTime(validFrom!.year, validFrom!.month, validFrom!.day);
      if (d.isBefore(f)) return false;
    }
    if (validTo != null) {
      final t = DateTime(validTo!.year, validTo!.month, validTo!.day);
      if (d.isAfter(t)) return false;
    }
    return true;
  }

  bool get isExpired {
    if (validTo == null) return false;
    final today = DateTime.now();
    final d = DateTime(today.year, today.month, today.day);
    final t = DateTime(validTo!.year, validTo!.month, validTo!.day);
    return d.isAfter(t);
  }

  /// Does this offer apply to [model]?
  bool appliesTo(PriceModel model) {
    if (modelId != null && modelId!.isNotEmpty) return modelId == model.id;
    if (brand != null && brand!.isNotEmpty) return brand == model.brand;
    return true; // all models
  }

  /// RP after this offer. Only percent / flat discount change the price;
  /// cashback / buy_x_get_y / free_gift leave RP unchanged (shown as text).
  double effectiveRp(double rp) {
    switch (type) {
      case 'percent_discount':
        final v = rp * (1 - value / 100);
        return v < 0 ? 0 : double.parse(v.toStringAsFixed(2));
      case 'flat_discount':
        final v = rp - value;
        return v < 0 ? 0 : double.parse(v.toStringAsFixed(2));
      default:
        return rp;
    }
  }

  /// One-line description in Bengali, e.g. "10% ছাড়" or "2 কিনলে 1 ফ্রি".
  String get shortText {
    switch (type) {
      case 'percent_discount':
        return '${value % 1 == 0 ? value.toInt().toString() : value.toString()}% ছাড়';
      case 'flat_discount':
        return '${value % 1 == 0 ? value.toInt().toString() : value.toString()} টাকা ছাড়';
      case 'cashback':
        return '${value % 1 == 0 ? value.toInt().toString() : value.toString()} টাকা ক্যাশব্যাক';
      case 'buy_x_get_y':
        return '$buyQty কিনলে $getQty ফ্রি';
      case 'free_gift':
        return note.isEmpty ? 'ফ্রি উপহার' : 'ফ্রি: $note';
      default:
        return title;
    }
  }

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  static DateTime? _date(dynamic v) {
    if (v == null) return null;
    final parsed = DateTime.tryParse(v.toString());
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  factory Offer.fromJson(Map<String, dynamic> json) {
    return Offer(
      id: (json['id'] ?? '').toString(),
      brand: json['brand']?.toString(),
      modelId: json['model_id']?.toString(),
      modelName: (json['model_name'] ?? json['model'] ?? '').toString(),
      variant: (json['variant'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      type: (json['type'] ?? 'percent_discount').toString(),
      value: _num(json['value']),
      buyQty: (json['buy_qty'] as num?)?.toInt() ?? 0,
      getQty: (json['get_qty'] as num?)?.toInt() ?? 0,
      validFrom: _date(json['valid_from']),
      validTo: _date(json['valid_to']),
      isActive: json['is_active'] != false,
      note: (json['note'] ?? '').toString(),
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
    );
  }

  Map<String, dynamic> toJson() => {
        'brand': brand,
        'model_id': modelId,
        'title': title,
        'type': type,
        'value': value,
        'buy_qty': buyQty,
        'get_qty': getQty,
        'valid_from': validFrom?.toIso8601String().split('T').first,
        'valid_to': validTo?.toIso8601String().split('T').first,
        'is_active': isActive,
        'note': note,
      };

  Offer copyWith({bool? isActive}) {
    return Offer(
      id: id,
      brand: brand,
      modelId: modelId,
      modelName: modelName,
      variant: variant,
      title: title,
      type: type,
      value: value,
      buyQty: buyQty,
      getQty: getQty,
      validFrom: validFrom,
      validTo: validTo,
      isActive: isActive ?? this.isActive,
      note: note,
      createdAt: createdAt,
    );
  }
}
