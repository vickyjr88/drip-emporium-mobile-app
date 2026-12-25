import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/analytics_config.dart';
import '../config/api_config.dart';
import '../models/cart_line.dart';
import '../models/product.dart';

const _cidKey = 'de_ga_cid';
const _sidKey = 'de_ga_sid';
const _sctKey = 'de_ga_sct';
const _lastKey = 'de_ga_last';

const _sessionTimeout = Duration(minutes: 30);
const _currency = 'KES';

/// Persists the anonymous client id and the current GA session.
///
/// Implementations must not throw across the boundary the service cares
/// about: a storage failure is caught by [AnalyticsService] and the hit is
/// skipped rather than shown to the shopper.
abstract class AnalyticsStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
}

class SharedPreferencesAnalyticsStore implements AnalyticsStore {
  @override
  Future<String?> getString(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(key);
  }

  @override
  Future<void> setString(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }
}

/// One product row on a GA4 ecommerce hit.
class AnalyticsItem {
  const AnalyticsItem({
    required this.id,
    required this.name,
    required this.price,
    required this.quantity,
    this.brand,
    this.category,
    this.variant,
  });

  final String id;
  final String name;
  final num price;
  final int quantity;
  final String? brand;
  final String? category;
  final String? variant;

  factory AnalyticsItem.fromLine(CartLine line, {int? quantity}) {
    return AnalyticsItem(
      id: line.sku.isNotEmpty ? line.sku : line.variantId,
      name: line.name,
      price: line.priceKes,
      quantity: quantity ?? line.quantity,
      variant: line.size.isEmpty ? null : line.size,
    );
  }
}

typedef AnalyticsTransport = Future<void> Function(Uri uri, String userAgent);

typedef FirebaseEventLogger =
    Future<void> Function({
      required String name,
      required String screen,
      num? value,
      required List<AnalyticsItem> items,
      required Map<String, String> strings,
    });

/// Sends shop events to GA4 measurement id [AnalyticsConfig.measurementId]
/// and, when [firebaseLogger] is set, to Firebase Analytics as well.
///
/// The downloaded Firebase config does not have Google Analytics enabled, so
/// the measurement-id hit is what currently lands in `G-0K7239BRD6`. Every
/// event carries `app_channel=mobile`.
///
/// Every call is fire-and-forget. A failed or slow analytics request must
/// never block or break a sale.
class AnalyticsService {
  AnalyticsService({
    String? measurementId,
    AnalyticsStore? store,
    AnalyticsTransport? transport,
    http.Client? client,
    FirebaseEventLogger? firebaseLogger,
  }) : measurementId = measurementId ?? AnalyticsConfig.measurementId,
       _store = store ?? SharedPreferencesAnalyticsStore(),
       _transport = transport,
       _client = client,
       _firebaseLogger = firebaseLogger;

  final FirebaseEventLogger? _firebaseLogger;

  final String measurementId;
  final AnalyticsStore _store;
  final AnalyticsTransport? _transport;
  http.Client? _client;

  Future<void> _queue = Future<void>.value();

  bool _loaded = false;
  String? _cid;
  String? _sid;
  int _sessionCount = 0;
  int _lastActivityMs = 0;
  bool _firstVisit = false;
  bool _sessionStart = false;
  bool _sessionEngaged = false;
  int _engagementMs = 0;
  int _hitIndex = 0;
  String _location = '${ApiConfig.storefrontOrigin}/app';
  String _title = 'Drip Emporium';
  final int _pageId = Random().nextInt(1 << 30);

  bool get _enabled => measurementId.isNotEmpty && measurementId != 'disabled';

  /// Completes when every hit queued so far has finished sending.
  Future<void> get pending => _queue;

  void screen(String title, {String? location}) {
    _title = _clip(title, 100);
    if (location != null && location.isNotEmpty) _location = location;
    _enqueue('page_view');
  }

