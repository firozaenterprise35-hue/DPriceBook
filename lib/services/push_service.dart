import 'dart:io';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'notification_service.dart';
import 'supabase_service.dart';

/// FCM push notifications (Phase 2).
///
/// SAFE INIT: if Firebase is not configured yet (no google-services.json
/// / GoogleService-Info.plist — the user adds those later, see README),
/// Firebase.initializeApp() throws and init() simply returns false.
/// The app keeps running with in-app + local notifications only.
/// No Firebase key is ever in this file.
///
/// How push works once configured:
///  1. This service saves the device's FCM token to public.push_tokens.
///  2. The Supabase Edge Function supabase/functions/send-price-notification/
///     reads public.notifications and sends FCM to the tokens of the
///     matching role (retailer rows carry RP/MRP only, never DP).
///  3. Foreground messages are shown as local notifications; tapping
///     one stores its modelId in [pendingModelId] for Home to open.
class PushService {
  static bool _ready = false;
  static bool get isReady => _ready;

  /// modelId of the last tapped push (Home opens it, then clears it).
  static String? pendingModelId;

  /// Initialise Firebase + FCM. Returns true only when push is live.
  /// Never throws — callers treat false as "push not set up yet".
  static Future<bool> init() async {
    if (_ready) return true;
    try {
      await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(alert: true, badge: true, sound: true);
      await _saveToken();
      FirebaseMessaging.instance.onTokenRefresh.listen((_) async {
        await _saveToken();
      });
      FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
        final title = message.notification?.title ?? 'Firoza PriceBook';
        final body = message.notification?.body ?? '';
        await LocalNotificationService.instance.show(
          title: title,
          body: body,
          payload: message.data['model_id']?.toString(),
        );
      });
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
        final modelId = message.data['model_id']?.toString();
        if (modelId != null && modelId.isNotEmpty) {
          pendingModelId = modelId;
        }
      });
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      final firstId = initial?.data['model_id']?.toString();
      if (firstId != null && firstId.isNotEmpty) pendingModelId = firstId;
      _ready = true;
      return true;
    } catch (e) {
      // Firebase not configured yet (no google-services.json etc.)
      // or running on a platform without FCM — push stays off.
      debugPrint('FCM push not configured: $e');
      _ready = false;
      return false;
    }
  }

  static Future<void> _saveToken() async {
    try {
      final user = SupabaseService.client.auth.currentUser;
      if (user == null) return;
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null || token.isEmpty) return;
      final platform = Platform.isIOS ? 'ios' : 'android';
      await SupabaseService.client.from('push_tokens').upsert({
        'user_id': user.id,
        'token': token,
        'platform': platform,
      }, onConflict: 'user_id,token');
    } catch (_) {
      // Token save must never break login / app start.
    }
  }

  /// Re-save the token after login (call from AppProvider.loadProfile).
  /// No-op when Firebase is not configured.
  static Future<void> refreshToken() async {
    if (!_ready) return;
    await _saveToken();
  }

  /// Remove this device's token (called on logout).
  static Future<void> deleteToken() async {
    if (!_ready) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) return;
      await FirebaseMessaging.instance.deleteToken();
      await SupabaseService.client
          .from('push_tokens')
          .delete()
          .eq('token', token);
    } catch (_) {}
  }
}
