import 'package:flutter/material.dart';

import '../screens/login_screen.dart';
import '../widgets/app_toast.dart';
import 'auth_service.dart';
import 'preferences_service.dart';

/// Ends the session and returns to the login screen, clearing the whole
/// navigation stack so nothing behind it stays reachable.
///
/// Use when the app can't confirm which accounts the user owns (for example
/// `GET /user/accounts` failed): without that the user must not be let in.
Future<void> signOutToLogin({String? message}) async {
  await AuthService().logout();
  await PreferencesService().clearAll();

  AppToast.navigatorKey.currentState?.pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const LoginScreen()),
    (_) => false,
  );
  if (message != null) AppToast.error(message);
}
