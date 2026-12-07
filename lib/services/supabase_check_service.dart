import 'dart:async';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/profile.dart';
import '../models/supabase_check_result.dart';
import 'supabase_config_service.dart';
import 'supabase_service.dart';

/// Supabase সংযোগ পরীক্ষা — আসল যাচাই, ভান নয়।
///
/// নতুন তথ্য পরীক্ষা করতে মূল client ব্যবহার করা হয় না: শুধু এই
/// পরীক্ষার জন্য আলাদা `SupabaseClient(url, key)` বানানো হয়, তাই
/// সেভ / রিস্টার্ট করার আগেই নতুন তথ্য যাচাই করা যায়। মূল client
/// (`authedClient`) শুধু তখনই ব্যবহার হয় যখন পরীক্ষা করা URL-ই
/// এখন চালু সংযোগের URL — লগইন অবস্থা আর RLS যাচাইয়ের জন্য।
///
/// ধাপ (ক্রমে): 1) URL ফরম্যাট, 2) সার্ভারে পৌঁছানো,
/// 3) Anon Key গ্রহণ, 4) ডেটাবেস টেবিল + সংখ্যা,
/// 5) লগইন অবস্থা (তথ্যমূলক), 6) RLS যাচাই (তথ্যমূলক)।
/// 1–4 আবশ্যিক — এগুলো পাস করলেই "সংযুক্ত"।
class SupabaseCheckService {
  static const _timeout = Duration(seconds: 8);

