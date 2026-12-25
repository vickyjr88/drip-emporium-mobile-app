import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../providers/customer_auth_provider.dart';
import 'api_client.dart';

/// Matches the backend's FcmService channel and the manifest's default.
const pushChannelId = 'drip_emporium_default';
const pushTopicAll = 'all';

const _channel = AndroidNotificationChannel(
  pushChannelId,
  'Drip Emporium',
  description: 'New arrivals, offers and updates on your orders.',
  importance: Importance.high,
);

final _local = FlutterLocalNotificationsPlugin();

/// Pushes with a notification block are shown by Android itself while the
/// app is in the background. This shows data-only ones.
@pragma('vm:entry-point')
Future<void> showBackgroundPush(RemoteMessage message) async {
  if (message.notification != null) return;
  final title = message.data['title']?.toString();
  if (title == null || title.isEmpty) return;
  await _initLocal(null);
  await _showLocal(
    title: title,
    body: message.data['body']?.toString(),
    link: message.data['link']?.toString(),
  );
}

Future<void> _initLocal(void Function(String? link)? onTap) async {
  await _local.initialize(
    settings: const InitializationSettings(
      android: AndroidInitializationSettings('ic_stat_drip'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
    ),
    onDidReceiveNotificationResponse:
        onTap == null ? null : (response) => onTap(response.payload),
  );
  await _local
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannel(_channel);
}

Future<void> _showLocal({String? title, String? body, String? link}) =>
    _local.show(
      id: DateTime.now().millisecondsSinceEpoch.remainder(1 << 31),
      title: title,
      body: body,
      payload: link,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          importance: Importance.high,
          priority: Priority.high,
          color: const Color(0xFF111111),
          styleInformation: BigTextStyleInformation(body ?? ''),
        ),
        iOS: const DarwinNotificationDetails(),
      ),
    );

/// Firebase Cloud Messaging for the shop: asks permission (Android 13+),
/// shows pushes while the app is open, opens a push's link on tap, joins
/// the "all" topic, and registers the token with the store backend.
///
/// Registration carries the signed-in customer's session (Bearer), which
/// is how the backend links the phone to that customer for order updates;
/// it is sent again on sign-in and sign-out. Failures are logged and
/// retried on the next start, sign-in or token change; they never stop the
/// shop from opening.
class PushService {
  PushService({
    required this.api,
    required this.customerAuth,
    required this.onOpenLink,
  });

  final ApiClient api;
  final CustomerAuthProvider customerAuth;
  final Future<void> Function(String? link) onOpenLink;

  final _messaging = FirebaseMessaging.instance;
  String? token;
  String appVersion = '';
  String? _registeredFor;

  Future<void> init() async {
    try {
      appVersion = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}
    await _initLocal(onOpenLink);

    // Android 13+ shows the POST_NOTIFICATIONS prompt; older versions allow
    // notifications without asking. On iOS this is the system prompt.
    await _local
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.requestNotificationsPermission();
    await _messaging.requestPermission(alert: true, badge: true, sound: true);
    await _messaging.setForegroundNotificationPresentationOptions(
      alert: false, // shown by _showLocal instead, so it is not doubled
      badge: true,
      sound: true,
    );

    FirebaseMessaging.onMessage.listen((message) {
      final n = message.notification;
      final title = n?.title ?? message.data['title']?.toString();
      final body = n?.body ?? message.data['body']?.toString();
      if (title == null && body == null) return;
      unawaited(
        _showLocal(
          title: title,
          body: body,
          link: message.data['link']?.toString(),
        ),
      );
    });
    FirebaseMessaging.onMessageOpenedApp.listen(
      (message) => onOpenLink(message.data['link']?.toString()),
    );
    final initial = await _messaging.getInitialMessage();
    if (initial != null) unawaited(onOpenLink(initial.data['link']?.toString()));
    final launch = await _local.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      unawaited(onOpenLink(launch!.notificationResponse?.payload));
    }

    // The backend sends with firebase-admin to classic registration tokens,
    // so this keeps the token API rather than installation-ID registration.
    // ignore: deprecated_member_use
    _messaging.onTokenRefresh.listen((fresh) {
      token = fresh;
      _registeredFor = null;
      unawaited(registerDevice());
    });
    try {
      // ignore: deprecated_member_use
      token = await _messaging.getToken();
      debugPrint('push: FCM token ${token == null ? 'missing' : 'received'}');
    } catch (error) {
      debugPrint('push: no token yet ($error)');
    }
    try {
      await _messaging.subscribeToTopic(pushTopicAll);
    } catch (error) {
      debugPrint('push: topic subscription failed ($error)');
    }

    // Sign-in and sign-out change who the phone belongs to.
    customerAuth.addListener(() {
      if (customerAuth.ready) unawaited(registerDevice());
    });
    if (customerAuth.ready) await registerDevice();
  }

  /// Sends the token (and, through ApiClient, the customer's session) to
  /// POST /push/devices. Skipped when nothing changed since the last
  /// successful registration.
  Future<void> registerDevice() async {
    final current = token;
    if (current == null || current.isEmpty) return;
    final key = '$current|${customerAuth.token ?? ''}';
    if (_registeredFor == key) return;
    try {
      await api
          .post('/push/devices', body: {
            'token': current,
            'platform': defaultTargetPlatform == TargetPlatform.iOS
                ? 'IOS'
                : 'ANDROID',
            'appVersion': appVersion,
            if (customerAuth.customer?.email != null)
              'email': customerAuth.customer!.email,
          })
          .timeout(const Duration(seconds: 15));
      _registeredFor = key;
      debugPrint('push: device registered (${customerAuth.isSignedIn ? 'signed in' : 'guest'})');
    } catch (error) {
      debugPrint('push: device registration failed ($error)');
    }
  }
}
