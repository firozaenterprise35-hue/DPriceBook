import '../models/order.dart';
import '../models/payment.dart';
import '../models/retailer.dart';
import 'audit_service.dart';
import 'supabase_service.dart';

/// Dues / Baki Hisab — one ledger per retailer.
///
///   বাকি = opening_due
///         + ডেলিভারি হওয়া (delivered) অর্ডারের মোট RP
///         - জমা হওয়া সব পেমেন্ট।
/// pending / confirmed অর্ডার এখনো বাকি নয় — সেগুলো খাতায়
/// "চলমান অর্ডার" হিসেবে আলাদা দেখায়, ব্যালেন্সে যোগ হয় না.
/// All money is in Taka, shown in English digits in the UI.
class DuesService {
  /// Due summary for every retailer (staff) or only the signed-in
  /// retailer's own row (RLS on the view enforces it). Falls back
  /// to a Dart computation when the view cannot be read.
  Future<List<RetailerDue>> fetchDues() async {
    try {
      final rows = await SupabaseService.client
          .from('retailer_dues')
          .select()
          .order('remaining_due', ascending: false);
      return (rows as List)
          .map((e) => RetailerDue.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return _computeDues();
    }
  }

  /// Due summary for one retailer.
  Future<RetailerDue?> retailerDue(String retailerId) async {
    final list = await fetchDues();
    final found = list.where((d) => d.retailerId == retailerId).toList();
    return found.isEmpty ? null : found.first;
  }

  /// Total outstanding dues across all retailers (dashboard card).
  Future<double> totalOutstanding() async {
    final list = await fetchDues();
    var total = 0.0;
    for (final d in list) {
      if (d.remainingDue > 0) total += d.remainingDue;
    }
    return total;
  }

  Future<List<RetailerDue>> _computeDues() async {
    final client = SupabaseService.client;
    final retailers = await client.from('retailers').select();
    final orders = await client
        .from('orders')
        .select('retailer_id, total_rp, status')
        .eq('status', 'delivered');
    final payments = await client.from('payments').select('retailer_id, amount');
    final orderTotals = <String, double>{};
    for (final raw in (orders as List)) {
      final m = Map<String, dynamic>.from(raw as Map);
      final id = (m['retailer_id'] ?? '').toString();
      final v = m['total_rp'];
      orderTotals[id] =
          (orderTotals[id] ?? 0) + (v is num ? v.toDouble() : 0);
    }
    final paidTotals = <String, double>{};
    for (final raw in (payments as List)) {
      final m = Map<String, dynamic>.from(raw as Map);
      final id = (m['retailer_id'] ?? '').toString();
      final v = m['amount'];
      paidTotals[id] = (paidTotals[id] ?? 0) + (v is num ? v.toDouble() : 0);
    }
    final out = <RetailerDue>[];
    for (final raw in (retailers as List)) {
      final r = Retailer.fromJson(Map<String, dynamic>.from(raw as Map));
      final ordersTotal = orderTotals[r.id] ?? 0;
      final paid = paidTotals[r.id] ?? 0;
      out.add(RetailerDue(
        retailerId: r.id,
        retailerName: r.name,
        shopName: r.shopName,
        openingDue: r.openingDue,
        totalOrders: ordersTotal,
        totalPaid: paid,
        remainingDue: r.openingDue + ordersTotal - paid,
      ));
    }
    out.sort((a, b) => b.remainingDue.compareTo(a.remainingDue));
    return out;
  }

  /// Record a payment ("টাকা জমা"). orderId is optional — a payment
  /// against a specific order, or a general payment against the due.
  Future<Payment> recordPayment({
    required String retailerId,
    String? orderId,
    required double amount,
    String method = 'cash',
    String reference = '',
    DateTime? receivedAt,
    String note = '',
    required String byName,
  }) async {
    if (amount <= 0) {
      throw ArgumentError('জমার টাকা 0-এর বেশি হতে হবে');
    }
    final row = await SupabaseService.client
        .from('payments')
        .insert({
          'retailer_id': retailerId,
          'order_id': orderId,
          'amount': amount,
          'method': method,
          'reference': reference,
          'received_by': SupabaseService.client.auth.currentUser?.id,
          'received_at':
              (receivedAt ?? DateTime.now()).toIso8601String(),
          'note': note,
        })
        .select()
        .single();
    final payment =
        Payment.fromJson(Map<String, dynamic>.from(row as Map));
    await AuditService().log(
      action: 'payment_add',
      entityType: 'payment',
      entityId: payment.id,
      userName: byName,
      details: {
        'retailer_id': retailerId,
        'order_id': orderId ?? '',
        'amount': amount,
        'method': method,
      },
    );
    return payment;
  }

  Future<List<Payment>> paymentHistory(String retailerId,
      {int limit = 100}) async {
    final rows = await SupabaseService.client
        .from('payments')
        .select()
        .eq('retailer_id', retailerId)
        .order('received_at', ascending: false)
        .limit(limit);
    return (rows as List)
        .map((e) => Payment.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Delivered orders for one retailer (the ones that add to the due).
  Future<List<ShopOrder>> deliveredOrders(String retailerId) async {
    final rows = await SupabaseService.client
        .from('orders')
        .select()
        .eq('retailer_id', retailerId)
        .eq('status', 'delivered')
        .order('created_at', ascending: false);
    return (rows as List)
        .map((e) => ShopOrder.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Pending + confirmed orders for one retailer (not yet due).
  Future<List<ShopOrder>> openOrders(String retailerId) async {
    final rows = await SupabaseService.client
        .from('orders')
        .select()
        .eq('retailer_id', retailerId)
        .inFilter('status', ['pending', 'confirmed'])
        .order('created_at', ascending: false);
    return (rows as List)
        .map((e) => ShopOrder.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Full ledger timeline, oldest first, with a running balance:
  /// opening due, then each delivered order (+due) and each payment
  /// (-due) in date order.
  Future<List<LedgerEntry>> ledger(String retailerId) async {
    final client = SupabaseService.client;
    final retailerRow = await client
        .from('retailers')
        .select('opening_due')
        .eq('id', retailerId)
        .maybeSingle();
    var opening = 0.0;
    if (retailerRow != null) {
      final v = (retailerRow as Map)['opening_due'];
      opening = v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
    }
    final orders = await deliveredOrders(retailerId);
    final payments = await paymentHistory(retailerId, limit: 500);

    final raw = <({DateTime date, String kind, String title, String subtitle, double inAmt, double outAmt})>[];
    for (final o in orders) {
      raw.add((
        date: o.createdAt ?? DateTime.now(),
        kind: 'order',
        title: 'অর্ডার ${o.orderNo}',
        subtitle: '${o.totalQty} পিস',
        inAmt: o.totalRp,
        outAmt: 0.0,
      ));
    }
    for (final p in payments) {
      raw.add((
        date: p.receivedAt ?? p.createdAt ?? DateTime.now(),
        kind: 'payment',
        title: 'জমা — ${p.methodLabel}',
        subtitle: p.reference.isEmpty ? '' : 'রেফ: ${p.reference}',
        inAmt: 0.0,
        outAmt: p.amount,
      ));
    }
    raw.sort((a, b) => a.date.compareTo(b.date));
    final entries = <LedgerEntry>[];
    var balance = opening;
    entries.add(LedgerEntry(
      date: DateTime.now(),
      kind: 'opening',
      title: 'আগের বাকি',
      balanceAfter: balance,
    ));
    for (final r in raw) {
      balance += r.inAmt - r.outAmt;
      entries.add(LedgerEntry(
        date: r.date,
        kind: r.kind,
        title: r.title,
        subtitle: r.subtitle,
        inAmount: r.inAmt,
        outAmount: r.outAmt,
        balanceAfter: balance,
      ));
    }
    return entries;
  }

  /// WhatsApp-shareable due reminder text (RP / MRP context only,
  /// DP is never in it — dues have no DP anywhere).
  String dueReminderText({
    required String shopName,
    required String retailerName,
    required double remainingDue,
    required double totalOrders,
    required double totalPaid,
  }) {
    String fmt(double v) =>
        v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(2);
    return 'Firoza Enterprise — বাকি হিসাব\n'
        'দোকান: $shopName ($retailerName)\n'
        'মোট অর্ডার (ডেলিভারি): ${fmt(totalOrders)} টাকা\n'
        'মোট জমা: ${fmt(totalPaid)} টাকা\n'
        'বাকি: ${fmt(remainingDue)} টাকা\n'
        'অনুগ্রহ করে বাকি টাকা জমা দিন। — Firoza Enterprise, Konabari, Gazipur';
  }
}
