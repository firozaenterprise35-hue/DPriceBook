/// One in-app notification (public.notifications).
/// Retailer rows NEVER contain DP in title/body — the service that
/// creates them builds a separate RP/MRP-only row for retailers.
class AppNotification {
  final String id;
  final String? userId;
  final String roleTarget; // owner | manager | retailer | all
  final String title;
  final String body;
  final String? modelId;
  final String type; // price_change | scheduled_applied | backup | import
  final bool isRead;
  final DateTime? createdAt;

  const AppNotification({
    required this.id,
    this.userId,
    this.roleTarget = 'all',
    this.title = '',
    this.body = '',
    this.modelId,
    this.type = 'price_change',
    this.isRead = false,
    this.createdAt,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) {
    return AppNotification(
      id: (json['id'] ?? '').toString(),
      userId: json['user_id']?.toString(),
      roleTarget: (json['role_target'] ?? 'all').toString(),
      title: (json['title'] ?? '').toString(),
      body: (json['body'] ?? '').toString(),
      modelId: json['model_id']?.toString(),
      type: (json['type'] ?? 'price_change').toString(),
      isRead: json['is_read'] == true,
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
    );
  }

  AppNotification copyWith({bool? isRead}) {
    return AppNotification(
      id: id,
      userId: userId,
      roleTarget: roleTarget,
      title: title,
      body: body,
      modelId: modelId,
      type: type,
      isRead: isRead ?? this.isRead,
      createdAt: createdAt,
    );
  }
}
