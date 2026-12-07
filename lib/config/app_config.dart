import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Supabase + app configuration.
///
/// Priority: --dart-define wins, then .env file.
/// Settings-এ সেভ করা তথ্য (secure storage) থাকলে সেটা সবার উপরে —
/// সেটা SupabaseConfigService.resolveConfig() দেখে (SupabaseService.init)।
/// No real key is ever committed — see .env.example.
class AppConfig {
  static String get supabaseUrl {
    const defined = String.fromEnvironment('SUPABASE_URL');
    if (defined.isNotEmpty) return defined;
    return dotenv.env['SUPABASE_URL'] ?? '';
  }

  static String get supabaseAnonKey {
    const defined = String.fromEnvironment('SUPABASE_ANON_KEY');
    if (defined.isNotEmpty) return defined;
    return dotenv.env['SUPABASE_ANON_KEY'] ?? '';
  }

  static bool get isConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  /// The 8 brands Firoza Enterprise deals in.
  static const List<String> brands = [
    'Honor',
    'Infinix',
    'Itel',
    'Oppo',
    'Realme/Xiaomi',
    'Tecno',
    'Vivo',
    'Samsung',
  ];

  static const List<String> statuses = ['active', 'discontinued', 'upcoming'];

  static const Map<String, String> statusLabels = {
    'active': 'চালু',
    'discontinued': 'বন্ধ',
    'upcoming': 'আসছে',
  };
}
