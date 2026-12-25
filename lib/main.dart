import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:drip_emporium/providers/products_provider.dart';
import 'package:drip_emporium/providers/cart_provider.dart';
import 'package:drip_emporium/providers/favorites_provider.dart';
import 'dart:async';
import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:drip_emporium/screens/bottom_nav_bar_screen.dart';
import 'package:drip_emporium/config/api_config.dart';
import 'package:drip_emporium/services/api_client.dart';
import 'package:drip_emporium/services/customer_api.dart';
import 'package:drip_emporium/services/shop_repository.dart';
import 'package:drip_emporium/services/checkout_repository.dart';
import 'package:drip_emporium/services/favorites_repository.dart';
import 'package:drip_emporium/services/cart_lead_service.dart';
import 'package:drip_emporium/services/analytics_service.dart';
import 'package:drip_emporium/services/analytics_navigator.dart';
import 'package:drip_emporium/services/firebase_bootstrap.dart';
import 'package:drip_emporium/services/link_router.dart';
import 'package:drip_emporium/services/push_service.dart';
import 'package:drip_emporium/providers/customer_auth_provider.dart';
import 'package:drip_emporium/theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final firebase = await startFirebase();

  // CustomerAuthProvider is constructed first so its tokenSupplier can be
  // wired into the ApiClient every later repository will share.
  late final CustomerAuthProvider customerAuth;
  final apiClient = ApiClient(
    baseUrl: ApiConfig.baseUrl,
    tokenSupplier: () => customerAuth.tokenSupplier(),
  );
  final customerApi = CustomerApi(apiClient);
  customerAuth = CustomerAuthProvider(customerApi);
  final shopRepository = ShopRepository(apiClient);
  final checkoutRepository = CheckoutRepository(apiClient);
  final favoritesRepository = FavoritesRepository(apiClient);
  final cartLeadService = CartLeadService(apiClient);
  final analytics = AnalyticsService(
    firebaseLogger: firebase.ready ? logFirebaseEvent : null,
  );
  final productsProvider = ProductsProvider(shopRepository, analytics: analytics);
  final linkRouter = LinkRouter(
    shop: shopRepository,
    products: productsProvider,
    customerAuth: customerAuth,
  );
  final push = firebase.ready
      ? PushService(
          api: apiClient,
          customerAuth: customerAuth,
          onOpenLink: linkRouter.open,
        )
      : null;

  runApp(
    MultiProvider(
      // Use MultiProvider for multiple providers
      providers: [
        Provider.value(value: analytics),
        Provider.value(value: linkRouter),
        ChangeNotifierProvider.value(value: productsProvider),
        ChangeNotifierProvider(
          create: (context) => CartProvider(),
        ), // New provider
        ChangeNotifierProvider(
          create: (context) =>
              FavoritesProvider(favoritesRepository, customerAuth),
        ),
        ChangeNotifierProvider.value(value: customerAuth),
        Provider.value(value: shopRepository),
        Provider.value(value: checkoutRepository),
        Provider.value(value: favoritesRepository),
        Provider.value(value: cartLeadService),
        Provider.value(value: customerApi),
      ],
      child: MyApp(analytics: analytics, linkRouter: linkRouter, push: push),
    ),
  );
}

class MyApp extends StatefulWidget {
  // Changed to StatefulWidget
  const MyApp({super.key, this.analytics, required this.linkRouter, this.push});

  final AnalyticsService? analytics;
  final LinkRouter linkRouter;
  final PushService? push;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  AnalyticsNavigatorObserver? _analyticsObserver;

  @override
  void initState() {
    super.initState();
    final analytics = widget.analytics;
    if (analytics != null) {
      _analyticsObserver = AnalyticsNavigatorObserver(analytics);
    }
    _initAppLinks();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.linkRouter.markReady();
      // After the first frame, so the permission prompt has a screen behind it.
      final push = widget.push;
      if (push != null) {
        push.init().catchError((Object error) => debugPrint('push: start failed ($error)'));
      }
    });
  }

  @override
  void dispose() {
    _linkSubscription?.cancel();
    super.dispose();
  }

  Future<void> _initAppLinks() async {
    _appLinks = AppLinks();

    // Get initial link if app was launched via a deep link
    try {
      final initialLink = await _appLinks.getInitialLink();
      if (initialLink != null) {
        _handleDeepLink(initialLink.toString());
      }
    } on PlatformException {
      debugPrint('Failed to get initial link.');
    }

    // Listen for incoming links while the app is running
    _linkSubscription = _appLinks.uriLinkStream.listen(
      (Uri uri) {
        _handleDeepLink(uri.toString());
      },
      onError: (err) {
        debugPrint('Error receiving deep link: $err');
      },
    );
  }

  /// Android App Links for dripemporium.store/shop pages (and www), plus
  /// the old `dripemporium://` scheme, which is kept registered but needs
  /// no handling: Paystack's checkout completion is caught inside the
  /// payment WebView (PaymentWebViewScreen). See deep_links.dart.
  void _handleDeepLink(String link) {
    unawaited(widget.linkRouter.open(link));
  }

  @override
  Widget build(BuildContext context) {
    final observer = _analyticsObserver;
    return MaterialApp(
      title: 'Drip Emporium',
      theme: AppTheme.light,
      themeMode: ThemeMode.light,
      navigatorKey: widget.linkRouter.navigatorKey,
      navigatorObservers: [if (observer != null) observer],
      home: const BottomNavBarScreen(),
    );
  }
}
