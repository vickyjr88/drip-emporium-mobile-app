import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/customer_auth_provider.dart';
import '../providers/products_provider.dart';
import '../screens/orders_screen.dart';
import '../screens/product_details_screen.dart';
import 'analytics_navigator.dart';
import 'deep_links.dart';
import 'shop_repository.dart';

/// The bottom-bar tabs, in BottomNavBarScreen's order.
enum AppTab { home, cart, favorites, account }

/// Opens App Links and push links inside the app. Built once in main.dart
/// and given the app's navigator; links that arrive before the first frame
/// (a cold start from a notification or a link) wait until it is ready.
class LinkRouter {
  LinkRouter({
    required this.shop,
    required this.products,
    required this.customerAuth,
  });

  final ShopRepository shop;
  final ProductsProvider products;
  final CustomerAuthProvider customerAuth;

  final navigatorKey = GlobalKey<NavigatorState>();

  final _tabs = StreamController<AppTab>.broadcast();

  /// BottomNavBarScreen listens to this to switch tabs.
  Stream<AppTab> get tabRequests => _tabs.stream;

  void _selectTab(AppTab tab) => _tabs.add(tab);

  String? _pending;
  bool _ready = false;

  /// Called after the first frame, once the navigator exists.
  void markReady() {
    _ready = true;
    final pending = _pending;
    _pending = null;
    if (pending != null) unawaited(open(pending));
  }

  Future<void> open(String? raw) async {
    final link = parseAppLink(raw);
    if (link == null) return;
    final navigator = navigatorKey.currentState;
    if (!_ready || navigator == null) {
      _pending = raw;
      return;
    }
    // Start from the tabs, so Back from a linked screen lands somewhere
    // sensible rather than on whatever was open before.
    navigator.popUntil((route) => route.isFirst);
    switch (link) {
      case ProductLink(:final slug):
        _selectTab(AppTab.home);
        final product = await shop.fetchProduct(slug);
        if (product == null) {
          // Sold out, renamed or a watch: let the website decide.
          await _openWeb(Uri.parse('https://dripemporium.store/shop/$slug'));
          return;
        }
        await navigator.push(
          appRoute('/shop/$slug', (_) => ProductDetailsScreen(product: product)),
        );
      case CategoryLink(:final slug):
        _selectTab(AppTab.home);
        products.setCategory(slug);
      case BrandLink(:final slug):
        _selectTab(AppTab.home);
        await products.setBrandBySlug(slug);
      case ShopLink():
        _selectTab(AppTab.home);
        products.setCategory(null);
      case OrdersLink():
        if (customerAuth.isSignedIn) {
          await navigator.push(appRoute('/app/orders', (_) => const OrdersScreen()));
        } else {
          _selectTab(AppTab.account);
        }
      case WebLink(:final uri):
        await _openWeb(uri);
    }
  }

  Future<void> _openWeb(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    } catch (error) {
      debugPrint('link: could not open $uri ($error)');
    }
  }
}
