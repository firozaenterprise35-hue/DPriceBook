import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';
import 'providers/app_provider.dart';
import 'screens/home_screen.dart';
import 'screens/lock_screen.dart';
import 'screens/login_screen.dart';
import 'services/app_lock_service.dart';
import 'services/auto_backup_service.dart';
import 'services/notification_service.dart';
import 'services/push_service.dart';
import 'services/supabase_service.dart';
import 'widgets/supabase_connection_card.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var configError = '';
  try {
    await SupabaseService.init();
  } catch (e) {
    configError = e.toString();
  }
  if (configError.isEmpty) {
    // Local notifications (on-device, no Firebase needed).
    // Tapping one stores its modelId so Home can open that model.
    // Workmanager periodic task for auto backup (Android).
    // Both are best-effort: if either fails, the app still starts
    // and the start-up check in AppProvider does the same work.
    try {
      await LocalNotificationService.instance.init(
        onNotificationTap: (payload) {
          if (payload != null && payload.isNotEmpty) {
            PushService.pendingModelId = payload;
          }
        },
      );
    } catch (_) {}
    // FCM push (Phase 2): safe init — returns false when Firebase is
    // not configured yet, and the app keeps working without push.
    try {
      await PushService.init();
    } catch (_) {}
    try {
      await Workmanager().initialize(autoBackupCallbackDispatcher);
      await AutoBackupService().registerBackgroundTask();
    } catch (_) {}
  }
  runApp(PriceBookApp(configError: configError));
}

class PriceBookApp extends StatelessWidget {
  final String configError;
  const PriceBookApp({super.key, this.configError = ''});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppProvider(),
      child: MaterialApp(
        title: 'Firoza PriceBook',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0B6E4F)),
          useMaterial3: true,
        ),
        home: configError.isNotEmpty
            ? ConfigErrorScreen(message: configError)
            : const AuthGate(),
      ),
    );
  }
}

/// Shows Login when signed out, Lock screen when a PIN is set and the
/// app was just started (or was in the background 5+ minutes), else Home.
/// Session persists (Supabase stores it on device).
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  final _lock = AppLockService();
  bool _locked = false;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Supabase.instance.client.auth.onAuthStateChange.listen((_) {
      if (mounted) setState(() {});
    });
    _checkLock();
  }

  Future<void> _checkLock() async {
    final locked = await _lock.shouldLock();
    if (mounted) setState(() {
      _locked = locked;
      _checked = true;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _lock.markBackgrounded();
    } else if (state == AppLifecycleState.resumed) {
      _checkLock();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = Supabase.instance.client.auth.currentSession;
    if (session == null) return const LoginScreen();
    if (!_checked) {
      return const Scaffold(
          body: Center(child: CircularProgressIndicator()));
    }
    if (_locked) {
      return LockScreen(
        lockService: _lock,
        onUnlocked: () => setState(() => _locked = false),
        onForgotPin: () async {
          // Forgot PIN: sign out; the owner signs in again with the
          // Supabase password and sets a new PIN in Settings.
          await Supabase.instance.client.auth.signOut();
          if (mounted) setState(() => _locked = false);
        },
      );
    }
    return const HomeScreen();
  }
}

/// Supabase সংযোগ না থাকলে দেখানো স্ক্রিন — অ্যাপ ক্র্যাশ করে না।
/// এখান থেকেই URL + Key দিয়ে সংযোগ পরীক্ষা করে সংরক্ষণ করা যায়,
/// তারপর অ্যাপ বন্ধ করে আবার খুললে লগইন স্ক্রিন আসবে।
/// (.env ফাইল দিয়েও সেটআপ করা যায় — README.md দেখুন।)
class ConfigErrorScreen extends StatelessWidget {
  final String message;
  const ConfigErrorScreen({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Firoza PriceBook')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Supabase সংযোগ নেই',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          const Text(
              'অ্যাপ চালাতে Supabase সংযোগ লাগবে। নিচে URL আর Anon Key '
              'দিয়ে "সংযোগ পরীক্ষা করুন" চাপুন — ঠিক থাকলে "সংরক্ষণ করুন", '
              'তারপর অ্যাপ বন্ধ করে আবার খুলুন।'),
          const SizedBox(height: 8),
          SelectableText(message,
              style: const TextStyle(color: Colors.grey)),
          const SizedBox(height: 16),
          const SupabaseConnectionCard(),
        ],
      ),
    );
  }
}
