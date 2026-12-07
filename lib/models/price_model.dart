/// One price-book row: a model + variant with DP / RP / MRP.
/// Numbers are always shown in English digits in the UI.
class PriceModel {
  final String id;
  final String brand;
  final String model;
  final String code;
  final String variant; // e.g. 4+64, 6+128, 8+256
  final String color;
  final double dp; // Dealer Price
  final double rp; // Retailer Price
  final double mrp; // Maximum Retail Price
  final String status; // active | discontinued | upcoming
  final DateTime? launchDate;
  final String warranty;
  final String offer;
  final String note;
  final bool isDeleted;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const PriceModel({
    required this.id,
    required this.brand,
    required this.model,
    this.code = '',
    this.variant = '',
    this.color = '',
    required this.dp,
    required this.rp,
    required this.mrp,
    this.status = 'active',
    this.launchDate,
    this.warranty = '',
    this.offer = '',
    this.note = '',
    this.isDeleted = false,
    this.createdAt,
    this.updatedAt,
  });

  /// Retailer profit = RP - DP.
  double get retailerProfit => rp - dp;

  /// Retailer margin % on DP.
  double get retailerMarginPercent => dp == 0 ? 0 : (retailerProfit / dp) * 100;

  /// Customer-side margin = MRP - RP.
  double get customerMargin => mrp - rp;

  bool get isValidPrice => dp <= rp && rp <= mrp && dp >= 0;

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory PriceModel.fromJson(Map<String, dynamic> json) {
    return PriceModel(
      id: (json['id'] ?? '').toString(),
      brand: (json['brand'] ?? '').toString(),
      model: (json['model'] ?? '').toString(),
      code: (json['code'] ?? '').toString(),
      variant: (json['variant'] ?? '').toString(),
      color: (json['color'] ?? '').toString(),
      dp: _num(json['dp']),
      rp: _num(json['rp']),
      mrp: _num(json['mrp']),
      status: (json['status'] ?? 'active').toString(),
      launchDate: json['launch_date'] == null
          ? null
          : DateTime.tryParse(json['launch_date'].toString()),
      warranty: (json['warranty'] ?? '').toString(),
      offer: (json['offer'] ?? '').toString(),
      note: (json['note'] ?? '').toString(),
      isDeleted: json['is_deleted'] == true,
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
      updatedAt: json['updated_at'] == null
          ? null
          : DateTime.tryParse(json['updated_at'].toString()),
    );
  }

  /// Retailer view rows (from retailer_models view) have no DP.
  /// DP is set to 0 and must NEVER be displayed for retailers.
  factory PriceModel.fromRetailerJson(Map<String, dynamic> json) {
    final m = PriceModel.fromJson(json);
    return m.copyWith(dp: 0);
  }

  Map<String, dynamic> toJson({bool includeId = false}) {
    final map = <String, dynamic>{
      'brand': brand,
      'model': model,
      'code': code,
      'variant': variant,
      'color': color,
      'dp': dp,
      'rp': rp,
      'mrp': mrp,
      'status': status,
      'launch_date': launchDate?.toIso8601String().split('T').first,
      'warranty': warranty,
      'offer': offer,
      'note': note,
      'is_deleted': isDeleted,
    };
    if (includeId && id.isNotEmpty) map['id'] = id;
    return map;
  }

  PriceModel copyWith({
    String? id,
    String? brand,
    String? model,
    String? code,
    String? variant,
    String? color,
    double? dp,
    double? rp,
    double? mrp,
    String? status,
    DateTime? launchDate,
    String? warranty,
    String? offer,
    String? note,
    bool? isDeleted,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PriceModel(
      id: id ?? this.id,
      brand: brand ?? this.brand,
      model: model ?? this.model,
      code: code ?? this.code,
      variant: variant ?? this.variant,
      color: color ?? this.color,
      dp: dp ?? this.dp,
      rp: rp ?? this.rp,
      mrp: mrp ?? this.mrp,
      status: status ?? this.status,
      launchDate: launchDate ?? this.launchDate,
      warranty: warranty ?? this.warranty,
      offer: offer ?? this.offer,
      note: note ?? this.note,
      isDeleted: isDeleted ?? this.isDeleted,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  String get key => '$brand|$model|$variant'.toLowerCase();
}
