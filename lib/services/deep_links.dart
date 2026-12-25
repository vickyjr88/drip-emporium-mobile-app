import 'package:flutter/foundation.dart';

/// Where a dripemporium.store link (an Android App Link, or a push's
/// `link`) leads inside the app.
///
/// The app claims only `/shop` pages as App Links (AndroidManifest.xml);
/// push links may point anywhere on the store. Anything the app has no
/// screen for opens the website in an in-app browser tab.
@immutable
sealed class AppLink {
  const AppLink();
}

/// `/shop/<slug>`: one product, by the same slug the store and the app's
/// catalog both use (both read /shop/products from the store backend).
class ProductLink extends AppLink {
  const ProductLink(this.slug);
  final String slug;
  @override
  bool operator ==(Object other) => other is ProductLink && other.slug == slug;
  @override
  int get hashCode => slug.hashCode;
  @override
  String toString() => 'ProductLink($slug)';
}

/// `/shop/category/<slug>`: the Home tab filtered to that category.
class CategoryLink extends AppLink {
  const CategoryLink(this.slug);
  final String slug;
  @override
  bool operator ==(Object other) => other is CategoryLink && other.slug == slug;
  @override
  int get hashCode => slug.hashCode;
  @override
  String toString() => 'CategoryLink($slug)';
}

/// `/shop/brand/<slug>`: the Home tab filtered to the brand whose name
/// slugifies to [slug], the way the store builds brand pages.
class BrandLink extends AppLink {
  const BrandLink(this.slug);
  final String slug;
  @override
  bool operator ==(Object other) => other is BrandLink && other.slug == slug;
  @override
  int get hashCode => slug.hashCode;
  @override
  String toString() => 'BrandLink($slug)';
}

/// `/shop`: the Home tab with no filter.
class ShopLink extends AppLink {
  const ShopLink();
  @override
  bool operator ==(Object other) => other is ShopLink;
  @override
  int get hashCode => 1;
  @override
  String toString() => 'ShopLink';
}

/// `/account` (order update pushes): the customer's orders.
class OrdersLink extends AppLink {
  const OrdersLink();
  @override
  bool operator ==(Object other) => other is OrdersLink;
  @override
  int get hashCode => 2;
  @override
  String toString() => 'OrdersLink';
}

/// A store page the app has no screen for: opened in an in-app browser tab.
/// A Custom Tab does not hand an App Link back to the app, so `/shop`
/// pages opened this way (collections) do not loop.
class WebLink extends AppLink {
  const WebLink(this.uri);
  final Uri uri;
  @override
  bool operator ==(Object other) => other is WebLink && other.uri == uri;
  @override
  int get hashCode => uri.hashCode;
  @override
  String toString() => 'WebLink($uri)';
}

const _storeHosts = {'dripemporium.store', 'www.dripemporium.store'};

/// Maps a link to where it leads, or null for nothing to do: empty, not a
/// web link, or the `dripemporium://` Paystack scheme (checkout completion
/// is caught inside the payment WebView, so those links need no handling).
AppLink? parseAppLink(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final uri = Uri.tryParse(raw.trim());
  if (uri == null) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  if (!_storeHosts.contains(uri.host.toLowerCase())) {
    return uri.host.isEmpty ? null : WebLink(uri);
  }
  final parts = uri.pathSegments.where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return const ShopLink();
  if (parts.first == 'account' &&
      (parts.length == 1 || (parts.length == 2 && parts[1] == 'orders'))) {
    return const OrdersLink();
  }
  if (parts.first != 'shop') return WebLink(uri);
  if (parts.length == 1) return const ShopLink();
  if (parts.length == 2) {
    // /shop/category etc. with no slug: the store redirects these to /shop.
    if (const {'category', 'brand', 'collection'}.contains(parts[1])) {
      return const ShopLink();
    }
    return ProductLink(parts[1]);
  }
  if (parts.length == 3) {
    switch (parts[1]) {
      case 'category':
        return CategoryLink(parts[2]);
      case 'brand':
        return BrandLink(parts[2]);
    }
  }
  // Collections (a model line such as Air Force 1, matched by name on the
  // store) and anything deeper: the website.
  return WebLink(uri);
}

/// The store's slug for a brand name (web/app/lib/collections.ts slugify).
String slugify(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');