  void search(String term) {
    final clipped = _clip(term.trim(), 100);
    if (clipped.isEmpty) return;
    _enqueue('search', strings: {'search_term': clipped});
  }

  void login() =>
      _enqueue('login', strings: {'method': 'email'}, engaged: true);

  void signUp() =>
      _enqueue('sign_up', strings: {'method': 'email'}, engaged: true);

  void whatsappClick(String source) {
    _enqueue(
      'whatsapp_click',
      strings: {'source': _clip(source, 40)},
      engaged: true,
    );
  }

  void addToWishlist({required String id, String? name}) {
    _enqueue(
      'add_to_wishlist',
      value: null,
      items: [
        AnalyticsItem(
          id: id,
          name: name == null || name.isEmpty ? id : name,
          price: 0,
          quantity: 1,
        ),
      ],
      engaged: true,
    );
  }

  void viewItem(Product product, {ProductVariant? variant}) {
    final price = variant?.priceKes ?? product.priceFrom;
    final id = (variant != null && variant.sku.isNotEmpty)
        ? variant.sku
        : product.id;
    _enqueue(
      'view_item',
      value: price,
      items: [
        AnalyticsItem(
          id: id,
          name: product.name,
          price: price,
          quantity: 1,
          brand: product.brand,
          category: product.category?.name,
          variant: variant?.displayLabel,
        ),
      ],
    );
  }

  void addToCart(CartLine line, {int quantity = 1}) {
    final item = AnalyticsItem.fromLine(line, quantity: quantity);
    _enqueue(
      'add_to_cart',
      value: item.price * item.quantity,
      items: [item],
      engaged: true,
    );
  }

  void removeFromCart(CartLine line, {int quantity = 1}) {
    final item = AnalyticsItem.fromLine(line, quantity: quantity);
    _enqueue(
      'remove_from_cart',
      value: item.price * item.quantity,
      items: [item],
    );
  }

  void beginCheckout(List<CartLine> lines) {
    if (lines.isEmpty) return;
    final items = lines.map(AnalyticsItem.fromLine).toList();
    final value = lines.fold<num>(0, (sum, line) => sum + line.lineTotal);
    _enqueue('begin_checkout', value: value, items: items, engaged: true);
  }

  void purchase({
    required String transactionId,
    required num value,
    required List<CartLine> lines,
  }) {
    if (transactionId.isEmpty) return;
    _enqueue(
      'purchase',
      value: value,
      items: lines.map(AnalyticsItem.fromLine).toList(),
      strings: {'transaction_id': _clip(transactionId, 100)},
      engaged: true,
    );
  }

  void _enqueue(
    String name, {
    num? value,
    List<AnalyticsItem> items = const [],
    Map<String, String> strings = const {},
    bool engaged = false,
  }) {
    if (_firebaseLogger == null && !_enabled) return;
    final location = _location;
    final title = _title;
    _queue = _queue
        .then((_) async {
          final logger = _firebaseLogger;
          if (logger != null) {
            try {
              await logger(
                name: name,
                screen: title,
                value: value,
                items: items,
                strings: strings,
              );
            } catch (_) {}
          }
          if (!_enabled) return;
          await _send(
            name,
            location: location,
            title: title,
            value: value,
            items: items,
            strings: strings,
            engaged: engaged,
          );
        })
        .catchError((_) {});
  }

