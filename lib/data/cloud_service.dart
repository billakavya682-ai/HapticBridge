import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

import 'local_store.dart';

/// A Firebase problem explained in plain language.
class CloudException implements Exception {
  const CloudException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Firebase access for HapticBridge.
///
/// Every device signs in anonymously, so the database rules can require
/// `auth != null` and check that a message's senderId equals the writer's uid.
/// No email/password or personal data is collected.
class CloudService {
  CloudService._();
  static final CloudService instance = CloudService._();

  bool ready = false;
  String? initError;
  String? _databaseUrl;
  Future<User>? _signingIn;

  String? get databaseUrl => _databaseUrl;
  User? get user => ready ? FirebaseAuth.instance.currentUser : null;
  String? get uid => user?.uid;

  Future<void> init({required bool firebaseReady, String? error}) async {
    ready = firebaseReady;
    initError = error;
    _databaseUrl = await LocalStore.databaseUrl();
  }

  /// Database instance. Uses the URL saved in Lab → Connect when present,
  /// otherwise the default URL for the project in google-services.json.
  FirebaseDatabase get database {
    if (!ready) {
      throw const CloudException(
        'Firebase is not initialised. Check android/app/google-services.json.',
      );
    }
    final url = _databaseUrl;
    if (url == null) return FirebaseDatabase.instance;
    return FirebaseDatabase.instanceFor(app: Firebase.app(), databaseURL: url);
  }

  String get databaseUrlLabel {
    if (_databaseUrl != null) return _databaseUrl!;
    if (!ready) return 'Not available';
    try {
      final options = Firebase.app().options;
      return options.databaseURL ??
          'https://${options.projectId}-default-rtdb.firebaseio.com (default)';
    } catch (_) {
      return 'Default';
    }
  }

  Future<void> setDatabaseUrl(String? url) async {
    final value = url?.trim();
    if (value != null && value.isNotEmpty) {
      final uri = Uri.tryParse(value);
      final valid = uri != null &&
          uri.scheme == 'https' &&
          (uri.host.endsWith('firebaseio.com') ||
              uri.host.endsWith('firebasedatabase.app'));
      if (!valid) {
        throw const CloudException(
          'Enter the full Realtime Database URL, e.g. '
          'https://your-project-default-rtdb.asia-southeast1.firebasedatabase.app',
        );
      }
    }
    await LocalStore.setDatabaseUrl(value);
    _databaseUrl = (value == null || value.isEmpty) ? null : value;
  }

  /// Signs in anonymously once and returns the user.
  Future<User> ensureSignedIn() async {
    if (!ready) {
      throw CloudException(
        'Firebase is not initialised${initError != null ? ': $initError' : '.'}',
      );
    }
    final current = FirebaseAuth.instance.currentUser;
    if (current != null) return current;
    _signingIn ??= _signIn();
    try {
      return await _signingIn!;
    } finally {
      _signingIn = null;
    }
  }

  Future<User> _signIn() async {
    try {
      final result = await FirebaseAuth.instance
          .signInAnonymously()
          .timeout(const Duration(seconds: 15));
      final user = result.user;
      if (user == null) throw const CloudException('Sign-in returned no user.');
      return user;
    } on FirebaseAuthException catch (e) {
      throw CloudException(describeAuthError(e));
    } on TimeoutException {
      throw const CloudException(
          'Sign-in timed out. Check the internet connection.');
    }
  }

  static String describeAuthError(FirebaseAuthException e) {
    switch (e.code) {
      case 'operation-not-allowed':
      case 'admin-restricted-operation':
        return 'Anonymous sign-in is disabled. In Firebase console open '
            'Authentication → Sign-in method and enable "Anonymous".';
      case 'network-request-failed':
        return 'No internet connection.';
      default:
        return 'Sign-in failed (${e.code}): ${e.message ?? ''}';
    }
  }

  static String describeDatabaseError(Object error) {
    final text = error.toString();
    if (text.contains('permission-denied') ||
        text.contains('Permission denied') ||
        text.contains('PERMISSION_DENIED')) {
      return 'Permission denied by database rules. Publish the rules from '
          'database.rules.json and enable Anonymous sign-in.';
    }
    if (error is CloudException) return error.message;
    return text;
  }

  /// Mirrors activity to devices/{uid}. Only runs after sign-in succeeded,
  /// never blocks playback, and never uploads notification titles.
  Future<void> logActivity(String label, int total) async {
    final id = uid;
    if (id == null) return;
    try {
      final root = database.ref('devices/$id');
      await root.child('history').push().set({
        'activity': label.length > 120 ? label.substring(0, 120) : label,
        'timestamp': ServerValue.timestamp,
      });
      await root.child('stats').update({
        'total_plays': total,
        'updated': ServerValue.timestamp,
      });
    } catch (e) {
      debugPrint('Cloud history unavailable: $e');
    }
  }

  Future<void> syncLearning(Map<String, Object?> summary) async {
    final id = uid;
    if (id == null) return;
    try {
      await database.ref('devices/$id/learning').set({
        ...summary,
        'updated': ServerValue.timestamp,
      });
    } catch (e) {
      debugPrint('Cloud learning sync unavailable: $e');
    }
  }

  Future<int?> cloudTotalPlays() async {
    final id = uid;
    if (id == null) return null;
    final result = await database
        .ref('devices/$id/stats/total_plays')
        .get()
        .timeout(const Duration(seconds: 6));
    final value = result.value;
    return value is num ? value.toInt() : null;
  }
}
