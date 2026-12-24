import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models.dart';
import 'cart_provider.dart';

/// A completed bill kept in memory for the Transactions and Reports tabs.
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
  List<SaleRecord> build() => const [];

  void add(SaleRecord record) {
    state = [record, ...state];
  }
}
