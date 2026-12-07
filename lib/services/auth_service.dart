import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/profile.dart';
import 'audit_service.dart';
import 'push_service.dart';
import 'supabase_service.dart';

/// Supabase Email/Password auth.
/// - Login: email + password, session persists automatically (Supabase
///   stores the session on device).
/// - Signup: creates an auth user; the owner then sets the role in
///   Settings > Users (profiles table). New signups default to retailer.
/// - Forgot password: Supabase sends a reset email.
/// No user or password is hardcoded anywhere in this app.
class AuthService {
  SupabaseClient get _client => SupabaseService.client;

  User? get currentUser => _client.auth.currentUser;
  bool get isSignedIn => currentUser != null;
  Stream<AuthState> get authStateChanges => _client.auth.onAuthStateChange;

  Future<void> signIn(String email, String password) async {
    await _client.auth.signInWithPassword(email: email, password: password);
    await AuditService().log(
      action: 'login',
      entityType: 'user',
      userName: email,
    );
    // Save this device's FCM token now that a user is signed in.
    await PushService.refreshToken();
  }

  Future<void> signUp({
    required String email,
    required String password,
    required String name,
    String phone = '',
  }) async {
    final res = await _client.auth.signUp(
      email: email,
      password: password,
      data: {'name': name, 'phone': phone},
    );
    final user = res.user;
    if (user != null) {
      // Profile row for the new user (RLS: insert own row allowed).
      await _client.from('profiles').upsert({
        'id': user.id,
        'name': name,
        'phone': phone,
        'role': 'retailer',
      });
      await AuditService().log(
        action: 'signup',
        entityType: 'user',
        entityId: user.id,
        userName: name,
        details: {'email': email},
      );
    }
  }

  Future<void> resetPassword(String email) async {
    await _client.auth.resetPasswordForEmail(email);
  }

  Future<void> signOut() async {
    final email = currentUser?.email ?? '';
    // Audit + push-token cleanup BEFORE signing out (both need the user).
    await AuditService().log(
      action: 'logout',
      entityType: 'user',
      userName: email,
    );
    await PushService.deleteToken();
    await _client.auth.signOut();
  }

  /// The signed-in user's profile (role decides what the app shows).
  Future<Profile?> fetchProfile() async {
    final user = currentUser;
    if (user == null) return null;
    final row = await _client
        .from('profiles')
        .select()
        .eq('id', user.id)
        .maybeSingle();
    if (row == null) return Profile(id: user.id);
    return Profile.fromJson(Map<String, dynamic>.from(row as Map));
  }

  /// Owner changes another user's role (owner only, enforced by RLS).
  Future<void> setUserRole(String userId, UserRole role) async {
    await _client.from('profiles').update({'role': role.value}).eq('id', userId);
    await AuditService().log(
      action: 'role_change',
      entityType: 'user',
      entityId: userId,
      details: {'new_role': role.value},
    );
  }

  Future<List<Profile>> listProfiles() async {
    final rows = await _client
        .from('profiles')
        .select()
        .order('created_at', ascending: true);
    return (rows as List)
        .map((e) => Profile.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }
}
