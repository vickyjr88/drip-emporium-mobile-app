import 'package:drip_emporium/services/deep_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseAppLink', () {
    test('product, category and brand pages open in the app, on both hosts', () {
      expect(parseAppLink('https://dripemporium.store/shop/nike-dunk-low-panda'),
          const ProductLink('nike-dunk-low-panda'));
      expect(parseAppLink('https://www.dripemporium.store/shop/nike-dunk-low-panda/'),
          const ProductLink('nike-dunk-low-panda'));
      expect(parseAppLink('https://dripemporium.store/shop/category/sneakers'),
          const CategoryLink('sneakers'));
      expect(parseAppLink('https://dripemporium.store/shop/brand/new-balance?utm_source=push'),
          const BrandLink('new-balance'));
      expect(parseAppLink('https://dripemporium.store/shop'), const ShopLink());
      expect(parseAppLink('https://dripemporium.store/'), const ShopLink());
      expect(parseAppLink('https://dripemporium.store/shop/brand'), const ShopLink());
    });

    test('collections and other store pages open the website in the app', () {
      final collection = Uri.parse('https://dripemporium.store/shop/collection/air-force-1');
      expect(parseAppLink(collection.toString()), WebLink(collection));
      final blog = Uri.parse('https://dripemporium.store/blog/how-to-clean-white-sneakers');
      expect(parseAppLink(blog.toString()), WebLink(blog));
      final watches = Uri.parse('https://dripemporium.store/watches/rolex-datejust');
      expect(parseAppLink(watches.toString()), WebLink(watches));
    });

    test('order update links open My Orders', () {
      expect(parseAppLink('https://dripemporium.store/account'), const OrdersLink());
      expect(parseAppLink('https://dripemporium.store/account/orders'), const OrdersLink());
      final share = Uri.parse('https://dripemporium.store/account/share');
      expect(parseAppLink(share.toString()), WebLink(share));
    });

    test('the Paystack scheme, empty and junk links do nothing', () {
      expect(parseAppLink('dripemporium://payment-callback?reference=abc'), isNull);
      expect(parseAppLink(''), isNull);
      expect(parseAppLink(null), isNull);
      expect(parseAppLink('mailto:hello@dripemporium.store'), isNull);
    });

    test('other sites open in the browser tab, not as app screens', () {
      final other = Uri.parse('https://wa.me/254113206481');
      expect(parseAppLink(other.toString()), WebLink(other));
    });
  });

  test('slugify matches the store brand slugs', () {
    expect(slugify('New Balance'), 'new-balance');
    expect(slugify('Off-White™'), 'off-white');
    expect(slugify('  Nike  '), 'nike');
    expect(slugify('A Bathing Ape (BAPE)'), 'a-bathing-ape-bape');
  });
}
