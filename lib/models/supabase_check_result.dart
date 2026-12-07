/// Supabase সংযোগ পরীক্ষার ফলাফল (Settings → Supabase সংযোগ)।
///
/// প্রতিটা ধাপ আলাদা করে পাস / ব্যর্থ / বাদ দেওয়া দেখায়, যাতে
/// ব্যবহারকারী বুঝতে পারেন ঠিক কোথায় আটকেছে — URL ভুল, Key ভুল,
/// schema.sql চালানো হয়নি, নাকি ইন্টারনেট নেই।
/// এখানে Key কখনো পুরো রাখা হয় না — শুধু পরীক্ষা করা URL রাখা হয়।
enum CheckStepStatus { passed, failed, skipped }

class SupabaseCheckStep {
  final String title;
  final String detail;
  final CheckStepStatus status;

  /// কত মিলিসেকেন্ড লেগেছে (English digit-এ দেখানো হয়)।
  final int ms;

  /// এই ধাপ ব্যর্থ হলে সত্যি — বাকি ধাপের উপর নির্ভর করে না।
  final bool required;

  /// ব্যর্থ হলে বাংলায় কী করতে হবে।
  final String? fix;

  const SupabaseCheckStep({
    required this.title,
    required this.detail,
    required this.status,
    required this.ms,
    this.required = true,
    this.fix,
  });

  bool get isPassed => status == CheckStepStatus.passed;
  bool get isFailed => status == CheckStepStatus.failed;
  bool get isSkipped => status == CheckStepStatus.skipped;
}

class SupabaseCheckResult {
  /// যে URL পরীক্ষা করা হয়েছে।
  final String url;

  /// পরীক্ষা করা URL-র উৎস (সেভ করা তথ্য / .env / --dart-define)।
  final String sourceLabel;
  final List<SupabaseCheckStep> steps;
  final int totalMs;
  final DateTime checkedAt;

  /// ডেটাবেসে যা দেখা গেছে (লগইন ছাড়া গণনা সীমিত হতে পারে)।
  final int? brandsCount;
  final int? modelsCount;

  /// পরীক্ষার সময় লগইন করা থাকলে ওই ইমেইল।
  final String? sessionEmail;

  const SupabaseCheckResult({
    required this.url,
    required this.sourceLabel,
    required this.steps,
    required this.totalMs,
    required this.checkedAt,
    this.brandsCount,
    this.modelsCount,
    this.sessionEmail,
  });

  /// সংযুক্ত মানতে হলে আবশ্যিক ধাপগুলো (URL, সার্ভার, Key, ডেটাবেস)
  /// সব পাস করতে হবে। লগইন / RLS ধাপ তথ্যমূলক — সেগুলো বাদ গেলেও
  /// সংযোগ সফল ধরা হয়।
  bool get connected => steps
      .where((s) => s.required)
      .every((s) => s.isPassed);

  String get overallMessage =>
      connected ? 'সংযোগ সফল হয়েছে' : 'সংযোগ ব্যর্থ হয়েছে';

  /// প্রথম ব্যর্থ ধাপের সমাধান (বাংলায়), না থাকলে null।
  String? get suggestion {
    for (final s in steps) {
      if (s.isFailed && s.fix != null) return s.fix;
    }
    return null;
  }
}
