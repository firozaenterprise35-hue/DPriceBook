import '../models/order.dart';
import '../models/retailer.dart';
import 'audit_service.dart';
import 'notification_service.dart';
import 'stock_service.dart';
import 'supabase_service.dart';

/// Retailer orders: take, confirm (reserve), deliver (decrement
/// stock), cancel (release reservation).
///
/// Stock rule: available = on hand - confirmed reservations.
/// Creating an order only checks stock; confirming reserves it;
/// delivering decrements real stock (stock_history reason 'sale').
/// A delivered order can never be cancelled — wrong delivery is
/// fixed with a stock adjustment (reason 'return') instead.
/// order_items hold RP / MRP snapshots only — DP is NEVER in an order.
class OrderService {
  final _stock = StockService();

  // ---------- Retailers ----------

  Future<List<Retailer>> fetchRetailers() async {
    final rows = await SupabaseService.client
        .from('retailers')
        .select()
        .order('shop_name');
    return (rows as List)
        .map((e) => Retailer.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<Retailer> addRetailer(Retailer retailer,
      {required String byName}) async {
    final row = await SupabaseService.client
        .from('retailers')
        .insert(retailer.toJson())
        .select()
        .single();
    final created =
        Retailer.fromJson(Map<String, dynamic>.from(row as Map));
    await AuditService().log(
      action: 'retailer_add',
      entityType: 'retailer',
      entityId: created.id,
      userName: byName,
      details: {'shop': created.shopName, 'name': created.name},
    );
    return created;
  }

  Future<void> updateRetailer(Retailer retailer,
      {required String byName}) async {
    await SupabaseService.client
        .from('retailers')
        .update(retailer.toJson())
        .eq('id', retailer.id);
    await AuditService().log(
      action: 'retailer_edit',
      entityType: 'retailer',
      entityId: retailer.id,
      userName: byName,
      details: {'shop': retailer.shopName, 'name': retailer.name},
    );
  }

  // ---------- Orders ----------

  Future<String> _nextOrderNo() async {
    try {
      final rows = await SupabaseService.client
          .from('orders')
          .select('order_no')
          .order('order_no', ascending: false)
          .limit(1);
      final list = rows as List;
      if (list.isEmpty) return 'ORD-0001';
      final last = (list.first as Map)['order_no'].toString();
      final num = int.tryParse(last.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
      return 'ORD-${(num + 1).toString().padLeft(4, '0')}';
    } catch (_) {
      return 'ORD-${DateTime.now().millisecondsSinceEpoch % 100000}';
    }
  }

  Future<List<ShopOrder>> fetchOrders() async {
    final client = SupabaseService.client;
    final orderRows = await client
        .from('orders')
        .select()
        .order('created_at', ascending: false);
    final retailers = await fetchRetailers();
    final byId = {for (final r in retailers) r.id: r};
    final out = <ShopOrder>[];
    for (final raw in (orderRows as List)) {
      final map = Map<String, dynamic>.from(raw as Map);
      final r = byId[(map['retailer_id'] ?? '').toString()];
      out.add(ShopOrder.fromJson({
        ...map,
        'retailer_name': r?.name ?? '',
        'shop_name': r?.shopName ?? '',
      }));
    }
    return out;
  }

  /// One order with its items (model labels joined in Dart).
  Future<ShopOrder?> fetchOrderDetail(String orderId) async {
    final client = SupabaseService.client;
    final row = await client
        .from('orders')
        .select()
        .eq('id', orderId)
        .maybeSingle();
    if (row == null) return null;
    final map = Map<String, dynamic>.from(row as Map);
    final itemRows = await client
        .from('order_items')
        .select()
        .eq('order_id', orderId);
    final modelRows = await client
        .from('models')
        .select('id, brand, model, variant');
    final byId = <String, Map<String, dynamic>>{};
    for (final raw in (modelRows as List)) {
      final m = Map<String, dynamic>.from(raw as Map);
      byId[(m['id'] ?? '').toString()] = m;
    }
    final items = <OrderItem>[];
    for (final raw in (itemRows as List)) {
      final im = Map<String, dynamic>.from(raw as Map);
      final m = byId[(im['model_id'] ?? '').toString()];
      items.add(OrderItem.fromJson({
        ...im,
        'brand': m?['brand'] ?? '',
        'model': m?['model'] ?? '',
        'variant': m?['variant'] ?? '',
      }));
    }
    final retailers = await fetchRetailers();
    final r = retailers.where((x) => x.id == map['retailer_id']).toList();
    final retailer = r.isEmpty ? null : r.first;
    return ShopOrder.fromJson({
      ...map,
      'retailer_name': retailer?.name ?? '',
      'shop_name': retailer?.shopName ?? '',
    }).copyWith(items: items);
  }

  /// Create a pending order. Refuses when any line asks for more
  /// than the available stock (on hand - confirmed reservations).
  Future<ShopOrder> createOrder({
    required String retailerId,
    required List<OrderDraftItem> items,
    double discount = 0,
    String note = '',
    required String byName,
  }) async {
    if (items.isEmpty) {
      throw ArgumentError('অর্ডারে অন্তত 1টি মডেল থাকতে হবে');
    }
    if (discount < 0) throw ArgumentError('ছাড় 0-এর কম হতে পারবে না');
    for (final item in items) {
      if (item.qty <= 0) {
        throw ArgumentError('${item.label}: পরিমাণ 1-এর কম হতে পারবে না');
      }
      final available = await _stock.availableQty(item.modelId);
      if (item.qty > available) {
        throw ArgumentError(
            '${item.label}: স্টকে আছে মাত্র $available পিস, ${item.qty} পিস চাওয়া হয়েছে');
      }
    }
    var totalMrp = 0.0;
    for (final item in items) {
      totalMrp += item.qty * item.mrp;
    }
    var totalRp = 0.0;
    for (final item in items) {
      totalRp += item.lineTotal;
    }
    totalRp -= discount;
    if (totalRp < 0) totalRp = 0;
    final orderNo = await _nextOrderNo();
    final client = SupabaseService.client;
    final row = await client
        .from('orders')
        .insert({
          'order_no': orderNo,
          'retailer_id': retailerId,
          'status': 'pending',
          'total_rp': totalRp,
          'total_mrp': totalMrp,
          'discount': discount,
          'note': note,
          'created_by': client.auth.currentUser?.id,
        })
        .select()
        .single();
    final order =
        ShopOrder.fromJson(Map<String, dynamic>.from(row as Map));
    for (final item in items) {
      await client.from('order_items').insert({
        'order_id': order.id,
        'model_id': item.modelId,
        'qty': item.qty,
        'rp': item.rp,
        'mrp': item.mrp,
        'line_total': item.lineTotal,
      });
    }
    await AuditService().log(
      action: 'order_create',
      entityType: 'order',
      entityId: order.id,
      userName: byName,
      details: {
        'order_no': orderNo,
        'retailer_id': retailerId,
        'total_rp': totalRp,
        'items': items.length,
      },
    );
    try {
      await NotificationService().create(
        title: 'নতুন অর্ডার: $orderNo',
        body: '${items.length} আইটেম, মোট RP $totalRp টাকা — নিশ্চিত করুন।',
        roleTarget: 'manager',
        type: 'order',
      );
    } catch (_) {}
    return order;
  }

  Future<void> confirmOrder(ShopOrder order,
      {required String byName}) async {
    if (!order.canConfirm) {
      throw StateError('এই অর্ডার আর নিশ্চিত করা যাবে না (${order.statusLabel})');
    }
    // Re-check stock at confirm time — stock may have moved since.
    final detail = await fetchOrderDetail(order.id);
    final items = detail?.items ?? order.items;
    for (final item in items) {
      final available = await _stock.availableQty(item.modelId);
      if (item.qty > available) {
        throw ArgumentError(
            '${item.label}: স্টকে আছে মাত্র $available পিস, ${item.qty} পিস চাওয়া হয়েছে');
      }
    }
    await SupabaseService.client
        .from('orders')
        .update({'status': 'confirmed'})
        .eq('id', order.id);
    await AuditService().log(
      action: 'order_confirm',
      entityType: 'order',
      entityId: order.id,
      userName: byName,
      details: {'order_no': order.orderNo},
    );
  }

  /// Deliver: decrement real stock per line (reason 'sale').
  /// Only a confirmed order can be delivered.
  Future<void> deliverOrder(ShopOrder order,
      {required String byName}) async {
    if (!order.canDeliver) {
      throw StateError('ডেলিভারি করতে হলে আগে অর্ডার নিশ্চিত করতে হবে');
    }
    final detail = await fetchOrderDetail(order.id);
    final items = detail?.items ?? order.items;
    for (final item in items) {
      await _stock.adjustStock(
        modelId: item.modelId,
        delta: -item.qty,
        reason: 'sale',
        reference: order.orderNo,
        byName: byName,
      );
    }
    await SupabaseService.client
        .from('orders')
        .update({'status': 'delivered'})
        .eq('id', order.id);
    await AuditService().log(
      action: 'order_deliver',
      entityType: 'order',
      entityId: order.id,
      userName: byName,
      details: {'order_no': order.orderNo, 'total_rp': order.totalRp},
    );
    try {
      await NotificationService().create(
        title: 'ডেলিভারি হয়েছে: ${order.orderNo}',
        body: 'মোট RP ${order.totalRp} টাকা — বাকি হিসাবে যোগ হয়েছে।',
        roleTarget: 'manager',
        type: 'order',
      );
    } catch (_) {}
  }

  /// Cancel a pending / confirmed order. A confirmed order's
  /// reservation is released automatically (reservations are
  /// computed from confirmed orders, so nothing else is needed).
  /// A delivered order cannot be cancelled.
  Future<void> cancelOrder(ShopOrder order,
      {required String byName}) async {
    if (!order.canCancel) {
      throw StateError('ডেলিভারি হয়ে যাওয়া অর্ডার বাতিল করা যায় না');
    }
    await SupabaseService.client
        .from('orders')
        .update({'status': 'cancelled'})
        .eq('id', order.id);
    await AuditService().log(
      action: 'order_cancel',
      entityType: 'order',
      entityId: order.id,
      userName: byName,
      details: {'order_no': order.orderNo},
    );
  }
}
