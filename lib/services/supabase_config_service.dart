import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import '../config/app_config.dart';

/// Supabase সংযোগের তথ্য কোথা থেকে এলো।
enum SupabaseConfigSource { saved, dartDefine, envFile, none }

extension SupabaseConfigSourceX on SupabaseConfigSource {
  String get label {
    switch (this) {
      case SupabaseConfigSource.saved:
        return 'সেভ করা তথ্য (Settings)';
      case SupabaseConfigSource.dartDefine:
        return '--dart-define';
      case SupabaseConfigSource.envFile:
        return '.env ফাইল';
      case SupabaseConfigSource.none:
        return 'নেই';
    }
  }
}

/// একটিভ Supabase সংযোগের তথ্য (URL + Key + উৎস)।
class SupabaseConfig {
  final String url;
  final String key;
  final SupabaseConfigSource source;

  const SupabaseConfig({
    required this.url,
    required this.key,
    required this.source,
  });

  bool get isConfigured => url.isNotEmpty && key.isNotEmpty;
}

/// Supabase URL + Anon Key সংরক্ষণ ও পড়া (Settings → Supabase সংযোগ)।
///
/// - Key শুধু flutter_secure_storage-এ থাকে (ফোনের encrypted storage)।
///   SharedPreferences-এ নয়, কোডে নয়, Supabase টেবিলে নয়, লগেও নয়।
/// - অগ্রাধিকার (startup-এ): (1) সেভ করা তথ্য, (2) --dart-define,
///   (3) .env ফাইল। সেভ করা তথ্য থাকলে .env উপেক্ষা করা হয়।
/// - Supabase.initialize অ্যাপ চালুতে একবারই চলে, তাই নতুন তথ্য
///   সেভ করলে তা পরের বার অ্যাপ খুললে চালু হবে — কার্ডে রিস্টার্ট
///   নির্দেশনা দেখানো হয়, নীরবে পুরনো সংযোগ চালিয়ে যাওয়া হয় না।
class SupabaseConfigService {
  static const _urlKey = 'supabase_url';
  static const _keyKey = 'supabase_anon_key';

  final FlutterSecureStorage _storage = const FlutterSecureStorage();

  /// সেভ করা URL + Key (না থাকলে null)।
  Future<(String, String)?> getSavedConfig() async {
    final url = await _storage.read(key: _urlKey);
    final key = await _storage.read(key: _keyKey);
    if (url == null ||
        url.trim().isEmpty ||
        key == null ||
        key.trim().isEmpty) {
      return null;
    }
    return (url.trim(), key.trim());
  }

  Future<bool> get hasSavedConfig async => await getSavedConfig() != null;

  /// URL ঠিক আছে কিনা: https://<project-ref>.supabase.co হতে হবে।
  static bool isValidUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.isAbsolute) return false;
    return uri.scheme == 'https' && uri.host.endsWith('.supabase.co');
  }

  /// Anon Key ঠিক আছে কিনা (খালি / খুব ছোট নয়, ফাঁকা নেই)।
  /// আসল যাচাই সংযোগ পরীক্ষায় হয় — এটা শুধু ভুল টাইপ ধরে।
  static bool isValidKey(String key) {
    final k = key.trim();
    return k.length >= 20 && !k.contains(' ');
  }

  /// Key মাস্ক করে দেখানো — প্রথম 6 + শেষ 4 অক্ষর শুধু।
  /// যেমন: sbp_12ab…9x7z (ছোট Key হলে পুরোটা ঢেকে দেওয়া হয়)।
  static String maskedKey(String key) {
    final k = key.trim();
    if (k.length <= 10) return '••••••••';
    return '${k.substring(0, 6)}…${k.substring(k.length - 4)}';
  }

  /// নতুন URL + Key সেভ করুন (ফরম্যাট ভুল হলে ArgumentError)।
  Future<void> saveConfig(String url, String key) async {
    final u = url.trim();
    final k = key.trim();
    if (!isValidUrl(u)) {
      throw ArgumentError(
          'URL ঠিক নয় — হতে হবে https://YOUR-PROJECT-REF.supabase.co');
    }
    if (!isValidKey(k)) {
      throw ArgumentError('Anon Key ঠিক নয় — পুরো key কপি করে বসান');
    }
    await _storage.write(key: _urlKey, value: u);
    await _storage.write(key: _keyKey, value: k);
  }

  /// সেভ করা সংযোগ মুছুন। পরের বার .env / --dart-define থেকে
  /// নেওয়া হবে; সেটাও না থাকলে অ্যাপ সেটআপ চাইবে।
  Future<void> clearConfig() async {
    await _storage.delete(key: _urlKey);
    await _storage.delete(key: _keyKey);
  }

  /// চালুতে কোন তথ্য ব্যবহার হবে: সেভ করা > --dart-define > .env।
  Future<SupabaseConfig> resolveConfig() async {
    final saved = await getSavedConfig();
    if (saved != null) {
      return SupabaseConfig(
        url: saved.$1,
        key: saved.$2,
        source: SupabaseConfigSource.saved,
      );
    }
    final url = AppConfig.supabaseUrl;
    final key = AppConfig.supabaseAnonKey;
    if (url.isEmpty || key.isEmpty) {
      return const SupabaseConfig(
        url: '',
        key: '',
        source: SupabaseConfigSource.none,
      );
    }
    final fromDefine =
        const String.fromEnvironment('SUPABASE_URL').isNotEmpty;
    return SupabaseConfig(
      url: url,
      key: key,
      source: fromDefine
          ? SupabaseConfigSource.dartDefine
          : SupabaseConfigSource.envFile,
    );
  }
}
