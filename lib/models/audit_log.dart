/// One row of public.audit_logs.
/// This is NOT price_history (which tracks old/new prices) and NOT
/// import_logs (which tracks file imports) — this tracks WHO did WHAT:
/// login, delete, export, backup/restore, role change, scheduled apply.
class AuditLog {
  final String id;
  final String? userId;
  final String userName;
  final String action;
  final String entityType;
  final String entityId;
  final Map<String, dynamic> details;
  final DateTime? createdAt;

  const AuditLog({
    required this.id,
    this.userId,
    this.userName = '',
    required this.action,
    this.entityType = '-',
    this.entityId = '',
    this.details = const {},
    this.createdAt,
  });

  static const Map<String, String> actionLabels = {
    'login': 'লগইন',
    'logout': 'লগআউট',
    'signup': 'নতুন অ্যাকাউন্ট',
    'role_change': 'রোল বদল',
    'model_add': 'মডেল যোগ',
    'model_edit': 'মডেল সম্পাদনা',
    'model_delete': 'মডেল ট্র্যাশ',
    'model_restore': 'মডেল Restore',
    'model_permanent_delete': 'স্থায়ী ডিলিট',
    'bulk_edit': 'বাল্ক এডিট',
    'import': 'Import',
    'export': 'Export',
    'backup': 'ব্যাকআপ',
    'restore': 'Restore',
    'scheduled_apply': 'কার্যকর তারিখে চালু',
    'scheduled_cancel': 'আসন্ন দাম বাতিল',
    'offer_add': 'অফার যোগ',
    'offer_edit': 'অফার সম্পাদনা',
    'offer_delete': 'অফার মোছা',
    'pin_change': 'PIN বদল',
    'push_token': 'Push token সংরক্ষণ',
  };

  String get actionLabel => actionLabels[action] ?? action;

  factory AuditLog.fromJson(Map<String, dynamic> json) {
    final rawDetails = json['details'];
    final details = <String, dynamic>{};
    if (rawDetails is Map) {
      rawDetails.forEach((k, v) => details[k.toString()] = v);
    }
    return AuditLog(
      id: (json['id'] ?? '').toString(),
      userId: json['user_id']?.toString(),
      userName: (json['user_name'] ?? '').toString(),
      action: (json['action'] ?? '').toString(),
      entityType: (json['entity_type'] ?? '-').toString(),
      entityId: (json['entity_id'] ?? '').toString(),
      details: details,
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
    );
  }
}
