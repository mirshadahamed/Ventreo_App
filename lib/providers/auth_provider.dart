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

    if (token == null || token.isEmpty) {
      state = AuthState(
        status: AuthStatus.unauthenticated,
        baseUrl: baseUrl,
      );
      return;
    }

    try {
      final me = await _api.getMe();
      state = AuthState(
        status: AuthStatus.authenticated,
        baseUrl: baseUrl,
        user: me.user,
        business: me.business,
        isDemo: false,
      );
    } on ApiException catch (e) {
      await _storage.clearToken();
      state = AuthState(
        status: AuthStatus.unauthenticated,
        baseUrl: baseUrl,
        errorMessage: e.statusCode == 401
            ? 'Session expired. Please sign in again.'
            : e.message,
      );
    } catch (_) {
      await _storage.clearToken();
      state = AuthState(
        status: AuthStatus.unauthenticated,
        baseUrl: baseUrl,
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
    final cleanPhone = sellerPhone.trim();
    final cleanName = name.trim().isEmpty ? currentBiz.name : name.trim();

    BusinessConfig updatedBiz = currentBiz.copyWith(
      name: cleanName,
      tagline: tagline.trim(),
      address: address.trim(),
      sellerPhone: cleanPhone,
      vatRegNo: vatRegNo.trim(),
    );

    if (!state.isDemo) {
      try {
        final serverBiz = await _api.updateBusiness(
          name: cleanName,
          sellerPhone: cleanPhone,
          address: address.trim(),
          vatRegNo: vatRegNo.trim(),
        );
        updatedBiz = serverBiz.copyWith(tagline: tagline.trim());
      } catch (_) {
        // Keep local update if offline.
      }
    }

    state = state.copyWith(business: updatedBiz);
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
      await _storage.saveToken(session.token);
      state = AuthState(
        status: AuthStatus.authenticated,
        baseUrl: normalizedUrl,
        user: session.user,
        business: session.business,
        isDemo: false,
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

  Future<bool> register({
    required String baseUrl,
    required String name,
    required String businessName,
    required String phone,
    required String address,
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
      final session = await _api.register(
        name: name,
        businessName: businessName,
        phone: phone,
        address: address,
        email: email,
        password: password,
      );
      await _storage.saveToken(session.token);
      state = AuthState(
        status: AuthStatus.authenticated,
        baseUrl: normalizedUrl,
        user: session.user,
        business: session.business,
        isDemo: false,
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

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(clearError: true);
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
