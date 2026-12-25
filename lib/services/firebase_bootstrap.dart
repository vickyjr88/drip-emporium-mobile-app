import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../firebase_options.dart';
import 'analytics_service.dart';

/// Handles a message while the app is in the background or terminated.
///
/// Must be a top-level function. The background isolate does not share the
/// running app's Firebase app, so this initializes Firebase again.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
}

/// In-app surface for a push that arrives while the shopper is in the app.
class PushMessaging {
  final messengerKey = GlobalKey<ScaffoldMessengerState>();
  String? token;

  void showForeground(RemoteMessage message) {
    final notification = message.notification;
    final text = [
      notification?.title,
      notification?.body,
    ].whereType<String>().where((part) => part.isNotEmpty).join('\n');
    if (text.isEmpty) return;
    messengerKey.currentState?.showSnackBar(SnackBar(content: Text(text)));
  }
}

class FirebaseStartup {
  const FirebaseStartup({required this.ready, this.messaging});

  final bool ready;
  final PushMessaging? messaging;
}

/// Starts Firebase, Crashlytics, and Cloud Messaging.
///
/// A failure here must not stop the shop from opening. Analytics events
/// still go to measurement id `G-0K7239BRD6` through [AnalyticsService].
Future<FirebaseStartup> startFirebase() async {
  if (kIsWeb ||
      (defaultTargetPlatform != TargetPlatform.android &&
          defaultTargetPlatform != TargetPlatform.iOS)) {
    return const FirebaseStartup(ready: false);
  }

  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
  } catch (error, stack) {
    debugPrint('Firebase did not start: $error\n$stack');
    return const FirebaseStartup(ready: false);
  }

  await _startCrashlytics();
  final messaging = await _startMessaging();
  await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(true);
  await FirebaseAnalytics.instance.setUserProperty(
    name: 'app_channel',
    value: 'mobile',
  );
  return FirebaseStartup(ready: true, messaging: messaging);
}

Future<void> _startCrashlytics() async {
  await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(
    !kDebugMode,
  );
  final previousFlutter = FlutterError.onError;
  FlutterError.onError = (details) {
    FirebaseCrashlytics.instance.recordFlutterFatalError(details);
    previousFlutter?.call(details);
  };
  final previousPlatform = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    FirebaseCrashlytics.instance.recordError(error, stack, fatal: true);
    return previousPlatform?.call(error, stack) ?? true;
  };
}

Future<PushMessaging> _startMessaging() async {
  final messaging = FirebaseMessaging.instance;
  final push = PushMessaging();
  FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  await messaging.setForegroundNotificationPresentationOptions(
    alert: true,
    badge: true,
    sound: true,
  );
  await messaging.requestPermission(alert: true, badge: true, sound: true);
  messaging.onRegistered.listen((id) => push.token = id);
  try {
    await messaging.register();
  } catch (error) {
    debugPrint('FCM registration was not issued: $error');
  }
  FirebaseMessaging.onMessage.listen(push.showForeground);
  return push;
}

/// Forwards a shop event into Firebase Analytics.
///
/// The same event is also sent to the GA4 web stream by [AnalyticsService].
/// Firebase Analytics only reaches a GA4 property after Google Analytics is
/// enabled on the Firebase project. These config files still have it off.
Future<void> logFirebaseEvent({
  required String name,
  required String screen,
  num? value,
  required List<AnalyticsItem> items,
  required Map<String, String> strings,
}) async {
  final analytics = FirebaseAnalytics.instance;
  final currency = value == null ? null : 'KES';
  final amount = value?.toDouble();
  final firebaseItems = items
      .map(
        (item) => AnalyticsEventItem(
          itemId: item.id,
          itemName: item.name,
          itemBrand: item.brand,
          itemCategory: item.category,
          itemVariant: item.variant,
          price: item.price,
          quantity: item.quantity,
        ),
      )
      .toList();
  const channel = <String, Object>{'app_channel': 'mobile'};

  switch (name) {
    case 'page_view':
      await analytics.logScreenView(screenName: screen, parameters: channel);
    case 'search':
      await analytics.logSearch(
        searchTerm: strings['search_term'] ?? '',
        parameters: channel,
      );
    case 'login':
      await analytics.logLogin(
        loginMethod: strings['method'],
        parameters: channel,
      );
    case 'sign_up':
      await analytics.logSignUp(
        signUpMethod: strings['method'] ?? 'email',
        parameters: channel,
      );
    case 'view_item':
      await analytics.logViewItem(
        currency: currency,
        value: amount,
        items: firebaseItems,
        parameters: channel,
      );
    case 'add_to_cart':
      await analytics.logAddToCart(
        currency: currency,
        value: amount,
        items: firebaseItems,
        parameters: channel,
      );
    case 'remove_from_cart':
      await analytics.logRemoveFromCart(
        currency: currency,
        value: amount,
        items: firebaseItems,
        parameters: channel,
      );
    case 'begin_checkout':
      await analytics.logBeginCheckout(
        currency: currency,
        value: amount,
        items: firebaseItems,
        parameters: channel,
      );
    case 'purchase':
      await analytics.logPurchase(
        currency: currency,
        value: amount,
        transactionId: strings['transaction_id'],
        items: firebaseItems,
        parameters: channel,
      );
    case 'add_to_wishlist':
      await analytics.logAddToWishlist(
        items: firebaseItems,
        parameters: channel,
      );
    default:
      await analytics.logEvent(
        name: name,
        parameters: {
          ...channel,
          ...strings,
          if (amount != null) 'value': amount,
        },
      );
  }
}
