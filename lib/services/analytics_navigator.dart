import 'package:flutter/material.dart';

import '../config/api_config.dart';
import 'analytics_service.dart';

/// Named routes the analytics observer knows how to title.
MaterialPageRoute<T> appRoute<T>(String path, WidgetBuilder builder) {
  return MaterialPageRoute<T>(
    settings: RouteSettings(name: path),
    builder: builder,
  );
}

/// Logs a page view for every named route. The bottom-nav tabs are not
/// routes, so that screen logs them itself.
class AnalyticsNavigatorObserver extends NavigatorObserver {
  AnalyticsNavigatorObserver(this._analytics);

  final AnalyticsService _analytics;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _log(route.settings.name);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _log(newRoute?.settings.name);
  }

  void _log(String? path) {
    if (path == null || path.isEmpty || path == '/') return;
    _analytics.screen(
      _titleFor(path),
      location: '${ApiConfig.storefrontOrigin}$path',
    );
  }

  String _titleFor(String path) {
    if (path.startsWith('/app/product/')) return 'Product';
    switch (path) {
      case '/app/cart':
        return 'Cart';
      case '/app/checkout':
        return 'Checkout';
      case '/app/payment':
        return 'Payment';
      case '/app/login':
        return 'Login';
      case '/app/signup':
        return 'Sign up';
      case '/app/forgot-password':
        return 'Forgot password';
      case '/app/orders':
        return 'Orders';
      case '/app/favorites':
        return 'Favorites';
      case '/app/settings':
        return 'Settings';
      default:
        return 'Drip Emporium';
    }
  }
}
