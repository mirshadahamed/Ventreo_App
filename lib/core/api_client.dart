import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'models.dart';

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;
  final String? code;

  @override
  String toString() => message;
}

/// Persists JWT token and server Base URL in encrypted device storage.
class SecureStorageService {
  SecureStorageService([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  static const String _tokenKey = 'ventreo_jwt_token';
  static const String _baseUrlKey = 'ventreo_base_url';
  static const String _sellerPhoneKey = 'ventreo_seller_phone';
  static const String _storeNameKey = 'ventreo_store_name';
  static const String _storeTaglineKey = 'ventreo_store_tagline';
  static const String _storeAddressKey = 'ventreo_store_address';
  static const String _storeVatNoKey = 'ventreo_store_vat_no';
  static const String defaultBaseUrl = 'https://ventro-api.vercel.app';
  static const Set<String> _legacyLanUrls = {
    'http://192.168.1.15:3001',
    'http://192.168.8.130:3001',
    'http://127.0.0.1:3001',
  };
  static const String defaultSellerPhone = '0769084080';

  final FlutterSecureStorage _storage;

  Future<String?> getToken() => _storage.read(key: _tokenKey);

  Future<void> saveToken(String token) =>
      _storage.write(key: _tokenKey, value: token);

  Future<void> clearToken() => _storage.delete(key: _tokenKey);

  Future<String> getSellerPhone() async {
    final stored = await _storage.read(key: _sellerPhoneKey);
    if (stored == null || stored.trim().isEmpty) return defaultSellerPhone;
    return stored.trim();
  }

  Future<void> saveSellerPhone(String phone) =>
      _storage.write(key: _sellerPhoneKey, value: phone.trim());

  Future<BusinessConfig> applySavedReceiptProfile(BusinessConfig base) async {
    final phone = await getSellerPhone();
    final name = await _storage.read(key: _storeNameKey);
    final tagline = await _storage.read(key: _storeTaglineKey);
    final address = await _storage.read(key: _storeAddressKey);
    final vatNo = await _storage.read(key: _storeVatNoKey);
    return base.copyWith(
      name: (name != null && name.trim().isNotEmpty) ? name.trim() : null,
      tagline:
          (tagline != null && tagline.trim().isNotEmpty) ? tagline.trim() : null,
      address:
          (address != null && address.trim().isNotEmpty) ? address.trim() : null,
      sellerPhone: phone,
      vatRegNo: (vatNo != null && vatNo.trim().isNotEmpty) ? vatNo.trim() : null,
    );
  }

  Future<void> saveReceiptProfile({
    required String name,
    required String tagline,
    required String address,
    required String sellerPhone,
    required String vatRegNo,
  }) async {
    await Future.wait([
      _storage.write(key: _storeNameKey, value: name.trim()),
      _storage.write(key: _storeTaglineKey, value: tagline.trim()),
      _storage.write(key: _storeAddressKey, value: address.trim()),
      saveSellerPhone(sellerPhone),
      _storage.write(key: _storeVatNoKey, value: vatRegNo.trim()),
    ]);
  }

  Future<String> getBaseUrl() async {
    final stored = await _storage.read(key: _baseUrlKey);
    if (stored == null || stored.trim().isEmpty) return defaultBaseUrl;
    final normalized = normalizeBaseUrl(stored);
    if (_legacyLanUrls.contains(normalized)) {
      await _storage.write(key: _baseUrlKey, value: defaultBaseUrl);
      return defaultBaseUrl;
    }
    return normalized;
  }

  Future<void> saveBaseUrl(String url) =>
      _storage.write(key: _baseUrlKey, value: normalizeBaseUrl(url));

  static String normalizeBaseUrl(String url) {
    var trimmed = url.trim();
    if (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (trimmed.endsWith('/api')) {
      trimmed = trimmed.substring(0, trimmed.length - 4);
    }
    return trimmed;
  }
}

/// REST + JWT client for the Ventreo Fastify + PostgreSQL ERP backend (`apps/api`).
class ApiClient {
  ApiClient({
    required this._storage,
    this._onUnauthorized,
  }) {
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 15),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      ),
    );

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final baseUrl = await _storage.getBaseUrl();
          options.baseUrl = '$baseUrl/api';

          final token = await _storage.getToken();
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          handler.next(options);
        },
        onError: (error, handler) {
          if (error.response?.statusCode == 401) {
            _onUnauthorized?.call();
          }
          handler.next(error);
        },
      ),
    );
  }

  final SecureStorageService _storage;
  final void Function()? _onUnauthorized;
  late final Dio _dio;

  static double _centsToRupees(int cents) =>
      double.parse((cents / 100.0).toStringAsFixed(2));

  // --- Auth ---

  Future<AuthSession> register({
    required String name,
    required String businessName,
    required String phone,
    required String address,
    required String email,
    required String password,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/register',
        data: {
          'name': name.trim(),
          'business_name': businessName.trim(),
          'phone': phone.trim(),
          'address': address.trim(),
          'email': email.trim(),
          'password': password,
        },
      );
      final data = res.data ?? {};
      final token = data['token']?.toString() ?? '';
      if (token.isEmpty) {
        throw const ApiException('Server did not return a JWT token.');
      }
      final user = AppUser.fromJson(
        (data['user'] as Map?)?.cast<String, dynamic>() ?? {},
      );
      final business = BusinessConfig.fromJson(
        (data['business'] as Map?)?.cast<String, dynamic>() ?? {},
      );
      return AuthSession(token: token, user: user, business: business);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/auth/login',
        data: {'email': email.trim(), 'password': password},
      );
      final data = res.data ?? {};
      final token = data['token']?.toString() ?? '';
      if (token.isEmpty) {
        throw const ApiException('Server did not return a JWT token.');
      }
      final user = AppUser.fromJson(
        (data['user'] as Map?)?.cast<String, dynamic>() ?? {},
      );
      final business = BusinessConfig.fromJson(
        (data['business'] as Map?)?.cast<String, dynamic>() ?? {},
      );
      return AuthSession(token: token, user: user, business: business);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<({AppUser user, BusinessConfig business})> getMe() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>('/me');
      final data = res.data ?? {};
      return (
        user: AppUser.fromJson(
          (data['user'] as Map?)?.cast<String, dynamic>() ?? {},
        ),
        business: BusinessConfig.fromJson(
          (data['business'] as Map?)?.cast<String, dynamic>() ?? {},
        ),
      );
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<BusinessConfig> updateBusiness({
    required String name,
    required String sellerPhone,
    required String address,
    required String vatRegNo,
  }) async {
    try {
      final res = await _dio.patch<Map<String, dynamic>>(
        '/business',
        data: {
          'name': name.trim(),
          'seller_phone': sellerPhone.trim(),
          'address': address.trim(),
          'vat_reg_no': vatRegNo.trim(),
        },
      );
      return BusinessConfig.fromJson(res.data ?? {});
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  // --- Items & Stock ---

  Future<List<Item>> getItems({String q = '', int limit = 500}) async {
    try {
      final res = await _dio.get<dynamic>(
        '/items',
        queryParameters: {
          if (q.trim().isNotEmpty) 'q': q.trim(),
          'limit': limit,
        },
      );
      final list = _extractList(res.data);
      return list.map(Item.fromJson).toList();
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  /// Returns the matching [Item], or `null` if the server responds 404.
  Future<Item?> getItemByBarcode(String code) async {
    final encoded = Uri.encodeComponent(code.trim());
    try {
      final res = await _dio.get<Map<String, dynamic>>('/items/barcode/$encoded');
      final data = res.data;
      if (data == null) return null;
      return Item.fromJson(data);
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        return null;
      }
      throw _mapDioError(e);
    }
  }

  /// Queries the shared Ventro barcode catalog across stores so any common/local
  /// retail item added once is recognized automatically on future scans.
  Future<Map<String, dynamic>?> lookupCatalogBarcode(String code) async {
    final trimmed = code.trim();
    if (trimmed.length < 6) return null;
    final encoded = Uri.encodeComponent(trimmed);
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/catalog/barcode/$encoded',
      );
      return res.data;
    } catch (_) {
      return null;
    }
  }

  Future<Item> createItem({
    required String name,
    required int priceCents,
    required int costCents,
    required String barcode,
    String sku = '',
    String category = '',
    String unit = 'pcs',
    double reorderLevel = 5,
    double openingStock = 0,
    bool taxable = true,
    String imageUrl = '',
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/items',
        data: {
          'name': name.trim(),
          'price': _centsToRupees(priceCents),
          'cost': _centsToRupees(costCents),
          'barcode': barcode.trim(),
          'sku': sku.trim(),
          'category': category.trim(),
          'unit': unit,
          'reorder_level': reorderLevel,
          'opening_stock': openingStock,
          'taxable': taxable,
          if (imageUrl.trim().isNotEmpty) 'image_url': imageUrl.trim(),
        },
      );
      return Item.fromJson(res.data ?? {});
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<Item> updateItem(
    String id, {
    String? name,
    int? priceCents,
    int? costCents,
    String? barcode,
    String? category,
    String? unit,
    double? reorderLevel,
    bool? taxable,
    String? imageUrl,
  }) async {
    try {
      final payload = <String, dynamic>{
        if (name != null) 'name': name.trim(),
        if (priceCents != null) 'price': _centsToRupees(priceCents),
        if (costCents != null) 'cost': _centsToRupees(costCents),
        if (barcode != null) 'barcode': barcode.trim(),
        if (category != null) 'category': category.trim(),
        'unit': ?unit,
        'reorder_level': ?reorderLevel,
        'taxable': ?taxable,
        if (imageUrl != null && imageUrl.trim().isNotEmpty)
          'image_url': imageUrl.trim(),
      };
      final res = await _dio.patch<Map<String, dynamic>>(
        '/items/$id',
        data: payload,
      );
      return Item.fromJson(res.data ?? {});
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<Item> receiveStock({
    required String itemId,
    required double qty,
    required int costCents,
    String note = '',
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/stock/receive',
        data: {
          'item_id': itemId,
          'qty': qty,
          'cost': _centsToRupees(costCents),
          'note': note.trim(),
        },
      );
      return Item.fromJson(res.data ?? {});
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  // --- Customers ---

  Future<List<Customer>> getCustomers({String q = ''}) async {
    try {
      final res = await _dio.get<dynamic>(
        '/customers',
        queryParameters: {
          if (q.trim().isNotEmpty) 'q': q.trim(),
        },
      );
      final list = _extractList(res.data);
      return list.map(Customer.fromJson).toList();
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  /// Creates a customer without setting credit_limit or opening_balance
  /// (safe for cashier role as well as manager/owner).
  Future<Customer> createCustomer({
    required String name,
    String phone = '',
    String tin = '',
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/customers',
        data: {
          'name': name.trim(),
          if (phone.trim().isNotEmpty) 'phone': phone.trim(),
          if (tin.trim().isNotEmpty) 'tin': tin.trim(),
        },
      );
      return Customer.fromJson(res.data ?? {});
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  // --- Sales ---

  Future<List<Map<String, dynamic>>> getSalesHistory() async {
    try {
      final res = await _dio.get<dynamic>('/sales');
      return _extractList(res.data);
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  Future<SaleResponse> createSale({
    required String clientId,
    required String? customerId,
    required int billDiscountCents,
    required List<CartLine> lines,
    required List<PaymentEntry> payments,
    required DateTime soldAtUtc,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/sales',
        data: {
          'client_id': clientId,
          'customer_id': customerId,
          'bill_discount': _centsToRupees(billDiscountCents),
          'lines': lines
              .map(
                (l) => {
                  'item_id': l.item.id,
                  'qty': l.qty,
                  'discount': _centsToRupees(l.discountCents),
                },
              )
              .toList(),
          'payments': payments.map((p) => p.toJson()).toList(),
          'sold_at': soldAtUtc.toUtc().toIso8601String(),
        },
      );
      return SaleResponse.fromJson(res.data ?? {});
    } on DioException catch (e) {
      throw _mapDioError(e);
    }
  }

  List<Map<String, dynamic>> _extractList(dynamic data) {
    if (data is List) {
      return data.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    if (data is Map && data['items'] is List) {
      return (data['items'] as List)
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List)
          .whereType<Map>()
          .map((e) => e.cast<String, dynamic>())
          .toList();
    }
    return const [];
  }

  ApiException _mapDioError(DioException e) {
    final status = e.response?.statusCode;
    final data = e.response?.data;
    String? serverMsg;
    String? code;
    if (data is Map) {
      serverMsg = (data['message'] ?? data['error'])?.toString();
      code = data['error']?.toString();
    } else if (data is String && data.isNotEmpty) {
      serverMsg = data;
    }

    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return ApiException(
        'Connection timed out. Check the server URL and network.',
        statusCode: status,
      );
    }
    if (e.type == DioExceptionType.connectionError) {
      return ApiException(
        'Cannot reach server. Verify the Base URL and Wi-Fi/LAN connection.',
        statusCode: status,
      );
    }

    return ApiException(
      serverMsg ?? e.message ?? 'Request failed',
      statusCode: status,
      code: code,
    );
  }
}
