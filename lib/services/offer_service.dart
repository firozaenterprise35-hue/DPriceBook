import '../models/offer.dart';
import '../models/price_model.dart';
import '../models/profile.dart';
import 'audit_service.dart';
import 'supabase_service.dart';

/// Offer / Scheme Manager (public.offers).
/// Retailers NEVER query the table — they read the retailer_offers
/// view (active offers only). Staff read the table.
class OfferService {
  static const _table = 'offers';
  static const _retailerView = 'retailer_offers';

  Future<List<Offer>> fetchOffers({
    required UserRole role,
    bool includeInactive = false,
  }) async {
    final client = SupabaseService.client;
    if (role == UserRole.retailer) {
      final rows = await client
          .from(_retailerView)
          .select()
          .order('created_at', ascending: false);
      return (rows as List)
          .map((e) => Offer.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    var q = client.from(_table).select();
    if (!includeInactive) q = q.eq('is_active', true);
    final rows = await q.order('created_at', ascending: false);
    return (rows as List)
        .map((e) => Offer.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Active offers valid today, for all roles (retailers via the view).
  Future<List<Offer>> fetchActiveOffers({required UserRole role}) async {
    final list = await fetchOffers(role: role);
    final today = DateTime.now();
    return list.where((o) => o.isValidOn(today)).toList();
  }

  /// The best (first) active offer applying to [model] today.
  /// Priority: model-specific > brand-wide > all-models; then newest.
  Offer? activeOfferFor(PriceModel model, List<Offer> activeOffers) {
    final today = DateTime.now();
    final mine = activeOffers
        .where((o) => o.isValidOn(today) && o.appliesTo(model))
        .toList();
    if (mine.isEmpty) return null;
    int rank(Offer o) {
      if (o.modelId != null && o.modelId!.isNotEmpty) return 0;
      if (o.brand != null && o.brand!.isNotEmpty) return 1;
      return 2;
    }

    mine.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      return (b.createdAt ?? DateTime(2000))
          .compareTo(a.createdAt ?? DateTime(2000));
    });
    return mine.first;
  }

  /// RP after the best active offer (unchanged when no offer applies).
  double effectiveRp(PriceModel model, List<Offer> activeOffers) {
    final offer = activeOfferFor(model, activeOffers);
    if (offer == null) return model.rp;
    return offer.effectiveRp(model.rp);
  }

  Future<Offer> addOffer(Offer offer, {String byName = ''}) async {
    _validate(offer);
    final row = await SupabaseService.client
        .from(_table)
        .insert({...offer.toJson(), 'created_by': SupabaseService.client.auth.currentUser?.id})
        .select()
        .single();
    final created = Offer.fromJson(Map<String, dynamic>.from(row as Map));
    await AuditService().log(
      action: 'offer_add',
      entityType: 'offer',
      entityId: created.id,
      userName: byName,
      details: {'title': created.title, 'type': created.type},
    );
    return created;
  }

  Future<Offer> updateOffer(Offer offer, {String byName = ''}) async {
    _validate(offer);
    final row = await SupabaseService.client
        .from(_table)
        .update(offer.toJson())
        .eq('id', offer.id)
        .select()
        .single();
    final updated = Offer.fromJson(Map<String, dynamic>.from(row as Map));
    await AuditService().log(
      action: 'offer_edit',
      entityType: 'offer',
      entityId: updated.id,
      userName: byName,
      details: {'title': updated.title, 'type': updated.type},
    );
    return updated;
  }

  /// Deactivate (not delete) — keeps history, hides from shoppers.
  Future<void> deactivate(String id, {String byName = ''}) async {
    await SupabaseService.client
        .from(_table)
        .update({'is_active': false})
        .eq('id', id);
    await AuditService().log(
      action: 'offer_edit',
      entityType: 'offer',
      entityId: id,
      userName: byName,
      details: {'is_active': false},
    );
  }

  Future<void> reactivate(String id, {String byName = ''}) async {
    await SupabaseService.client
        .from(_table)
        .update({'is_active': true})
        .eq('id', id);
    await AuditService().log(
      action: 'offer_edit',
      entityType: 'offer',
      entityId: id,
      userName: byName,
      details: {'is_active': true},
    );
  }

  /// Permanent delete — owner only (enforced by RLS too).
  Future<void> delete(String id, {String byName = ''}) async {
    await SupabaseService.client.from(_table).delete().eq('id', id);
    await AuditService().log(
      action: 'offer_delete',
      entityType: 'offer',
      entityId: id,
      userName: byName,
    );
  }

  static void _validate(Offer o) {
    if (o.title.trim().isEmpty) throw ArgumentError('অফারের নাম দিতে হবে');
    if (o.type == 'percent_discount' && (o.value < 1 || o.value > 99)) {
      throw ArgumentError('শতকরা ছাড় 1 থেকে 99-এর মধ্যে হতে হবে');
    }
    if ((o.type == 'flat_discount' || o.type == 'cashback') && o.value <= 0) {
      throw ArgumentError('ছাড় / ক্যাশব্যাকের টাকা 0-এর বেশি হতে হবে');
    }
    if (o.type == 'buy_x_get_y' && (o.buyQty <= 0 || o.getQty <= 0)) {
      throw ArgumentError('কিনলে ফ্রি-তে কত কিনলে কত ফ্রি — দুটোই 1 বা বেশি হতে হবে');
    }
    if (o.validFrom != null &&
        o.validTo != null &&
        o.validTo!.isBefore(o.validFrom!)) {
      throw ArgumentError('শেষের তারিখ শুরুর তারিখের আগে হতে পারবে না');
    }
  }
}
