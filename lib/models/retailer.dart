/// A retailer / shop customer (the shop's khata customer).
///
/// This is NOT the login account. user_id links the row to a login
/// account when that shop also signs in to the app (the account's
/// role must be 'retailer'); when user_id is empty the retailer is
/// only a ledger customer and never signs in.
class Retailer {
  final String id;
  final String name;
  final String shopName;
  final String phone;
  final String address;
  final String? userId;
  final double openingDue;
  final DateTime? createdAt;

  const Retailer({
    required this.id,
    this.name = '',
    this.shopName = '',
    this.phone = '',
    this.address = '',
    this.userId,
    this.openingDue = 0,
    this.createdAt,
  });

  String get displayName =>
      shopName.isEmpty ? name : '$shopName ($name)';

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory Retailer.fromJson(Map<String, dynamic> json) {
    return Retailer(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      shopName: (json['shop_name'] ?? '').toString(),
      phone: (json['phone'] ?? '').toString(),
      address: (json['address'] ?? '').toString(),
      userId: json['user_id']?.toString(),
      openingDue: _num(json['opening_due']),
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'shop_name': shopName,
        'phone': phone,
        'address': address,
        'user_id': userId,
        'opening_due': openingDue,
      };

  Retailer copyWith({
    String? name,
    String? shopName,
    String? phone,
    String? address,
    String? userId,
    double? openingDue,
  }) {
    return Retailer(
      id: id,
      name: name ?? this.name,
      shopName: shopName ?? this.shopName,
      phone: phone ?? this.phone,
      address: address ?? this.address,
      userId: userId ?? this.userId,
      openingDue: openingDue ?? this.openingDue,
      createdAt: createdAt,
    );
  }
}
