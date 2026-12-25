import 'dart:async';
import 'package:flutter/material.dart';
import '../models/product.dart';
import '../models/shop_category.dart';
import '../services/analytics_service.dart';
import '../services/shop_repository.dart';
import '../services/deep_links.dart';

/// The product grid's state, rewritten against the real API.
///
/// Filtering is server-side (`?category=`, `?search=`) -- there is no local
/// "stores" concept at all, which is the root-cause fix for the bug that
/// silently filtered the whole feed to zero: the old provider matched a
/// `stores` field the live feed no longer emits, against a hardcoded default
/// that was often not even a member of the set of values actually present.
/// The real API has no such field to filter on.
class ProductsProvider with ChangeNotifier {
  ProductsProvider(this._repository, {AnalyticsService? analytics})
    : _analytics = analytics;

  final ShopRepository _repository;
  final AnalyticsService? _analytics;

  List<Product> _products = [];
  List<ShopCategory> _categories = [];
  bool _isLoading = false;

  /// Distinguished from "no results for this filter" -- conflating the two
  /// is exactly how the original bug went unnoticed for so long. Null means
  /// the last fetch succeeded (whether or not it returned any products).
  String? _error;
  String? _selectedCategory; // null = all
  /// A brand from a `/shop/brand/<slug>` link, shown as a removable chip.
  String? _brand;
  String _search = '';
  bool _featuredOnly = false;

  Timer? _searchDebounce;
  // Guards against an out-of-order slow response overwriting a newer fast
  // one, e.g. typing "sneak" then "sneaker" quickly -- the response for
  // "sneak" must never land after and replace "sneaker"'s results.
  int _requestId = 0;

  List<Product> get products => _products;
  List<ShopCategory> get categories => _categories;
  bool get isLoading => _isLoading;
  String? get error => _error;
  String? get selectedCategory => _selectedCategory;
  String? get brand => _brand;
  String get search => _search;
  bool get featuredOnly => _featuredOnly;

  Future<void> load() async {
    await Future.wait([_fetchCategories(), _fetchProducts()]);
  }

  Future<void> refresh() => _fetchProducts();

  Future<void> _fetchCategories() async {
    _categories = await _repository.fetchCategories();
    notifyListeners();
  }

  Future<void> _fetchProducts() async {
    final requestId = ++_requestId;
    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      // Featured is its own backend endpoint (no category/search support),
      // not a filter on the main list -- selecting it swaps the data source
      // entirely rather than adding a query param the API doesn't accept.
      final results = _featuredOnly
          ? await _repository.fetchFeatured(limit: 50)
          : await _repository.fetchProducts(
              category: _selectedCategory,
              brand: _brand,
              search: _search.isEmpty ? null : _search,
            );
      if (requestId != _requestId) return; // superseded by a newer request
      _products = results;
    } catch (_) {
      if (requestId != _requestId) return;
      _error = 'Could not load products. Check your connection and try again.';
    } finally {
      if (requestId == _requestId) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  /// Debounced 350ms so fast typing sends one request per pause rather than
  /// one per keystroke.
  void setSearch(String query) {
    _search = query.trim();
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 350), () {
      final term = _search;
      _fetchProducts();
      if (term.isNotEmpty) _analytics?.search(term);
    });
  }

  /// A category tap should feel instant -- no debounce.
  void setCategory(String? slug) {
    // "all" is the explicit "everything" choice, kept distinct from a null
    // category (no filter selected yet) so a bookmark/deep link to it is
    // unambiguous -- mirrors the web storefront's resolveShopCategory().
    _selectedCategory = slug == 'all' ? null : slug;
    _brand = null;
    // Featured has no category filter server-side -- picking a real category
    // means leaving the featured rail.
    _featuredOnly = false;
    unawaited(_fetchProducts());
  }

  /// Toggling Featured clears the category selection (mutually exclusive,
  /// per the backend's separate /shop/products/featured endpoint) but keeps
  /// the top-level "All" chip visually selected when off.
  void setFeaturedOnly(bool value) {
    _featuredOnly = value;
    _selectedCategory = null;
    _brand = null;
    unawaited(_fetchProducts());
  }

  /// Filters to one brand. Null clears it.
  void setBrand(String? name) {
    _brand = (name == null || name.trim().isEmpty) ? null : name.trim();
    _selectedCategory = null;
    _featuredOnly = false;
    unawaited(_fetchProducts());
  }

  /// For a `/shop/brand/<slug>` link: finds the brand whose name slugifies to
  /// [slug], as the store does. If none matches, searches the slug's words.
  Future<void> setBrandBySlug(String slug) async {
    final filters = await _repository.fetchFilters();
    final match = filters.brands.where((b) => slugify(b) == slug).firstOrNull;
    if (match != null) {
      setBrand(match);
    } else {
      setBrand(null);
      setSearch(slug.replaceAll('-', ' '));
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    super.dispose();
  }
}
