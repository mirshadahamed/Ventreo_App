import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import 'auth_provider.dart';
import 'cart_provider.dart';

/// A completed bill shown on the Transactions and Reports tabs.
class SaleRecord {
  const SaleRecord({
    required this.completed,
    required this.soldAt,
    this.customer,
  });

  final CompletedSale completed;
  final DateTime soldAt;
  final Customer? customer;
}

final salesHistoryProvider =
    NotifierProvider<SalesHistoryNotifier, List<SaleRecord>>(
  SalesHistoryNotifier.new,
);

class SalesHistoryNotifier extends Notifier<List<SaleRecord>> {
  @override
  List<SaleRecord> build() {
    final auth = ref.watch(
      authProvider.select((s) => (s.status, s.user?.id, s.isDemo)),
    );
    if (auth.$1 == AuthStatus.authenticated && !auth.$3) {
      Future.microtask(_loadFromServer);
    }
    return const [];
  }

  Future<void> _loadFromServer() async {
    try {
      final rawList = await ref.read(apiClientProvider).getSalesHistory();
      final loaded = <SaleRecord>[];
      for (final raw in rawList) {
        final sale = SaleResponse.fromJson(raw);
        final billDiscCents =
            (((raw['bill_discount'] as num?)?.toDouble() ?? 0.0) * 100).round();
        final soldAt =
            DateTime.tryParse(raw['sold_at']?.toString() ?? '')?.toLocal() ??
                DateTime.now();

        Customer? cust;
        final rawCust = raw['customer'];
        if (rawCust is Map) {
          cust = Customer(
            id: rawCust['id']?.toString() ?? '',
            name: rawCust['name']?.toString() ?? 'Customer',
            phone: rawCust['phone']?.toString() ?? '',
            balance: 0,
            creditLimit: 0,
            tin: '',
          );
        }

        final lines = <CartLine>[];
        final rawLines = raw['lines'];
        if (rawLines is List) {
          for (final l in rawLines.whereType<Map>()) {
            final unitPriceCents =
                (((l['unit_price'] as num?)?.toDouble() ?? 0.0) * 100).round();
            final discCents =
                (((l['discount'] as num?)?.toDouble() ?? 0.0) * 100).round();
            final qty = (l['qty'] as num?)?.toDouble() ?? 1.0;
            lines.add(
              CartLine(
                item: Item(
                  id: l['item_id']?.toString() ?? '',
                  name: l['item_name']?.toString() ?? 'Item',
                  price: unitPriceCents,
                  cost: 0,
                  barcode: '',
                  sku: '',
                  category: '',
                  unit: 'pcs',
                  stockQty: 0,
                  reorderLevel: 0,
                  taxable: true,
                ),
                qty: qty,
                discountCents: discCents,
              ),
            );
          }
        }

        final payments = <PaymentEntry>[];
        final rawPays = raw['payments'];
        if (rawPays is List) {
          for (final p in rawPays.whereType<Map>()) {
            final methodStr = p['method']?.toString() ?? 'cash';
            final method = PaymentMethod.values.firstWhere(
              (m) => m.apiValue == methodStr,
              orElse: () => PaymentMethod.cash,
            );
            final amtCents =
                (((p['amount'] as num?)?.toDouble() ?? 0.0) * 100).round();
            payments.add(
              PaymentEntry(
                method: method,
                amountCents: amtCents,
                reference: p['reference']?.toString() ?? '',
              ),
            );
          }
        }

        loaded.add(
          SaleRecord(
            completed: CompletedSale(
              sale: sale,
              lines: lines,
              lowStockItems: const [],
              billDiscountCents: billDiscCents,
              payments: payments,
            ),
            soldAt: soldAt,
            customer: cust,
          ),
        );
      }
      state = loaded;
    } catch (_) {
      // Ignore history fetch errors silently.
    }
  }

  void add(SaleRecord record) {
    state = [record, ...state];
  }
}