  Future<SupabaseCheckResult> testConnection({
    required String url,
    required String key,
    SupabaseClient? authedClient,
    UserRole? role,
    String sourceLabel = '',
  }) async {
    final total = Stopwatch()..start();
    final cleanUrl = url.trim();
    final cleanKey = key.trim();
    final steps = <SupabaseCheckStep>[];
    bool schemaMissing = false;
    int? brandsCount;
    int? modelsCount;
    String? sessionEmail;

    SupabaseCheckResult done() {
      return SupabaseCheckResult(
        url: cleanUrl,
        sourceLabel: sourceLabel,
        steps: steps,
        totalMs: total.elapsedMilliseconds,
        checkedAt: DateTime.now(),
        brandsCount: brandsCount,
        modelsCount: modelsCount,
        sessionEmail: sessionEmail,
      );
    }

    // 1) URL ফরম্যাট।
    var sw = Stopwatch()..start();
    if (!SupabaseConfigService.isValidUrl(cleanUrl)) {
      steps.add(SupabaseCheckStep(
        title: 'URL যাচাই',
        detail: 'URL ঠিক নয়: $cleanUrl',
        status: CheckStepStatus.failed,
        ms: sw.elapsedMilliseconds,
        fix: 'URL হতে হবে https://YOUR-PROJECT-REF.supabase.co — '
            'Supabase Dashboard → Settings → API → Project URL থেকে কপি করুন।',
      ));
      return done();
    }
    steps.add(SupabaseCheckStep(
      title: 'URL যাচাই',
      detail: 'URL ঠিক আছে',
      status: CheckStepStatus.passed,
      ms: sw.elapsedMilliseconds,
    ));

    // 2) সার্ভারে পৌঁছানো (Auth health endpoint)।
    sw = Stopwatch()..start();
    try {
      final res = await http
          .get(Uri.parse('$cleanUrl/auth/v1/health'))
          .timeout(_timeout);
      if (res.statusCode == 200) {
        steps.add(SupabaseCheckStep(
          title: 'সার্ভারে পৌঁছানো',
          detail: 'Supabase সার্ভার সাড়া দিচ্ছে',
          status: CheckStepStatus.passed,
          ms: sw.elapsedMilliseconds,
        ));
      } else {
        steps.add(SupabaseCheckStep(
          title: 'সার্ভারে পৌঁছানো',
          detail: 'সার্ভার সাড়া দিচ্ছে না (HTTP ${res.statusCode})',
          status: CheckStepStatus.failed,
          ms: sw.elapsedMilliseconds,
          fix: 'URL-টা আবার মিলিয়ে দেখুন। Supabase প্রজেক্ট paused '
              'থাকলে Dashboard থেকে Resume করুন।',
        ));
        return done();
      }
    } on TimeoutException {
      steps.add(SupabaseCheckStep(
        title: 'সার্ভারে পৌঁছানো',
        detail: 'সময় শেষ — সার্ভারে পৌঁছানো যায়নি',
        status: CheckStepStatus.failed,
        ms: sw.elapsedMilliseconds,
        fix: 'ইন্টারনেট সংযোগ দেখুন। VPN চালু থাকলে বন্ধ করে আবার চেষ্টা করুন।',
      ));
      return done();
    } on SocketException {
      steps.add(SupabaseCheckStep(
        title: 'সার্ভারে পৌঁছানো',
        detail: 'ইন্টারনেট নেই বা সার্ভারে পৌঁছানো যাচ্ছে না',
        status: CheckStepStatus.failed,
        ms: sw.elapsedMilliseconds,
        fix: 'ফোনের ইন্টারনেট চালু আছে কিনা দেখুন, তারপর আবার চেষ্টা করুন।',
      ));
      return done();
    } catch (e) {
      steps.add(SupabaseCheckStep(
        title: 'সার্ভারে পৌঁছানো',
        detail: 'সমস্যা: $e',
        status: CheckStepStatus.failed,
        ms: sw.elapsedMilliseconds,
        fix: 'URL ঠিক আছে কিনা আর ইন্টারনেট আছে কিনা দেখুন।',
      ));
      return done();
    }

    // 3) Anon Key — শুধু পরীক্ষার জন্য আলাদা client।
    final temp = SupabaseClient(cleanUrl, cleanKey);
    sw = Stopwatch()..start();
    try {
      await temp.from('brands').select('id').limit(1).timeout(_timeout);
      steps.add(SupabaseCheckStep(
        title: 'Anon Key যাচাই',
        detail: 'Key গ্রহণ করা হয়েছে',
        status: CheckStepStatus.passed,
        ms: sw.elapsedMilliseconds,
      ));
    } on PostgrestException catch (e) {
      if (_isMissingTable(e)) {
        // Key ঠিক আছে (সার্ভার টেবিল খুঁজেছে), শুধু schema চালানো হয়নি।
        schemaMissing = true;
        steps.add(SupabaseCheckStep(
          title: 'Anon Key যাচাই',
          detail: 'Key গ্রহণ করা হয়েছে — তবে টেবিল পাওয়া যায়নি',
          status: CheckStepStatus.passed,
          ms: sw.elapsedMilliseconds,
        ));
      } else if (_isAuthError(e)) {
        steps.add(SupabaseCheckStep(
          title: 'Anon Key যাচাই',
          detail: 'Key ভুল — সার্ভার Key গ্রহণ করেনি',
          status: CheckStepStatus.failed,
          ms: sw.elapsedMilliseconds,
          fix: 'Supabase Dashboard → Settings → API → anon public key '
              'আবার কপি করে পুরোটা বসান। service_role key এখানে বসাবেন না।',
        ));
        return done();
      } else {
        steps.add(SupabaseCheckStep(
          title: 'Anon Key যাচাই',
          detail: 'সমস্যা: ${e.message}',
          status: CheckStepStatus.failed,
          ms: sw.elapsedMilliseconds,
          fix: 'Key আবার কপি করে বসান। তবু না হলে Supabase প্রজেক্ট ঠিক আছে কিনা দেখুন।',
        ));
        return done();
      }
    } on TimeoutException {
      steps.add(SupabaseCheckStep(
        title: 'Anon Key যাচাই',
        detail: 'সময় শেষ — সার্ভার থেকে উত্তর আসেনি',
        status: CheckStepStatus.failed,
        ms: sw.elapsedMilliseconds,
        fix: 'ইন্টারনেট দেখে আবার চেষ্টা করুন।',
      ));
      return done();
    } catch (e) {
      steps.add(SupabaseCheckStep(
        title: 'Anon Key যাচাই',
        detail: 'সমস্যা: $e',
        status: CheckStepStatus.failed,
        ms: sw.elapsedMilliseconds,
        fix: 'Key আবার কপি করে বসান।',
      ));
      return done();
    }

    // 4) ডেটাবেস — টেবিল + সংখ্যা। চালু সংযোগের URL হলে লগইন করা
    // client দিয়ে গোনা হয় (RLS অনুযায়ী পূর্ণ সংখ্যা); নতুন তথ্য
    // পরীক্ষা করলে temp client (anon) দিয়ে — তখন সংখ্যা সীমিত হতে পারে।
    final dbClient =
        (authedClient != null && SupabaseService.activeUrl == cleanUrl)
            ? authedClient
            : temp;
    sw = Stopwatch()..start();
    try {
      brandsCount = await _count(dbClient, 'brands');
      modelsCount = await _count(dbClient, 'models');
      if (schemaMissing) {
        steps.add(SupabaseCheckStep(
          title: 'ডেটাবেস — টেবিল',
          detail: 'টেবিল পাওয়া যায়নি',
          status: CheckStepStatus.failed,
          ms: sw.elapsedMilliseconds,
          fix: 'schema.sql চালানো হয়নি — Supabase Dashboard → SQL Editor-এ '
              'supabase/schema.sql (বা migrations) চালান।',
        ));
      } else {
        steps.add(SupabaseCheckStep(
          title: 'ডেটাবেস — টেবিল',
          detail: brandsCount != null && modelsCount != null
              ? 'ব্র্যান্ড ${brandsCount}টি, মডেল ${modelsCount}টি'
              : 'টেবিল আছে (সংখ্যা জানা যায়নি)',
          status: CheckStepStatus.passed,
          ms: sw.elapsedMilliseconds,
        ));
      }
    } on PostgrestException catch (e) {
      if (_isMissingTable(e)) {
        steps.add(SupabaseCheckStep(
          title: 'ডেটাবেস — টেবিল',
          detail: 'টেবিল পাওয়া যায়নি (brands / models)',
          status: CheckStepStatus.failed,
          ms: sw.elapsedMilliseconds,
          fix: 'schema.sql চালানো হয়নি — Supabase Dashboard → SQL Editor-এ '
              'supabase/schema.sql চালান।',
        ));
      } else {
        steps.add(SupabaseCheckStep(
          title: 'ডেটাবেস — টেবিল',
          detail: 'ডেটাবেস পড়তে সমস্যা: ${e.message}',
          status: CheckStepStatus.failed,
          ms: sw.elapsedMilliseconds,
          fix: 'লগইন করা আছে কিনা দেখুন। RLS পলিসি schema.sql থেকে তৈরি হয়েছে কিনা দেখুন।',
        ));
      }
    } catch (e) {
      steps.add(SupabaseCheckStep(
        title: 'ডেটাবেস — টেবিল',
        detail: 'সমস্যা: $e',
        status: CheckStepStatus.failed,
        ms: sw.elapsedMilliseconds,
        fix: 'লগইন আর schema.sql চালানো হয়েছে কিনা দেখুন।',
      ));
    }

    // 5) লগইন অবস্থা — তথ্যমূলক, ব্যর্থ হলে সংযোগ আটকায় না।
    sw = Stopwatch()..start();
    try {
      final user = authedClient?.auth.currentUser ?? temp.auth.currentUser;
      sessionEmail = user?.email;
      steps.add(SupabaseCheckStep(
        title: 'লগইন অবস্থা',
        detail: sessionEmail != null
            ? 'লগইন করা আছে: $sessionEmail'
            : 'লগইন করা নেই — লগইন করলে পূর্ণ যাচাই হবে',
        status: sessionEmail != null
            ? CheckStepStatus.passed
            : CheckStepStatus.skipped,
        ms: sw.elapsedMilliseconds,
        required: false,
      ));
    } catch (_) {
      steps.add(SupabaseCheckStep(
        title: 'লগইন অবস্থা',
        detail: 'জানা যায়নি',
        status: CheckStepStatus.skipped,
        ms: sw.elapsedMilliseconds,
        required: false,
      ));
    }

    // 6) RLS যাচাই — চালু সংযোগ + জানা রোল থাকলেই সম্ভব, নইলে বাদ।
    sw = Stopwatch()..start();
    if (authedClient != null && role != null) {
      if (role == UserRole.retailer) {
        try {
          final rows =
              await authedClient.from('retailer_models').select().limit(1);
          final hasDp = rows is List &&
              rows.any((r) => (r as Map).containsKey('dp'));
          steps.add(SupabaseCheckStep(
            title: 'RLS যাচাই',
            detail: hasDp
                ? 'সতর্কতা: রিটেইলার ভিউতে DP দেখা যাচ্ছে!'
                : 'RLS ঠিক আছে — রিটেইলার ভিউতে DP নেই',
            status: hasDp ? CheckStepStatus.failed : CheckStepStatus.passed,
            ms: sw.elapsedMilliseconds,
            required: false,
            fix: hasDp
                ? 'retailer_models ভিউতে DP কলাম আছে — schema.sql আবার চালান।'
                : null,
          ));
        } on PostgrestException catch (e) {
          steps.add(SupabaseCheckStep(
            title: 'RLS যাচাই',
            detail: _isMissingTable(e)
                ? 'retailer_models ভিউ পাওয়া যায়নি'
                : 'সমস্যা: ${e.message}',
            status: CheckStepStatus.failed,
            ms: sw.elapsedMilliseconds,
            required: false,
            fix: 'schema.sql চালানো হয়েছে কিনা দেখুন।',
          ));
        } catch (e) {
          steps.add(SupabaseCheckStep(
            title: 'RLS যাচাই',
            detail: 'সমস্যা: $e',
            status: CheckStepStatus.failed,
            ms: sw.elapsedMilliseconds,
            required: false,
          ));
        }
      } else {
        try {
          await authedClient.from('models').select('id').limit(1);
          steps.add(SupabaseCheckStep(
            title: 'RLS যাচাই',
            detail: 'মডেল পড়া যাচ্ছে — RLS ঠিক আছে',
            status: CheckStepStatus.passed,
            ms: sw.elapsedMilliseconds,
            required: false,
          ));
        } catch (e) {
          steps.add(SupabaseCheckStep(
            title: 'RLS যাচাই',
            detail: 'মডেল পড়া যাচ্ছে না: $e',
            status: CheckStepStatus.failed,
            ms: sw.elapsedMilliseconds,
            required: false,
            fix: 'লগইন করা আছে কিনা আর RLS পলিসি ঠিক আছে কিনা দেখুন।',
          ));
        }
      }
    } else {
      steps.add(SupabaseCheckStep(
        title: 'RLS যাচাই',
        detail: 'বাদ দেওয়া হয়েছে — নতুন তথ্য সেভ করে অ্যাপ রিস্টার্ট '
            'করলে লগইন অবস্থা দিয়ে যাচাই হবে',
        status: CheckStepStatus.skipped,
        ms: sw.elapsedMilliseconds,
        required: false,
      ));
    }

    return done();
  }

  /// টেবিলের সারি সংখ্যা। count API না চললে টেবিল আছে কিনা শুধু
  /// দেখে null ফেরত দেয় (ভুল সংখ্যা দেখানোর চেয়ে জানা যায়নি ভালো)।
  Future<int?> _count(SupabaseClient client, String table) async {
    try {
      final res = await client
          .from(table)
          .select('id')
          .count(CountOption.exact)
          .timeout(_timeout);
      return res.count;
    } catch (_) {
      final rows =
          await client.from(table).select('id').limit(1).timeout(_timeout);
      if (rows is List && rows.isNotEmpty) return null;
      return 0;
    }
  }

  bool _isMissingTable(PostgrestException e) {
    final code = e.code ?? '';
    final msg = e.message.toLowerCase();
    return code == '42P01' ||
        msg.contains('42p01') ||
        msg.contains('relation') && msg.contains('does not exist');
  }

  bool _isAuthError(PostgrestException e) {
    final code = (e.code ?? '').toLowerCase();
    final msg = e.message.toLowerCase();
    return code == '401' ||
        code.contains('pgrst301') ||
        msg.contains('invalid api key') ||
        msg.contains('invalid jwt') ||
        msg.contains('jwt expired') ||
        msg.contains('401');
  }
}
