import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/models.dart';
import '../core/money.dart';
import 'auth_provider.dart';
import 'items_provider.dart';
import 'sales_history_provider.dart';

class CompletedSale {
  const CompletedSale({
    required this.sale,
    required this.lines,
    required this.lowStockItems,
    required this.billDiscountCents,
    required this.payments,
  });

  final SaleResponse sale;
  final List<CartLine> lines;
  final List<Item> lowStockItems;
  final int billDiscountCents;
  final List<PaymentEntry> payments;

  int get grossSubtotalCents =>
      lines.fold(0, (sum, l) => sum + l.grossCents);

  int get lineDiscountsCents =>
      lines.fold(0, (sum, l) => sum + l.discountCents);

  int get totalDiscountCents => lineDiscountsCents + billDiscountCents;
}

class CartState {
  const CartState({
    required this.clientId,
    this.lines = const [],
    this.billDiscountCents = 0,
    this.customer,
    this.isSubmitting = false,
  });

  final String clientId;
  final List<CartLine> lines;
  final int billDiscountCents;
  final Customer? customer;
  final bool isSubmitting;

  bool get isEmpty => lines.isEmpty;

  int get grossSubtotalCents =>
      lines.fold(0, (sum, l) => sum + l.grossCents);

  int get lineDiscountsCents =>
      lines.fold(0, (sum, l) => sum + l.discountCents);

  int get netAfterLineDiscountsCents =>
      lines.fold(0, (sum, l) => sum + l.netCents);

  int get totalDiscountCents => lineDiscountsCents + billDiscountCents;

  /// Computes local VAT preview matching backend rules.
  VatBreakdown computeTotals(BusinessConfig business) {
    final netBeforeBillDisc = netAfterLineDiscountsCents;
    if (netBeforeBillDisc <= 0 || lines.isEmpty) {
      return const VatBreakdown(exVatCents: 0, vatCents: 0, totalCents: 0);
    }

    int exVatSum = 0;
    int vatSum = 0;
    int totalSum = 0;

    // Distribute bill discount proportionally across taxable/non-taxable lines
    // so VAT preview stays accurate even when a bill discount is applied.
    int remainingBillDisc = billDiscountCents.clamp(0, netBeforeBillDisc);

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final lineNet = line.netCents;
      int lineBillDisc = 0;
      if (remainingBillDisc > 0 && netBeforeBillDisc > 0) {
        if (i == lines.length - 1) {
          lineBillDisc = remainingBillDisc;
        } else {
          lineBillDisc =
              ((billDiscountCents * lineNet) / netBeforeBillDisc).round();
          if (lineBillDisc > remainingBillDisc) {
            lineBillDisc = remainingBillDisc;
          }
        }
        remainingBillDisc -= lineBillDisc;
      }

      final effectiveNet = (lineNet - lineBillDisc).clamp(0, lineNet);
      final breakdown = calculateVat(
        netCents: effectiveNet,
        vatRegistered: business.vatRegistered,
        itemTaxable: line.item.taxable,
        vatRateBps: business.vatRateBps,
        pricesIncludeVat: business.pricesIncludeVat,
      );
      exVatSum += breakdown.exVatCents;
      vatSum += breakdown.vatCents;
      totalSum += breakdown.totalCents;
    }

    return VatBreakdown(
      exVatCents: exVatSum,
      vatCents: vatSum,
      totalCents: totalSum,
    );
  }

  CartState copyWith({
    String? clientId,
    List<CartLine>? lines,
    int? billDiscountCents,
    Customer? customer,
    bool clearCustomer = false,
    bool? isSubmitting,
  }) {
    return CartState(
      clientId: clientId ?? this.clientId,
      lines: lines ?? this.lines,
      billDiscountCents: billDiscountCents ?? this.billDiscountCents,
      customer: clearCustomer ? null : (customer ?? this.customer),
      isSubmitting: isSubmitting ?? this.isSubmitting,
    );
  }
}

final cartProvider = NotifierProvider<CartNotifier, CartState>(
  CartNotifier.new,
);

class CartNotifier extends Notifier<CartState> {
  static const Uuid _uuid = Uuid();

  @override
  CartState build() {
    // Reset cart automatically when signing out or switching users.
    ref.watch(authProvider.select((s) => s.user?.id));
    return CartState(clientId: _uuid.v4());
  }

  void addItem(Item item, {double qty = 1}) {
    final idx = state.lines.indexWhere((l) => l.item.id == item.id);
    final updated = [...state.lines];
    if (idx >= 0) {
      final existing = updated[idx];
      updated[idx] = existing.copyWith(
        item: item,
        qty: QtyHelper.round3(existing.qty + qty),
      );
    } else {
      updated.add(CartLine(item: item, qty: QtyHelper.round3(qty)));
    }
    state = state.copyWith(lines: updated);
  }

  void updateLineQty(String itemId, double qty) {
    if (qty <= 0) {
      removeLine(itemId);
      return;
    }
    final rounded = QtyHelper.round3(qty);
    final updated = state.lines.map((l) {
      if (l.item.id != itemId) return l;
      final newGross = (l.item.price * rounded).round();
      final clampedDisc =
          l.discountCents > newGross ? newGross : l.discountCents;
      return l.copyWith(qty: rounded, discountCents: clampedDisc);
    }).toList();
    state = state.copyWith(lines: updated);
  }

