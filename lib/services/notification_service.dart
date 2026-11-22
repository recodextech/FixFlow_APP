import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../screens/subscription_screen.dart';
import '../widgets/app_toast.dart';
import 'api_service.dart';
import 'preferences_service.dart';
import 'subscription_store.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
}

class NotificationService {
  NotificationService._();

  static final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  static RemoteMessage? _pendingMessage;
  static String? _token;
  static final StreamController<RemoteMessage> _messageController =
      StreamController<RemoteMessage>.broadcast();

  /// Messages received while the app is running (foreground or opened from a
  /// notification), so open screens can refetch the data they describe.
  static Stream<RemoteMessage> get messages => _messageController.stream;

  static Future<void> initialize() async {
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    await _messaging.requestPermission(alert: true, badge: true, sound: true);

    try {
      _token = await _messaging.getToken();
      debugPrint('Firebase Messaging token: $_token');
    } catch (error) {
      debugPrint('Unable to get Firebase Messaging token: $error');
    }
    _messaging.onTokenRefresh.listen((refreshedToken) {
      debugPrint('Firebase Messaging token refreshed: $refreshedToken');
      _token = refreshedToken;
      registerDeviceForActiveAccount();
    });

    // Render foreground notifications in the app instead of showing a second
    // native notification banner on iOS.
    await _messaging.setForegroundNotificationPresentationOptions(
      alert: false,
      badge: false,
      sound: false,
    );

    FirebaseMessaging.onMessage.listen((message) {
      _messageController.add(message);
      _refreshSubscriptionIfNeeded(message);
      _showForegroundMessage(message);
    });
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _messageController.add(message);
      _refreshSubscriptionIfNeeded(message);
      _handleOpenedMessage(message);
    });
    _pendingMessage = await _messaging.getInitialMessage();
  }

  /// Push `type`s sent by payment-engine all start with this prefix:
  /// subscription_activated, _renewed, _payment_due, _payment_received,
  /// _expired, _addon_purchased, _quota_low, _quota_exhausted.
  static const String _subscriptionTypePrefix = 'subscription_';
  static const String _subscriptionScreen = 'subscription';

  static bool _isSubscriptionMessage(RemoteMessage message) =>
      (message.data['type']?.toString() ?? '').startsWith(
        _subscriptionTypePrefix,
      );

  static void _refreshSubscriptionIfNeeded(RemoteMessage message) {
    if (!_isSubscriptionMessage(message)) return;
    SubscriptionStore.instance.refresh();
  }

  static Future<void> registerDeviceForActiveAccount() async {
    final accountId = PreferencesService().getAccountId();
    if (accountId == null || accountId.isEmpty) return;

    final platform = switch (defaultTargetPlatform) {
      TargetPlatform.android => 'ANDROID',
      TargetPlatform.iOS => 'IOS',
      _ => null,
    };
    if (platform == null) return;

    try {
      final token = _token ?? await _messaging.getToken();
      if (token == null || token.isEmpty) return;
      _token = token;

      final deviceId = await PreferencesService().getOrCreateDeviceId();
      final packageInfo = await PackageInfo.fromPlatform();
      await ApiService().registerDeviceToken(
        accountId: accountId,
        token: token,
        platform: platform,
        deviceId: deviceId,
        appVersion: packageInfo.version,
      );
    } catch (error) {
      debugPrint('Unable to register device token: $error');
    }
  }

  static void showPendingMessage() {
    final message = _pendingMessage;
    _pendingMessage = null;
    if (message != null) {
      _handleOpenedMessage(message);
    }
  }

  static void _showForegroundMessage(RemoteMessage message) {
    final notification = message.notification;
    final title = notification?.title ?? message.data['title']?.toString();
    final body = notification?.body ?? message.data['body']?.toString();
    final text = [
      title,
      body,
    ].whereType<String>().where((value) => value.trim().isNotEmpty).join('\n');

    if (text.isEmpty) return;

    AppToast.info(text);
  }

  static void _handleOpenedMessage(RemoteMessage message) {
    if (message.data['screen']?.toString() == _subscriptionScreen) {
      unawaited(_openSubscriptionScreen());
      return;
    }
    // Other payloads can route to a job or process screen later. Keep the
    // notification visible until those routes are implemented.
    _showForegroundMessage(message);
  }

  /// Opens [SubscriptionScreen] once a contractor is signed in. On a cold
  /// start the session is still loading, so this waits for it briefly.
  static Future<void> _openSubscriptionScreen() async {
    const step = Duration(milliseconds: 500);
    const attempts = 30;
    for (var i = 0; i < attempts; i++) {
      final navigator = AppToast.navigatorKey.currentState;
      final contractorId = PreferencesService().getContractorId();
      if (navigator != null &&
          contractorId != null &&
          contractorId.isNotEmpty) {
        // Don't stack a second copy when one is already on top.
        var alreadyOpen = false;
        navigator.popUntil((route) {
          alreadyOpen = route.settings.name == SubscriptionScreen.routeName;
          return true;
        });
        if (alreadyOpen) {
          SubscriptionStore.instance.refresh(contractorId: contractorId);
          return;
        }
        await navigator.push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: SubscriptionScreen.routeName),
            builder: (_) => SubscriptionScreen(contractorId: contractorId),
          ),
        );
        return;
      }
      await Future<void>.delayed(step);
    }
  }
}
