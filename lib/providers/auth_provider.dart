import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/models.dart';

final secureStorageProvider = Provider<SecureStorageService>(
  (ref) => SecureStorageService(),
);

final apiClientProvider = Provider<ApiClient>((ref) {
  final storage = ref.watch(secureStorageProvider);
  return ApiClient(
    storage: storage,
    onUnauthorized: () {
      ref.read(authProvider.notifier).handleUnauthorized();
    },
  );
});

enum AuthStatus {
  initializing,
  unauthenticated,
  authenticated,
}

class AuthState {
  const AuthState({
    required this.status,
    required this.baseUrl,
    this.user,
    this.business,
    this.errorMessage,
    this.isBusy = false,
    this.isDemo = false,
  });

  final AuthStatus status;
  final String baseUrl;
  final AppUser? user;
  final BusinessConfig? business;
  final String? errorMessage;
  final bool isBusy;
  final bool isDemo;

  AuthState copyWith({
    AuthStatus? status,
    String? baseUrl,
    AppUser? user,
    BusinessConfig? business,
    String? errorMessage,
    bool clearError = false,
    bool? isBusy,
    bool? isDemo,
  }) {
    return AuthState(
      status: status ?? this.status,
      baseUrl: baseUrl ?? this.baseUrl,
      user: user ?? this.user,
      business: business ?? this.business,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isBusy: isBusy ?? this.isBusy,
      isDemo: isDemo ?? this.isDemo,
    );
  }
}

final authProvider = NotifierProvider<AuthNotifier, AuthState>(
  AuthNotifier.new,
);

class AuthNotifier extends Notifier<AuthState> {
  static const AppUser _previewUser = AppUser(
    id: 'preview-owner',
    businessId: 'preview-biz',
    name: 'Store Owner',
    email: 'owner@ventreo.local',
    role: UserRole.owner,
    language: 'en',
  );

  static const BusinessConfig _previewBusiness = BusinessConfig(
    id: 'preview-biz',
    name: 'Ventreo Store',
    vatRegistered: true,
    vatRateBps: 1800,
    pricesIncludeVat: true,
    invoiceCode: 'INV',
    receiptFooter: 'Thank you for shopping with us!',
    sellerPhone: SecureStorageService.defaultSellerPhone,
  );

  @override
  AuthState build() {
    Future.microtask(_bootstrap);
    return const AuthState(
      status: AuthStatus.initializing,
      baseUrl: SecureStorageService.defaultBaseUrl,
    );
  }

  SecureStorageService get _storage => ref.read(secureStorageProvider);
  ApiClient get _api => ref.read(apiClientProvider);

  Future<void> _bootstrap() async {
    final baseUrl = await _storage.getBaseUrl();
    final token = await _storage.getToken();

    if (token != null && token.isNotEmpty) {
      try {
        final me = await _api.getMe();
        final biz = await _storage.applySavedReceiptProfile(me.business);
        state = AuthState(
          status: AuthStatus.authenticated,
          baseUrl: baseUrl,
          user: me.user,
          business: biz,
          isDemo: false,
        );
        return;
      } catch (_) {
        await _storage.clearToken();
      }
    }

    // Try automatic connection to the live Fastify + Neon PostgreSQL backend.
    try {
      final session = await _api.login(
        email: 'owner@ventreo.com',
        password: 'admin123',
      );
      final biz = await _storage.applySavedReceiptProfile(session.business);
      await _storage.saveToken(session.token);
      state = AuthState(
        status: AuthStatus.authenticated,
        baseUrl: baseUrl,
        user: session.user,
        business: biz,
        isDemo: false,
      );
      return;
    } catch (_) {
      // Fall back to offline preview if backend server is unreachable.
      final biz = await _storage.applySavedReceiptProfile(_previewBusiness);
      state = AuthState(
        status: AuthStatus.authenticated,
        baseUrl: baseUrl,
        user: _previewUser,
        business: biz,
        isDemo: true,
      );
    }
  }

  Future<void> updateReceiptProfile({
    required String name,
    required String tagline,
    required String address,
    required String sellerPhone,
    required String vatRegNo,
  }) async {
    final currentBiz = state.business;
    if (currentBiz == null) return;
    final cleanPhone = sellerPhone.trim().isEmpty
        ? SecureStorageService.defaultSellerPhone
        : sellerPhone.trim();
    final cleanName = name.trim().isEmpty ? currentBiz.name : name.trim();
    await _storage.saveReceiptProfile(
      name: cleanName,
      tagline: tagline.trim(),
      address: address.trim(),
      sellerPhone: cleanPhone,
      vatRegNo: vatRegNo.trim(),
    );
    state = state.copyWith(
      business: currentBiz.copyWith(
        name: cleanName,
        tagline: tagline.trim(),
        address: address.trim(),
        sellerPhone: cleanPhone,
        vatRegNo: vatRegNo.trim(),
      ),
    );
  }

  Future<bool> login({
    required String baseUrl,
    required String email,
    required String password,
  }) async {
    final normalizedUrl = SecureStorageService.normalizeBaseUrl(baseUrl);
    state = state.copyWith(
      baseUrl: normalizedUrl,
      isBusy: true,
      clearError: true,
    );

    await _storage.saveBaseUrl(normalizedUrl);

    try {
      final session = await _api.login(email: email, password: password);
      final biz = await _storage.applySavedReceiptProfile(session.business);
      await _storage.saveToken(session.token);
      state = AuthState(
        status: AuthStatus.authenticated,
        baseUrl: normalizedUrl,
        user: session.user,
        business: biz,
      );
      return true;
    } on ApiException catch (e) {
      state = state.copyWith(
        status: AuthStatus.unauthenticated,
        isBusy: false,
        errorMessage: e.message,
      );
      return false;
    } catch (e) {
      state = state.copyWith(
        status: AuthStatus.unauthenticated,
        isBusy: false,
        errorMessage: e.toString(),
      );
      return false;
    }
  }

  Future<void> logout() async {
    await _storage.clearToken();
    state = AuthState(
      status: AuthStatus.unauthenticated,
      baseUrl: state.baseUrl,
    );
  }

  void handleUnauthorized() {
    if (state.status == AuthStatus.authenticated) {
      _storage.clearToken();
      state = AuthState(
        status: AuthStatus.unauthenticated,
        baseUrl: state.baseUrl,
        errorMessage: 'Session expired. Please sign in again.',
      );
    }
  }
}
