import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/money.dart';
import '../core/product_image_service.dart';
import 'auth_provider.dart';

class ItemsState {
  const ItemsState({
    this.items = const [],
    this.isLoading = false,
    this.error,
    this.searchQuery = '',
  });

  final List<Item> items;
  final bool isLoading;
  final String? error;
  final String searchQuery;

  ItemsState copyWith({
    List<Item>? items,
    bool? isLoading,
    String? error,
    bool clearError = false,
    String? searchQuery,
  }) {
    return ItemsState(
      items: items ?? this.items,
      isLoading: isLoading ?? this.isLoading,
      error: clearError ? null : (error ?? this.error),
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }
}

final itemsProvider = NotifierProvider<ItemsNotifier, ItemsState>(
  ItemsNotifier.new,
);

class ItemsNotifier extends Notifier<ItemsState> {
  static const List<Item> _sampleItems = [
    Item(
      id: 'sample-1',
      name: 'Ceylon Milk Tea 400g',
      price: 52000,
      cost: 43000,
      barcode: '4791111000011',
      sku: 'TEA-400',
      category: 'Beverages',
      unit: 'pack',
      stockQty: 24,
      reorderLevel: 5,
      taxable: true,
    ),
    Item(
      id: 'sample-2',
      name: 'Basmati Rice 1kg',
      price: 38000,
      cost: 31000,
      barcode: '4791111000028',
      sku: 'RICE-1K',
      category: 'Groceries',
      unit: 'kg',
      stockQty: 45,
      reorderLevel: 10,
      taxable: false,
    ),
    Item(
      id: 'sample-3',
      name: 'Bottled Water 1.5L',
      price: 15000,
      cost: 9500,
      barcode: '4791111000035',
      sku: 'WAT-15',
      category: 'Beverages',
      unit: 'pcs',
      stockQty: 3,
      reorderLevel: 12,
      taxable: true,
    ),
    Item(
      id: 'sample-4',
      name: 'Fresh Coconut Oil 500ml',
      price: 68000,
      cost: 54000,
      barcode: '4791111000042',
      sku: 'OIL-500',
      category: 'Groceries',
      unit: 'pcs',
      stockQty: 14,
      reorderLevel: 4,
      taxable: true,
    ),
  ];

  @override
  ItemsState build() {
    final auth = ref.watch(
      authProvider.select((s) => (s.status, s.user?.id, s.isDemo)),
    );
    if (auth.$1 == AuthStatus.authenticated) {
      if (auth.$3) {
        Future.microtask(_hydrateSavedImages);
        return const ItemsState(items: _sampleItems);
      }
      Future.microtask(() => loadItems(q: ''));
    }
    return const ItemsState();
  }

  Future<void> _hydrateSavedImages() async {
    final enriched = await ProductImageService.enrichItems(state.items);
    state = state.copyWith(items: enriched);
  }

  ApiClient get _api => ref.read(apiClientProvider);

  Future<void> loadItems({String? q}) async {
    final query = q ?? state.searchQuery;
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      searchQuery: query,
    );
    try {
      final list = await _api.getItems(q: query, limit: 500);
      final enriched = await ProductImageService.enrichItems(list);
      state = state.copyWith(items: enriched, isLoading: false);
    } on ApiException catch (e) {
      state = state.copyWith(isLoading: false, error: e.message);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }

  void upsertLocalItem(Item item) {
    final existingIndex = state.items.indexWhere((i) => i.id == item.id);
    final updated = [...state.items];
    if (existingIndex >= 0) {
      updated[existingIndex] = item;
    } else {
      updated.insert(0, item);
    }
    state = state.copyWith(items: updated);
  }

  /// Decrements local stock quantities for billed lines and returns
  /// any items that have reached or fallen below their reorder level.
  List<Item> decrementStockForSale(List<CartLine> lines) {
    final updated = [...state.items];
    final lowStockAlerts = <Item>[];

    for (final line in lines) {
      final idx = updated.indexWhere((i) => i.id == line.item.id);
      if (idx < 0) continue;
      final current = updated[idx];
      final rawNew = QtyHelper.round3(current.stockQty - line.qty);
      final newQty = rawNew < 0 ? 0.0 : rawNew;
      final nextItem = current.copyWith(stockQty: newQty);
      updated[idx] = nextItem;
      if (nextItem.isLowStock) {
        lowStockAlerts.add(nextItem);
      }
    }

    state = state.copyWith(items: updated);
    return lowStockAlerts;
  }
}
