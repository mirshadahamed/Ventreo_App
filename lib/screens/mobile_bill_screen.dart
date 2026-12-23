import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/money.dart';
import '../core/printer_service.dart';
import '../providers/auth_provider.dart';
import '../providers/cart_provider.dart';
import '../providers/items_provider.dart';
import '../widgets/barcode_scanner_sheet.dart';
import '../widgets/bluetooth_printer_sheet.dart';
import '../widgets/ui_kit.dart';
import '../core/app_theme.dart';

class MobileBillScreen extends ConsumerStatefulWidget {
  const MobileBillScreen({super.key});

  @override
  ConsumerState<MobileBillScreen> createState() => _MobileBillScreenState();
}

class _MobileBillScreenState extends ConsumerState<MobileBillScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _scanBusy = false;
  String? _category;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  Future<void> _scanToCart() async {
    final code = await showBarcodeScannerSheet(
      context,
      title: 'Scan Item to Bill',
    );
    if (code == null || code.isEmpty || !mounted) return;

    final isDemo = ref.read(authProvider).isDemo;
    if (isDemo) {
      final item = ref
          .read(itemsProvider)
          .items
          .where((i) => i.barcode == code)
          .firstOrNull;
      if (item == null) {
        _showSnack('No item found for barcode $code', isError: true);
        return;
      }
      ref.read(cartProvider.notifier).addItem(item);
      _showSnack('Added ${item.name} to bill');
      return;
    }

    setState(() => _scanBusy = true);
    try {
      final item = await ref.read(apiClientProvider).getItemByBarcode(code);
      if (!mounted) return;
      setState(() => _scanBusy = false);

      if (item == null) {
        _showSnack('No item found for barcode $code', isError: true);
        return;
      }
      ref.read(cartProvider.notifier).addItem(item);
      _showSnack('Added ${item.name} to bill');
    } on ApiException catch (e) {
      if (mounted) setState(() => _scanBusy = false);
      _showSnack(e.message, isError: true);
    }
  }

  Future<void> _openCustomerPicker() async {
    final selected = await showModalBottomSheet<Customer?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const _CustomerPickerSheet(),
    );
    if (selected != null && mounted) {
      ref.read(cartProvider.notifier).selectCustomer(selected);
    }
  }

  Future<void> _openLineEditor(CartLine line) async {
    final qtyCtrl = TextEditingController(text: QtyHelper.format(line.qty));
    final discCtrl = TextEditingController(
      text: Money.toInputText(line.discountCents),
    );
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text(line.item.name),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Unit price: ${Money.format(line.item.price)} / ${line.item.unit}',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Quantity (${line.item.unit})',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: discCtrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Line Discount (Rs.)',
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorText!,
                      style: TextStyle(
                        color: Theme.of(ctx).colorScheme.error,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    ref.read(cartProvider.notifier).removeLine(line.item.id);
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('Remove'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final qty = QtyHelper.parse(qtyCtrl.text);
                    if (qty == null) {
                      setDialogState(
                        () => errorText = 'Enter a valid positive quantity.',
                      );
                      return;
                    }
                    final discCents =
                        Money.parseRupeesToCents(discCtrl.text) ?? -1;
                    if (discCents < 0) {
                      setDialogState(
                        () => errorText = 'Enter a valid discount amount.',
                      );
                      return;
                    }
                    final notifier = ref.read(cartProvider.notifier);
                    notifier.updateLineQty(line.item.id, qty);
                    final err =
                        notifier.updateLineDiscount(line.item.id, discCents);
                    if (err != null) {
                      setDialogState(() => errorText = err);
                      return;
                    }
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _openBillDiscountDialog() async {
    final cart = ref.read(cartProvider);
    final ctrl = TextEditingController(
      text: Money.toInputText(cart.billDiscountCents),
    );
    String? errorText;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Text('Bill Discount'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: ctrl,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Discount Amount (Rs.)',
                    ),
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorText!,
                      style: TextStyle(
                        color: Theme.of(ctx).colorScheme.error,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () {
                    final cents = Money.parseRupeesToCents(ctrl.text);
                    if (cents == null) {
                      setDialogState(
                        () => errorText = 'Enter a valid discount amount.',
                      );
                      return;
                    }
                    final err = ref
                        .read(cartProvider.notifier)
                        .updateBillDiscount(cents);
                    if (err != null) {
                      setDialogState(() => errorText = err);
                      return;
                    }
                    Navigator.of(ctx).pop();
                  },
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _openCartAndCheckoutSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _CartCheckoutSheet(
        onEditLine: _openLineEditor,
        onEditBillDiscount: _openBillDiscountDialog,
        onPickCustomer: _openCustomerPicker,
        onSaleCompleted: _showReceiptDialog,
      ),
    );
  }

  Future<void> _showReceiptDialog(
    CompletedSale completed,
    Customer? customer,
  ) async {
    final sale = completed.sale;
    final business = ref.read(authProvider).business!;
    final phoneCtrl = TextEditingController(text: customer?.phone ?? '');
    final timestamp = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());

    // Show immediate stock-decrement / low-stock notification banner.
    final stockSummary = completed.lines
        .map((l) => '${l.item.name} (-${QtyHelper.format(l.qty)} ${l.item.unit})')
        .join(', ');
    if (completed.lowStockItems.isNotEmpty) {
      final lowNames = completed.lowStockItems
          .map((i) => '${i.name} (${QtyHelper.format(i.stockQty)} ${i.unit} left)')
          .join(', ');
      _showSnack('Low stock alert: $lowNames', isError: true);
    } else {
      _showSnack('Stock updated: $stockSummary');
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return Consumer(
          builder: (ctx, dialogRef, _) {
            final printer = dialogRef.watch(printerProvider);
            return AlertDialog(
              icon: const Icon(
                Icons.check_circle,
                color: Color(0xFF10B981),
                size: 44,
              ),
              title: const Text('Sale Completed'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: completed.lowStockItems.isNotEmpty
                            ? Theme.of(ctx).colorScheme.errorContainer
                            : const Color(0xFF10B981).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Stock decreased: $stockSummary',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (completed.lowStockItems.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Low stock: ${completed.lowStockItems.map((i) => '${i.name} (${QtyHelper.format(i.stockQty)} ${i.unit})').join(', ')}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Theme.of(ctx).colorScheme.error,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    _ReceiptRow('Receipt No', sale.receiptNo),
                    if (sale.taxInvoiceNo != null &&
                        sale.taxInvoiceNo!.isNotEmpty)
                      _ReceiptRow('Tax Invoice', sale.taxInvoiceNo!),
                    _ReceiptRow('Total', Money.format(sale.total)),
                    if (sale.vatTotal > 0)
                      _ReceiptRow('VAT Included', Money.format(sale.vatTotal)),
                    _ReceiptRow('Received', Money.format(sale.received)),
                    if (sale.changeGiven > 0)
                      _ReceiptRow('Change', Money.format(sale.changeGiven)),
                    if (sale.credit > 0)
                      _ReceiptRow('Credit', Money.format(sale.credit)),
                    const SizedBox(height: 14),
                    TextField(
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Customer WhatsApp (077... or 94...)',
                        isDense: true,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                OutlinedButton.icon(
                  onPressed: printer.isPrinting
                      ? null
                      : () async {
                          if (!printer.isConnected) {
                            final connected =
                                await showBluetoothPrinterSheet(ctx);
                            if (connected != true || !ctx.mounted) return;
                          }
                          final ok = await dialogRef
                              .read(printerProvider.notifier)
                              .printSaleReceipt(
                                business: business,
                                sale: sale,
                                lines: completed.lines,
                                customer: customer,
                              );
                          if (!mounted) return;
                          if (ok) {
                            _showSnack('Receipt sent to Bluetooth printer.');
                          } else {
                            final err =
                                dialogRef.read(printerProvider).error ??
                                    'Failed to print receipt.';
                            _showSnack(err, isError: true);
                          }
                        },
                  icon: printer.isPrinting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.print),
                  label: Text(
                    printer.isConnected ? 'Print Bill' : 'Connect & Print',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final normalized =
                        normalizeSriLankaPhoneForWhatsApp(phoneCtrl.text);
                    if (normalized == null) {
                      _showSnack('Enter a valid Sri Lankan phone number.',
                          isError: true);
                      return;
                    }
                    final lines = <String>[
                      '*${business.name}*',
                      'Receipt: ${sale.receiptNo}',
                      if (sale.taxInvoiceNo != null &&
                          sale.taxInvoiceNo!.isNotEmpty)
                        'Tax Invoice: ${sale.taxInvoiceNo}',
                      'Date: $timestamp',
                      'Total: ${Money.format(sale.total)}',
                      if (sale.vatTotal > 0)
                        'VAT: ${Money.format(sale.vatTotal)}',
                      'Paid: ${Money.format(sale.received)}',
                      if (sale.changeGiven > 0)
                        'Change: ${Money.format(sale.changeGiven)}',
                      if (sale.credit > 0)
                        'Credit: ${Money.format(sale.credit)}',
                      if (business.receiptFooter.isNotEmpty)
                        business.receiptFooter,
                    ].join('\n');

                    final uri = Uri.parse(
                      'https://wa.me/$normalized?text=${Uri.encodeComponent(lines)}',
                    );
                    final launched = await launchUrl(
                      uri,
                      mode: LaunchMode.externalApplication,
                    );
                    if (!launched && mounted) {
                      _showSnack('Could not open WhatsApp.', isError: true);
                    }
                  },
                  icon: const Icon(Icons.share),
                  label: const Text('WhatsApp'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Done'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final itemsState = ref.watch(itemsProvider);
    final cart = ref.watch(cartProvider);
    final business = ref.watch(authProvider).business!;
    final totals = cart.computeTotals(business);

    final categories = <String>{
      for (final i in itemsState.items)
        if (i.category.isNotEmpty) i.category,
    }.toList()
      ..sort();

    final query = _searchController.text.trim().toLowerCase();
    final filtered = itemsState.items.where((item) {
      final matchesCategory = _category == null || item.category == _category;
      final matchesQuery = query.isEmpty ||
          item.name.toLowerCase().contains(query) ||
          item.barcode.toLowerCase().contains(query) ||
          item.sku.toLowerCase().contains(query);
      return matchesCategory && matchesQuery;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: SearchField(
                  controller: _searchController,
                  hint: 'Search items or barcode...',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              GradientIconButton(
                icon: Icons.qr_code_scanner_rounded,
                tooltip: 'Scan to bill',
                busy: _scanBusy,
                onPressed: _scanToCart,
              ),
            ],
          ),
        ),
        if (categories.isNotEmpty)
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                PillChip(
                  label: 'All',
                  selected: _category == null,
                  onTap: () => setState(() => _category = null),
                ),
                for (final c in categories)
                  PillChip(
                    label: c,
                    selected: _category == c,
                    onTap: () => setState(() => _category = c),
                  ),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.read(itemsProvider.notifier).loadItems(),
            child: itemsState.isLoading && itemsState.items.isEmpty
                ? const Center(child: CircularProgressIndicator())
                : filtered.isEmpty
                    ? ListView(
                        children: const [
                          SizedBox(height: 40),
                          EmptyState(
                            icon: Icons.search_off_rounded,
                            title: 'No items match',
                            subtitle: 'Try another search or category.',
                          ),
                        ],
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) {
                          final item = filtered[index];
                          final inCart = cart.lines
                              .where((l) => l.item.id == item.id)
                              .firstOrNull;
                          return ItemCard(
                            item: item,
                            cartQty: inCart?.qty,
                            showAddHint: true,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              ref.read(cartProvider.notifier).addItem(item);
                            },
                          );
                        },
                      ),
          ),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          transitionBuilder: (child, anim) => SizeTransition(
            sizeFactor: anim,
            child: FadeTransition(opacity: anim, child: child),
          ),
          child: cart.isEmpty
              ? const SizedBox.shrink()
              : SafeArea(
                  key: const ValueKey('cart-bar'),
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: _CartBar(
                      itemCount: cart.lines.length,
                      customerName: cart.customer?.name,
                      totalCents: totals.totalCents,
                      onTap: _openCartAndCheckoutSheet,
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class _CartBar extends StatelessWidget {
  const _CartBar({
    required this.itemCount,
    required this.customerName,
    required this.totalCents,
    required this.onTap,
  });

  final int itemCount;
  final String? customerName;
  final int totalCents;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: AppColors.brand,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.40),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.shopping_bag_rounded,
                        color: Colors.white,
                      ),
                    ),
                    Positioned(
                      right: -6,
                      top: -6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.warning,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: Text(
                          '$itemCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        customerName ?? 'Walk-in customer',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8),
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        Money.format(totalCents),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Pay',
                        style: TextStyle(
                          color: AppColors.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      SizedBox(width: 4),
                      Icon(
                        Icons.arrow_forward_rounded,
                        size: 18,
                        color: AppColors.primary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CartCheckoutSheet extends ConsumerStatefulWidget {
  const _CartCheckoutSheet({
    required this.onEditLine,
    required this.onEditBillDiscount,
    required this.onPickCustomer,
    required this.onSaleCompleted,
  });

  final Future<void> Function(CartLine line) onEditLine;
  final Future<void> Function() onEditBillDiscount;
  final Future<void> Function() onPickCustomer;
  final Future<void> Function(CompletedSale completed, Customer? customer)
      onSaleCompleted;

  @override
  ConsumerState<_CartCheckoutSheet> createState() => _CartCheckoutSheetState();
}

class _CartCheckoutSheetState extends ConsumerState<_CartCheckoutSheet> {
  PaymentMethod _method = PaymentMethod.cash;
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _refCtrl = TextEditingController();
  final List<PaymentEntry> _payments = [];
  bool _initializedAmount = false;

  @override
  void dispose() {
    _amountCtrl.dispose();
    _refCtrl.dispose();
    super.dispose();
  }

  void _showError(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: Theme.of(context).colorScheme.error,
      ),
    );
  }

  Future<void> _submitSale(int totalCents) async {
    final cart = ref.read(cartProvider);
    final payments = [..._payments];

    // If user hasn't added split payments explicitly, use the active input.
    if (payments.isEmpty) {
      final cents = Money.parseRupeesToCents(_amountCtrl.text, allowZero: false);
      if (cents == null) {
        _showError('Enter a valid payment amount.');
        return;
      }
      payments.add(
        PaymentEntry(
          method: _method,
          amountCents: cents,
          reference: _refCtrl.text.trim(),
        ),
      );
    }

    final hasCredit = payments.any((p) => p.method == PaymentMethod.credit);
    if (hasCredit && cart.customer == null) {
      _showError('Select a customer for Credit billing.');
      return;
    }

    final nonCashSum = payments
        .where((p) => p.method != PaymentMethod.cash)
        .fold<int>(0, (s, p) => s + p.amountCents);
    final totalPaid = payments.fold<int>(0, (s, p) => s + p.amountCents);

    if (nonCashSum > totalCents) {
      _showError('Non-cash payments cannot exceed bill total.');
      return;
    }
    if (totalPaid < totalCents) {
      _showError(
        'Payment is short by ${Money.format(totalCents - totalPaid)}.',
      );
      return;
    }

    final customer = cart.customer;
    try {
      final res = await ref.read(cartProvider.notifier).submitSale(payments);
      if (!mounted) return;
      Navigator.of(context).pop();
      await widget.onSaleCompleted(res, customer);
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider);
    final business = ref.watch(authProvider).business!;
    final totals = cart.computeTotals(business);

    if (!_initializedAmount) {
      _amountCtrl.text = Money.toInputText(totals.totalCents);
      _initializedAmount = true;
    }

    final splitPaid = _payments.fold<int>(0, (s, p) => s + p.amountCents);
    final remaining = (totals.totalCents - splitPaid).clamp(0, totals.totalCents);
    final typedCents = Money.parseRupeesToCents(_amountCtrl.text) ?? 0;
    final previewTotalPaid = _payments.isEmpty ? typedCents : splitPaid;
    final previewChange = previewTotalPaid > totals.totalCents &&
            (_payments.any((p) => p.method == PaymentMethod.cash) ||
                (_payments.isEmpty && _method == PaymentMethod.cash))
        ? previewTotalPaid - totals.totalCents
        : 0;

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: DraggableScrollableSheet(
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        expand: false,
        builder: (ctx, scrollController) {
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Current Bill',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        ref.read(cartProvider.notifier).clearCart();
                        Navigator.of(context).pop();
                      },
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.person_outline),
                      title: Text(
                        cart.customer?.name ?? 'Walk-in Customer',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: cart.customer != null
                          ? Text(
                              'Balance: ${Money.format(cart.customer!.balance)}',
                            )
                          : const Text('Tap to select customer (required for credit)'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (cart.customer != null)
                            IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () => ref
                                  .read(cartProvider.notifier)
                                  .selectCustomer(null),
                            ),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                      onTap: widget.onPickCustomer,
                    ),
                    const Divider(),
                    ...cart.lines.map((line) {
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        onTap: () => widget.onEditLine(line),
                        title: Text(
                          line.item.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${QtyHelper.format(line.qty)} ${line.item.unit} × ${Money.format(line.item.price)}'
                          '${line.discountCents > 0 ? ' • Disc -${Money.format(line.discountCents)}' : ''}',
                        ),
                        trailing: Text(
                          Money.format(line.netCents),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      );
                    }),
                    const Divider(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Bill Discount'),
                        TextButton(
                          onPressed: widget.onEditBillDiscount,
                          child: Text(
                            cart.billDiscountCents > 0
                                ? '-${Money.format(cart.billDiscountCents)}'
                                : 'Add Discount',
                          ),
                        ),
                      ],
                    ),
                    if (business.vatRegistered) ...[
                      _ReceiptRow('Ex-VAT', Money.format(totals.exVatCents)),
                      _ReceiptRow('VAT', Money.format(totals.vatCents)),
                    ],
                    _ReceiptRow(
                      'Total',
                      Money.format(totals.totalCents),
                      bold: true,
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Payment Method',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: PaymentMethod.values.map((m) {
                        return ChoiceChip(
                          label: Text(m.label),
                          selected: _method == m,
                          onSelected: (_) {
                            setState(() => _method = m);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _amountCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'Amount (Rs.)',
                              isDense: true,
                              suffixIcon: IconButton(
                                tooltip: 'Fill remaining',
                                icon: const Icon(Icons.done_all),
                                onPressed: () {
                                  _amountCtrl.text =
                                      Money.toInputText(remaining);
                                  setState(() {});
                                },
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () {
                            final cents = Money.parseRupeesToCents(
                              _amountCtrl.text,
                              allowZero: false,
                            );
                            if (cents == null) return;
                            setState(() {
                              _payments.add(
                                PaymentEntry(
                                  method: _method,
                                  amountCents: cents,
                                  reference: _refCtrl.text.trim(),
                                ),
                              );
                              final newSplit = _payments.fold<int>(
                                0,
                                (s, p) => s + p.amountCents,
                              );
                              final rem = (totals.totalCents - newSplit)
                                  .clamp(0, totals.totalCents);
                              _amountCtrl.text = Money.toInputText(rem);
                              _refCtrl.clear();
                            });
                          },
                          child: const Text('+ Split'),
                        ),
                      ],
                    ),
                    if (_method != PaymentMethod.cash) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _refCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Reference (optional)',
                          isDense: true,
                        ),
                      ),
                    ],
                    if (_payments.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        children: _payments.asMap().entries.map((entry) {
                          final p = entry.value;
                          return Chip(
                            label: Text(
                              '${p.method.label}: ${Money.format(p.amountCents)}',
                            ),
                            onDeleted: () {
                              setState(() => _payments.removeAt(entry.key));
                            },
                          );
                        }).toList(),
                      ),
                    ],
                    if (previewChange > 0) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Change Due: ${Money.format(previewChange)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF10B981),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: cart.isSubmitting
                          ? null
                          : () => _submitSale(totals.totalCents),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      child: cart.isSubmitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              'Complete Sale • ${Money.format(totals.totalCents)}',
                              style: const TextStyle(fontSize: 16),
                            ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _CustomerPickerSheet extends ConsumerStatefulWidget {
  const _CustomerPickerSheet();

  @override
  ConsumerState<_CustomerPickerSheet> createState() =>
      _CustomerPickerSheetState();
}

class _CustomerPickerSheetState extends ConsumerState<_CustomerPickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<Customer> _customers = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load([String q = '']) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await ref.read(apiClientProvider).getCustomers(q: q);
      if (mounted) {
        setState(() {
          _customers = list;
          _loading = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          _loading = false;
        });
      }
    }
  }

  Future<void> _createQuickCustomer() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    bool saving = false;

    final created = await showDialog<Customer>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Text('New Customer'),
              content: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Customer Name *',
                      ),
                      validator: (v) => v == null || v.trim().isEmpty
                          ? 'Name is required'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Phone (optional)',
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          setDialogState(() => saving = true);
                          try {
                            final c = await ref
                                .read(apiClientProvider)
                                .createCustomer(
                                  name: nameCtrl.text,
                                  phone: phoneCtrl.text,
                                );
                            if (ctx.mounted) Navigator.of(ctx).pop(c);
                          } on ApiException catch (e) {
                            setDialogState(() => saving = false);
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text(e.message)),
                              );
                            }
                          }
                        },
                  child: const Text('Create'),
                ),
              ],
            );
          },
        );
      },
    );

    if (created != null && mounted) {
      Navigator.of(context).pop(created);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Select Customer',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton.icon(
                  onPressed: _createQuickCustomer,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('New'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (v) => _load(v),
              decoration: const InputDecoration(
                hintText: 'Search name or phone...',
                prefixIcon: Icon(Icons.search),
                isDense: true,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!))
                    : _customers.isEmpty
                        ? const Center(child: Text('No customers found.'))
                        : ListView.separated(
                            itemCount: _customers.length,
                            separatorBuilder: (_, _) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final c = _customers[index];
                              return ListTile(
                                title: Text(c.name),
                                subtitle: Text(
                                  [
                                    if (c.phone.isNotEmpty) c.phone,
                                    'Bal: ${Money.format(c.balance)}',
                                    if (c.creditLimit > 0)
                                      'Limit: ${Money.format(c.creditLimit)}',
                                  ].join(' • '),
                                ),
                                onTap: () => Navigator.of(context).pop(c),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}

class _ReceiptRow extends StatelessWidget {
  const _ReceiptRow(this.label, this.value, {this.bold = false});

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
      fontSize: bold ? 16 : 14,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: style),
          Text(value, style: style),
        ],
      ),
    );
  }
}
