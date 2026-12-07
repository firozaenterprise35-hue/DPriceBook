import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'supabase_config_service.dart';

/// One-time Supabase initialisation. Call once from main() before runApp.
///
/// Config priority: (1) Settings-এ সেভ করা তথ্য (secure storage),
/// (2) --dart-define, (3) .env file (see .env.example).
/// No real key is ever stored in source code.
class SupabaseService {
  static String? _activeUrl;
  static String? _activeKey;
  static String activeSource = 'নেই';

  /// চালু সংযোগের URL (init-এর পর) — পরীক্ষার সময় মেলাতে কাজে লাগে।
  static String? get activeUrl => _activeUrl;

  /// চালু সংযোগের Key (init-এর পর) — শুধু সংযোগ পরীক্ষায় ব্যবহার হয়।
  static String? get activeKey => _activeKey;

  /// Supabase.initialize চলেছে কিনা (চালু না থাকলে false, ব্যতিক্রম নয়)।
  static bool get isInitialized {
    try {
      Supabase.instance.client;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// চালু client, না থাকলে null (ব্যতিক্রম ছোড়ে না)।
  static SupabaseClient? get maybeClient =>
      isInitialized ? Supabase.instance.client : null;

  static Future<void> init() async {
    try {
      await dotenv.load(fileName: '.env');
    } catch (_) {
      // No .env file — saved config / --dart-define (if any) are used.
    }
    final resolved = await SupabaseConfigService().resolveConfig();
    if (!resolved.isConfigured) {
      throw StateError(
        'Supabase URL + Anon Key পাওয়া যায়নি। Settings → Supabase '
        'সংযোগ থেকে URL আর Key দিয়ে সংযোগ পরীক্ষা করে সংরক্ষণ করুন, '
        'অথবা .env ফাইলে SUPABASE_URL আর SUPABASE_ANON_KEY বসান।',
      );
    }
    _activeUrl = resolved.url;
    _activeKey = resolved.key;
    activeSource = resolved.source.label;
    await Supabase.initialize(
      url: resolved.url,
      anonKey: resolved.key,
    );
  }

  static SupabaseClient get client => Supabase.instance.client;

  /// Realtime channel for live price updates (dashboard / list refresh).
  static RealtimeChannel modelsChannel(void Function() onChange) {
    return client
        .channel('public:models')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'models',
          callback: (_) => onChange(),
        )
        .subscribe();
  }
}