  Future<void> _send(
    String name, {
    required String location,
    required String title,
    num? value,
    List<AnalyticsItem> items = const [],
    Map<String, String> strings = const {},
    bool engaged = false,
  }) async {
    await _ensureLoaded();
    final now = DateTime.now().millisecondsSinceEpoch;
    final timedOut =
        _sid == null || now - _lastActivityMs > _sessionTimeout.inMilliseconds;
    if (timedOut) {
      _sid = '${now ~/ 1000}';
      _sessionCount += 1;
      _sessionStart = true;
      _sessionEngaged = false;
      _engagementMs = 0;
      _hitIndex = 0;
    }
    final elapsed = timedOut ? 1 : max(1, now - _lastActivityMs);
    _engagementMs += elapsed;
    if (engaged || _engagementMs >= 10000) _sessionEngaged = true;
    _lastActivityMs = now;
    _hitIndex += 1;

    final cid = _cid;
    final sid = _sid;
    if (cid == null || sid == null) return;

    final params = <String, String>{
      'v': '2',
      'tid': measurementId,
      'cid': cid,
      '_p': '$_pageId',
      '_s': '$_hitIndex',
      'sid': sid,
      'sct': '$_sessionCount',
      'seg': _sessionEngaged ? '1' : '0',
      'ul': _language(),
      'en': name,
      '_et': '$elapsed',
      'dl': location,
      'dt': title,
      'ep.app_channel': 'mobile',
    };
    if (_sessionStart) params['_ss'] = '1';
    if (_firstVisit) params['_fv'] = '1';
    if (kDebugMode) params['ep.debug_mode'] = '1';
    if (value != null || items.isNotEmpty) params['cu'] = _currency;
    if (value != null) params['epn.value'] = _num(value);
    for (final entry in strings.entries) {
      params['ep.${entry.key}'] = _clip(entry.value, 100);
    }
    for (var i = 0; i < items.length && i < 200; i++) {
      params['pr${i + 1}'] = _encodeItem(items[i]);
    }

    _sessionStart = false;
    _firstVisit = false;

    await _store.setString(_cidKey, cid);
    await _store.setString(_sidKey, sid);
    await _store.setString(_sctKey, '$_sessionCount');
    await _store.setString(_lastKey, '$now');

    final uri = Uri.https('www.google-analytics.com', '/g/collect', params);
    final transport = _transport;
    if (transport != null) {
      await transport(uri, _userAgent);
    } else {
      _client ??= http.Client();
      await _client!.post(uri, headers: {'User-Agent': _userAgent});
    }
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _cid = await _store.getString(_cidKey);
    if (_cid == null || _cid!.isEmpty) {
      _cid = _newClientId();
      _firstVisit = true;
    }
    _sessionCount = int.tryParse(await _store.getString(_sctKey) ?? '') ?? 0;
    _sid = await _store.getString(_sidKey);
    _lastActivityMs = int.tryParse(await _store.getString(_lastKey) ?? '') ?? 0;
    _loaded = true;
  }

  String _newClientId() {
    final random = Random().nextInt(1 << 31);
    final seconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return '$random.$seconds';
  }

  String _language() {
    try {
      return WidgetsBinding.instance.platformDispatcher.locale
          .toLanguageTag()
          .toLowerCase();
    } catch (_) {
      return 'en';
    }
  }

  /// GA4's collection endpoint discards hits whose user agent is not a
  /// browser. The agent says "mobile browser" so the hit is accepted; the
  /// event parameter `app_channel=mobile` is what identifies the app.
  String get _userAgent {
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        return 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';
      default:
        return 'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';
    }
  }
}

String _encodeItem(AnalyticsItem item) {
  final parts = <String>[
    'id${_itemField(item.id)}',
    'nm${_itemField(item.name)}',
    if (item.brand != null && item.brand!.trim().isNotEmpty)
      'br${_itemField(item.brand!)}',
    if (item.category != null && item.category!.trim().isNotEmpty)
      'ca${_itemField(item.category!)}',
    if (item.variant != null && item.variant!.trim().isNotEmpty)
      'va${_itemField(item.variant!)}',
    if (item.price != 0) 'pr${_num(item.price)}',
    'qt${item.quantity}',
  ];
  return parts.join('~');
}

String _itemField(String value) {
  final cleaned = value
      .replaceAll('~', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return _clip(cleaned, 100);
}

String _num(num value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toString();
}

String _clip(String value, int max) =>
    value.length <= max ? value : value.substring(0, max);
