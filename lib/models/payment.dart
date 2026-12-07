/// One payment received from a retailer (baki joma).
/// Money is always in Taka, shown in English digits.
class Payment {
  final String id;
  final String retailerId;
  final String? orderId;
  final double amount;
  final String method; // cash | bank | bkash | nagad | other
  final String reference;
  final DateTime? receivedAt;
  final String note;
  final DateTime? createdAt;

  const Payment({
    required this.id,
    required this.retailerId,
    this.orderId,
    required this.amount,
    this.method = 'cash',
    this.reference = '',
    this.receivedAt,
    this.note = '',
    this.createdAt,
  });

  static const Map<String, String> methodLabels = {
    'cash': 'নগদ',
    'bank': 'ব্যাংক',
    'bkash': 'বিকাশ',
    'nagad': 'নগদ (Nagad)',
    'other': 'অন্যান্য',
  };

  String get methodLabel => methodLabels[method] ?? method;

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory Payment.fromJson(Map<String, dynamic> json) {
    return Payment(
      id: (json['id'] ?? '').toString(),
      retailerId: (json['retailer_id'] ?? '').toString(),
      orderId: json['order_id']?.toString(),
      amount: _num(json['amount']),
      method: (json['method'] ?? 'cash').toString(),
      reference: (json['reference'] ?? '').toString(),
      receivedAt: json['received_at'] == null
          ? null
          : DateTime.tryParse(json['received_at'].toString()),
      note: (json['note'] ?? '').toString(),
      createdAt: json['created_at'] == null
          ? null
          : DateTime.tryParse(json['created_at'].toString()),
    );
  }

  Map<String, dynamic> toJson() => {
        'retailer_id': retailerId,
        'order_id': orderId,
        'amount': amount,
        'method': method,
        'reference': reference,
        'received_at':
            (receivedAt ?? DateTime.now()).toIso8601String(),
        'note': note,
      };
}

/// One retailer's due summary (from the retailer_dues view).
class RetailerDue {
  final String retailerId;
  final String retailerName;
  final String shopName;
  final double openingDue;
  final double totalOrders;
  final double totalPaid;
  final double remainingDue;
  final DateTime? lastPaymentAt;

  const RetailerDue({
    required this.retailerId,
    this.retailerName = '',
    this.shopName = '',
    this.openingDue = 0,
    this.totalOrders = 0,
    this.totalPaid = 0,
    this.remainingDue = 0,
    this.lastPaymentAt,
  });

  static double _num(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
  }

  factory RetailerDue.fromJson(Map<String, dynamic> json) {
    return RetailerDue(
      retailerId: (json['retailer_id'] ?? '').toString(),
      retailerName: (json['retailer_name'] ?? '').toString(),
      shopName: (json['shop_name'] ?? '').toString(),
      openingDue: _num(json['opening_due']),
      totalOrders: _num(json['total_orders']),
      totalPaid: _num(json['total_paid']),
      remainingDue: _num(json['remaining_due']),
      lastPaymentAt: json['last_payment_at'] == null
          ? null
          : DateTime.tryParse(json['last_payment_at'].toString()),
    );
  }
}

/// One line of a retailer's ledger timeline: an order (due +)
/// or a payment (due -), in date order with a running balance.
class LedgerEntry {
  final DateTime date;
  final String kind; // 'order' | 'payment' | 'opening'
  final String title;
  final String subtitle;
  final double inAmount; // due increased (order)
  final double outAmount; // due decreased (payment)
  final double balanceAfter;

  const LedgerEntry({
    required this.date,
    required this.kind,
    required this.title,
    this.subtitle = '',
    this.inAmount = 0,
    this.outAmount = 0,
    required this.balanceAfter,
  });
}
