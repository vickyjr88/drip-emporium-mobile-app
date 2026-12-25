import 'dart:async';
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/api_config.dart';
import '../providers/cart_provider.dart';
import '../services/analytics_service.dart';
import '../services/link_router.dart';
import '../theme/app_colors.dart';
import 'cart_screen.dart';
import 'favorites_screen.dart';
import 'home_screen.dart';
import 'profile_screen.dart';

class BottomNavBarScreen extends StatefulWidget {
  const BottomNavBarScreen({super.key});

  @override
  State<BottomNavBarScreen> createState() => _BottomNavBarScreenState();
}

class _BottomNavBarScreenState extends State<BottomNavBarScreen> {
  int _selectedIndex = 0;

  static const _pages = <Widget>[
    HomeScreen(),
    CartScreen(),
    FavoritesScreen(),
    ProfileScreen(),
  ];

  static const _tabScreens = <(String, String)>[
    ('Home', '/app/home'),
    ('Cart', '/app/cart'),
    ('Favorites', '/app/favorites'),
    ('Account', '/app/account'),
  ];

  StreamSubscription<AppTab>? _tabRequests;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _logTab(0));
    // A link or push can ask for a tab (a category opens Home, an order
    // update for a signed-out customer opens Account). Absent in tests
    // that build this screen on its own.
    try {
      _tabRequests = context.read<LinkRouter>().tabRequests.listen(
        (tab) { if (mounted) _onItemTapped(tab.index); },
      );
    } on ProviderNotFoundException {
      _tabRequests = null;
    }
  }

  @override
  void dispose() {
    _tabRequests?.cancel();
    super.dispose();
  }

  void _onItemTapped(int index) {
    if (index == _selectedIndex) return;
    setState(() => _selectedIndex = index);
    _logTab(index);
  }

  void _logTab(int index) {
    final tab = _tabScreens[index];
    context.read<AnalyticsService>().screen(
      tab.$1,
      location: '${ApiConfig.storefrontOrigin}${tab.$2}',
    );
  }

  Future<void> _launchWhatsApp() async {
    final whatsappUrl = 'https://wa.me/${ApiConfig.defaultWhatsAppNumber}';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Chat on WhatsApp'),
          content: Text.rich(
            TextSpan(
              text: 'Do you want to chat with ',
              children: [
                TextSpan(
                  text: 'Drip Emporium',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                TextSpan(text: ' on WhatsApp?'),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('CANCEL'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('CHAT'),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      if (mounted) context.read<AnalyticsService>().whatsappClick('float');
      if (await canLaunchUrl(Uri.parse(whatsappUrl))) {
        await launchUrl(Uri.parse(whatsappUrl));
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not launch WhatsApp. Please ensure it is installed.',
            ),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Hidden on the Cart tab (index 1) -- that screen already offers its own
    // "Buy via WhatsApp" action, and the FAB would otherwise sit on top of
    // its pinned bottom bar.
    final showFab = _selectedIndex != 1;

    return Scaffold(
      body: IndexedStack(index: _selectedIndex, children: _pages),
      floatingActionButton: showFab
          ? FloatingActionButton(
              onPressed: _launchWhatsApp,
              backgroundColor: AppColors.go,
              foregroundColor: Colors.white,
              child: const FaIcon(FontAwesomeIcons.whatsapp),
            )
          : null,
      bottomNavigationBar: BottomNavigationBar(
        items: [
          const BottomNavigationBarItem(
            icon: Icon(Icons.home_outlined),
            activeIcon: Icon(Icons.home),
            label: 'Home',
          ),
          BottomNavigationBarItem(
            icon: Consumer<CartProvider>(
              builder: (context, cart, child) => Badge.count(
                count: cart.count,
                isLabelVisible: cart.count > 0,
                child: const Icon(Icons.shopping_cart_outlined),
              ),
            ),
            activeIcon: Consumer<CartProvider>(
              builder: (context, cart, child) => Badge.count(
                count: cart.count,
                isLabelVisible: cart.count > 0,
                child: const Icon(Icons.shopping_cart),
              ),
            ),
            label: 'Cart',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.favorite_border),
            activeIcon: Icon(Icons.favorite),
            label: 'Favorites',
          ),
          const BottomNavigationBarItem(
            icon: Icon(Icons.person_outline),
            activeIcon: Icon(Icons.person),
            label: 'Account',
          ),
        ],
        currentIndex: _selectedIndex,
        onTap: _onItemTapped,
        type: BottomNavigationBarType.fixed,
      ),
    );
  }
}
