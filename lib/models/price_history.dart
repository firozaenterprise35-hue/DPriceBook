class PriceHistory {
  final String id;
  final String modelId;
  final String brand;
  final String model;
  final String variant;
  final double? oldDp;
  final double? oldRp;
  final double? oldMrp;
  final double newDp;
  final double newRp;
  final double newMrp;
  final String changedByName;
  final String reason;
  final DateTime? createdAt;

  const PriceHistory({
    required this.id,
    required this.modelId,
    required this.brand,
    required this.model,
    this.variant = '',
    this.oldDp,
    this.oldRp,
    this.oldMrp,
    required this.newDp,
    required this.newRp,
    required this.newMrp,
    this.changedByName = '',
    this.reason = '',
    this.createdAt,
  });

  static double? _numOrNull(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  factory PriceHistory.fromJson(Map<String, dynamic> json) => PriceHistory(
        id: (json['id'] ?? '').toString(),
        modelId: (json['model_id'] ?? '').toString(),
        brand: (json['brand'] ?? '').toString(),
        model: (json['model'] ?? '').toString(),
        variant: (json['variant'] ?? '').toString(),
        oldDp: _numOrNull(json['old_dp']),
        oldRp: _numOrNull(json['old_rp']),
        oldMrp: _numOrNull(json['old_mrp']),
        newDp: _numOrNull(json['new_dp']) ?? 0,
        newRp: _numOrNull(json['new_rp']) ?? 0,
        newMrp: _numOrNull(json['new_mrp']) ?? 0,
        changedByName: (json['changed_by_name'] ?? '').toString(),
        reason: (json['reason'] ?? '').toString(),
        createdAt: json['created_at'] == null
            ? null
            : DateTime.tryParse(json['created_at'].toString()),
      );
}

class ImportLog {
  final String id;
  final String fileName;
  final String brand;
  final int totalRows;
  final int newCount;
  final int updatedCount;
  final int errorCount;
  final List<String> errors;
  final DateTime? createdAt;

  const ImportLog({
    required this.id,
    required this.fileName,
    this.brand = '',
    this.totalRows = 0,
    this.newCount = 0,
    this.updatedCount = 0,
    this.errorCount = 0,
    this.errors = const [],
    this.createdAt,
  });

  factory ImportLog.fromJson(Map<String, dynamic> json) => ImportLog(
        id: (json['id'] ?? '').toString(),
        fileName: (json['file_name'] ?? '').toString(),
        brand: (json['brand'] ?? '').toString(),
        totalRows: (json['total_rows'] as num?)?.toInt() ?? 0,
        newCount: (json['new_count'] as num?)?.toInt() ?? 0,
        updatedCount: (json['updated_count'] as num?)?.toInt() ?? 0,
        errorCount: (json['error_count'] as num?)?.toInt() ?? 0,
        errors: (json['errors'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        createdAt: json['created_at'] == null
            ? null
            : DateTime.tryParse(json['created_at'].toString()),
      );
}