  /// Updates line discount, enforcing role-based max discount percentage.
  /// Returns an error string if the discount exceeds the user's role limit.
  String? updateLineDiscount(String itemId, int discountCents) {
    final user = ref.read(authProvider).user;
    final maxPct = user?.role.maxDiscountPercent ?? 10.0;
    final line = state.lines.firstWhere(
      (l) => l.item.id == itemId,
      orElse: () => throw StateError('Line not found'),
    );
    final gross = line.grossCents;
    if (discountCents < 0 || discountCents > gross) {
      return 'Discount must be between Rs. 0.00 and ${Money.format(gross)}.';
    }
    if (gross > 0) {
      final maxAllowed = ((gross * maxPct) / 100.0).round();
      if (discountCents > maxAllowed) {
        return 'Cashier discount cannot exceed ${maxPct.toStringAsFixed(0)}% (${Money.format(maxAllowed)}).';
      }
    }

    final updated = state.lines
        .map((l) => l.item.id == itemId
            ? l.copyWith(discountCents: discountCents)
            : l)
        .toList();
    state = state.copyWith(lines: updated);
    return null;
  }

  /// Updates bill-level discount, enforcing role-based max discount percentage.
  String? updateBillDiscount(int discountCents) {
    final user = ref.read(authProvider).user;
    final maxPct = user?.role.maxDiscountPercent ?? 10.0;
    final gross = state.grossSubtotalCents;
    final maxNetForBill = state.netAfterLineDiscountsCents;

    if (discountCents < 0 || discountCents > maxNetForBill) {
      return 'Bill discount cannot exceed ${Money.format(maxNetForBill)}.';
    }

    final totalCombined = state.lineDiscountsCents + discountCents;
    final maxAllowedTotal = ((gross * maxPct) / 100.0).round();
    if (totalCombined > maxAllowedTotal) {
      return 'Total discount cannot exceed ${maxPct.toStringAsFixed(0)}% of subtotal (${Money.format(maxAllowedTotal)}).';
    }

    state = state.copyWith(billDiscountCents: discountCents);
    return null;
  }

  void removeLine(String itemId) {
    final updated = state.lines.where((l) => l.item.id != itemId).toList();
    final netAfter = updated.fold<int>(0, (sum, l) => sum + l.netCents);
    final clampedBillDisc =
        state.billDiscountCents > netAfter ? netAfter : state.billDiscountCents;
    state = state.copyWith(
      lines: updated,
      billDiscountCents: clampedBillDisc,
    );
  }

  void selectCustomer(Customer? customer) {
    if (customer == null) {
      state = state.copyWith(clearCustomer: true);
    } else {
      state = state.copyWith(customer: customer);
    }
  }

  void clearCart() {
    state = CartState(clientId: _uuid.v4());
  }

  CompletedSale _record(CompletedSale completed, Customer? customer) {
    ref.read(salesHistoryProvider.notifier).add(
          SaleRecord(
            completed: completed,
            soldAt: DateTime.now(),
            customer: customer,
          ),
        );
    return completed;
  }

  Future<CompletedSale> submitSale(List<PaymentEntry> payments) async {
    state = state.copyWith(isSubmitting: true);
    final billedLines = [...state.lines];
    final billedDisc = state.billDiscountCents;
    final billedPayments = [...payments];
    final billedCustomer = state.customer;
    try {
      final auth = ref.read(authProvider);
      if (auth.isDemo) {
        final business = auth.business!;
        final totals = state.computeTotals(business);
        final creditCents = payments
            .where((p) => p.method == PaymentMethod.credit)
            .fold<int>(0, (s, p) => s + p.amountCents);
        final receivedCents = payments
            .where((p) => p.method != PaymentMethod.credit)
            .fold<int>(0, (s, p) => s + p.amountCents);
        final changeCents = receivedCents > totals.totalCents
            ? receivedCents - totals.totalCents
            : 0;
        final demoRes = SaleResponse(
          id: state.clientId,
          receiptNo:
              'BILL-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}',
          taxInvoiceNo: business.vatRegistered ? 'TAX-0001' : null,
          shareToken: null,
          total: totals.totalCents,
          vatTotal: totals.vatCents,
          received: receivedCents,
          changeGiven: changeCents,
          credit: creditCents,
        );
        final lowStock =
            ref.read(itemsProvider.notifier).decrementStockForSale(billedLines);
        clearCart();
        return _record(
          CompletedSale(
            sale: demoRes,
            lines: billedLines,
            lowStockItems: lowStock,
            billDiscountCents: billedDisc,
            payments: billedPayments,
          ),
          billedCustomer,
        );
      }

      final api = ref.read(apiClientProvider);
      final res = await api.createSale(
        clientId: state.clientId,
        customerId: state.customer?.id,
        billDiscountCents: billedDisc,
        lines: billedLines,
        payments: billedPayments,
        soldAtUtc: DateTime.now().toUtc(),
      );
      final lowStock =
          ref.read(itemsProvider.notifier).decrementStockForSale(billedLines);
      // Clear cart and rotate client_id for the next sale, then refresh stock.
      clearCart();
      ref.read(itemsProvider.notifier).loadItems();
      return _record(
        CompletedSale(
          sale: res,
          lines: billedLines,
          lowStockItems: lowStock,
          billDiscountCents: billedDisc,
          payments: billedPayments,
        ),
        billedCustomer,
      );
    } catch (e) {
      // Keep the same clientId on failure so retries are idempotent.
      state = state.copyWith(isSubmitting: false);
      rethrow;
    }
  }
}
