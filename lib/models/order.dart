/// One retailer order. Money is always in Taka, shown in English digits.
/// order_items hold RP / MRP snapshots only — DP is NEVER in an order.
class ShopOrder {
  final String id;
  final String orderNo; // e.g. ORD-0001
  final String retailerId;
  final String status; // pending | confirmed | delivered | cancelled
  final double totalRp;
  final double totalMrp;
  final double discount;
  final String note;
  final DateTime? createdAt;

  // Joined for display (filled in by OrderService, not in the table).
  final String retailerName;
  final String shopName;
  final List<OrderItem> items;

  const ShopOrder({
    required this.id,
    required this.orderNo,
    required this.retailerId,
    this.status = 'pending',
    this.totalRp = 0,
    this.totalMrp = 0,
    this.discount = 0,
    this.note = '',
    this.createdAt,
    this.retailerName = '',
    this.shopName = '',
    this.items = const [],
  });

  static const Map<String, String> statusLabels = {
    'pending': 'অপেক্ষায়',
    'confirmed': 'নিশ্চিত',
    'delivered': 'ডেলিভারি হয়েছে',
    'cancelled': 'বাতিল',
  };

  String get statusLabel => statusLabels[status] ?? status;

  /// Can this order still be confirmed?
  bool get canConfirm => status == 'pending';

  /// Can this order still be delivered? Only a confirmed order.
  bool get canDeliver => status == 'confirmed';

  /// Can this order still be cancelled? Delivered orders cannot.
  bool get canCancel => status == 'pending' || status == 'confirmed';

  /// Total pieces in the order.
  int get totalQty => items.fold(0, (s, i) => s + i.qty);

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory ShopOrder.fromJson(Map<String, dynamic> json) {
    return ShopOrder(
      id: (json['id'] ?? '').toString(),
      orderNo: (json['order_no'] ?? '').toString(),
      retailerId: (json['retailer_id'] ?? '').toString(),
      status: (json['status'] ?? 'pending').toString(),
      totalRp: _num(json['total_rp']),
      totalMrp: _num(json['total_mrp']),
      discount: _num(json['discount']),
      note: (json['note'] ?? '').toString(),
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
      retailerName: (json['retailer_name'] ?? '').toString(),
      shopName: (json['shop_name'] ?? '').toString(),
    );
  }

  ShopOrder copyWith({String? status, List<OrderItem>? items}) {
    return ShopOrder(
      id: id,
      orderNo: orderNo,
      retailerId: retailerId,
      status: status ?? this.status,
      totalRp: totalRp,
      totalMrp: totalMrp,
      discount: discount,
      note: note,
      createdAt: createdAt,
      retailerName: retailerName,
      shopName: shopName,
      items: items ?? this.items,
    );
  }
}

/// One line of an order: model + qty + RP / MRP at order time.
class OrderItem {
  final String id;
  final String orderId;
  final String modelId;
  final int qty;
  final double rp;
  final double mrp;
  final double lineTotal;

  // Joined for display.
  final String brand;
  final String model;
  final String variant;

  const OrderItem({
    required this.id,
    required this.orderId,
    required this.modelId,
    required this.qty,
    required this.rp,
    required this.mrp,
    required this.lineTotal,
    this.brand = '',
    this.model = '',
    this.variant = '',
  });

  String get label =>
      '$brand $model${variant.isEmpty ? '' : ' ($variant)'}';

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  static int _int(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    return OrderItem(
      id: (json['id'] ?? '').toString(),
      orderId: (json['order_id'] ?? '').toString(),
      modelId: (json['model_id'] ?? '').toString(),
      qty: _int(json['qty']),
      rp: _num(json['rp']),
      mrp: _num(json['mrp']),
      lineTotal: _num(json['line_total']),
      brand: (json['brand'] ?? '').toString(),
      model: (json['model'] ?? '').toString(),
      variant: (json['variant'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'order_id': orderId,
        'model_id': modelId,
        'qty': qty,
        'rp': rp,
        'mrp': mrp,
        'line_total': lineTotal,
      };
}

/// One line the user picks while creating an order (before saving).
class OrderDraftItem {
  final String modelId;
  final String label;
  final double rp;
  final double mrp;
  int qty;

  OrderDraftItem({
    required this.modelId,
    required this.label,
    required this.rp,
    required this.mrp,
    this.qty = 1,
  });

  double get lineTotal => qty * rp;
}
