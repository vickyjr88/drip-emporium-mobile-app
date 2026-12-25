import 'package:drip_emporium/models/cart_line.dart';
import 'package:drip_emporium/services/analytics_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore implements AnalyticsStore {
  final values = <String, String>{};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }
}

void main() {
  AnalyticsService serviceWith(
    List<Uri> hits, {
    String measurementId = 'G-0K7239BRD6',
  }) {
    return AnalyticsService(
      measurementId: measurementId,
      store: _MemoryStore(),
      transport: (uri, userAgent) async {
        expect(userAgent, contains('Mozilla'));
        hits.add(uri);
      },
    );
  }

  CartLine shoe() {
    return CartLine(
      variantId: 'variant-1',
      productSlug: 'air-max',
      name: 'Air~Max',
      size: 'EUR 42',
      sku: 'SKU-1',
      priceKes: 4500,
      imageUrl: null,
      quantity: 2,
    );
  }

  test('add_to_cart hit targets the measurement id and the line', () async {
    final hits = <Uri>[];
    final service = serviceWith(hits);

    service.addToCart(shoe(), quantity: 1);
    await service.pending;

    final params = hits.single.queryParameters;
    expect(params['tid'], 'G-0K7239BRD6');
    expect(params['en'], 'add_to_cart');
    expect(params['cu'], 'KES');
    expect(params['epn.value'], '4500');
    expect(params['ep.app_channel'], 'mobile');
    expect(params['_ss'], '1');
    expect(params['_fv'], '1');
    expect(params['ep.debug_mode'], '1');
    expect(params['pr1'], 'idSKU-1~nmAir Max~vaEUR 42~pr4500~qt1');
    expect(params.containsKey('ep.email'), isFalse);
  });

  test('a later hit stays in the same session', () async {
    final hits = <Uri>[];
    final service = serviceWith(hits);

    service.screen('Home', location: 'https://dripemporium.store/app/home');
    service.search('sneakers');
    await service.pending;

    expect(hits, hasLength(2));
    expect(hits[0].queryParameters['en'], 'page_view');
    expect(
      hits[0].queryParameters['dl'],
      'https://dripemporium.store/app/home',
    );
    expect(hits[0].queryParameters['dt'], 'Home');
    expect(hits[1].queryParameters['en'], 'search');
    expect(hits[1].queryParameters['ep.search_term'], 'sneakers');
    expect(
      hits[1].queryParameters['dl'],
      'https://dripemporium.store/app/home',
    );
    expect(hits[1].queryParameters.containsKey('_ss'), isFalse);
    expect(hits[1].queryParameters.containsKey('_fv'), isFalse);
    expect(hits[1].queryParameters['sid'], hits[0].queryParameters['sid']);
  });

  test('purchase carries the order number and every line', () async {
    final hits = <Uri>[];
    final service = serviceWith(hits);
    final second = CartLine(
      variantId: 'variant-2',
      productSlug: 'cap',
      name: 'Cap',
      size: '',
      sku: 'SKU-2',
      priceKes: 800,
      imageUrl: null,
      quantity: 1,
    );

    service.purchase(
      transactionId: 'DE-1001',
      value: 9800,
      lines: [shoe(), second],
    );
    await service.pending;

    final params = hits.single.queryParameters;
    expect(params['en'], 'purchase');
    expect(params['ep.transaction_id'], 'DE-1001');
    expect(params['epn.value'], '9800');
    expect(params['pr1'], contains('idSKU-1'));
    expect(params['pr1'], contains('qt2'));
    expect(params['pr2'], 'idSKU-2~nmCap~pr800~qt1');
    expect(params['seg'], '1');
  });

  test('disabled measurement id sends nothing', () async {
    final hits = <Uri>[];
    final service = serviceWith(hits, measurementId: 'disabled');

    service.screen('Home');
    service.addToCart(shoe());
    await service.pending;

    expect(hits, isEmpty);
  });
}
