import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/models.dart';
import '../core/money.dart';
import '../providers/auth_provider.dart';
import '../providers/items_provider.dart';
import '../core/app_theme.dart';
import '../widgets/barcode_scanner_sheet.dart';
import '../widgets/ui_kit.dart';

class ScanStockScreen extends ConsumerStatefulWidget {
  const ScanStockScreen({super.key});

  @override
  ConsumerState<ScanStockScreen> createState() => _ScanStockScreenState();
}

class _ScanStockScreenState extends ConsumerState<ScanStockScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _lookupBusy = false;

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

  Future<void> _scanAndLookup() async {
    final code = await showBarcodeScannerSheet(
      context,
      title: 'Scan Item Barcode',
    );
    if (code == null || code.isEmpty || !mounted) return;

    final isDemo = ref.read(authProvider).isDemo;
    if (isDemo) {
      final existing = ref
          .read(itemsProvider)
          .items
          .where((i) => i.barcode == code)
          .firstOrNull;
      if (existing != null) {
        _showItemActionsSheet(existing);
      } else {
        _showSnack('New barcode $code — create item below.');
        _openItemFormDialog(initialBarcode: code);
      }
      return;
    }

    setState(() => _lookupBusy = true);
    try {
      final api = ref.read(apiClientProvider);
      final existing = await api.getItemByBarcode(code);
      if (!mounted) return;
      setState(() => _lookupBusy = false);

      if (existing != null) {
        ref.read(itemsProvider.notifier).upsertLocalItem(existing);
        _showItemActionsSheet(existing);
      } else {
        _showSnack('New barcode $code — create item below.');
        _openItemFormDialog(initialBarcode: code);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _lookupBusy = false);
      _showSnack(e.message, isError: true);
    } catch (e) {
      if (mounted) setState(() => _lookupBusy = false);
      _showSnack(e.toString(), isError: true);
    }
  }

  void _showItemActionsSheet(Item item) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    Chip(
                      label: Text('Sell: ${Money.format(item.price)}'),
                    ),
                    Chip(
                      label: Text('Cost: ${Money.format(item.cost)}'),
                    ),
                    Chip(
                      label: Text(
                        'Stock: ${QtyHelper.format(item.stockQty)} ${item.unit}',
                      ),
                    ),
                    if (item.barcode.isNotEmpty)
                      Chip(label: Text('Barcode: ${item.barcode}')),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _openReceiveStockDialog(item);
                        },
                        icon: const Icon(Icons.add_box_outlined),
                        label: const Text('Receive Stock'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          _openItemFormDialog(existing: item);
                        },
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit Item'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openReceiveStockDialog(Item item) async {
    final qtyController = TextEditingController(text: '1');
    final costController = TextEditingController(
      text: Money.toInputText(item.cost),
    );
    final noteController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    bool saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text('Receive Stock • ${item.name}'),
              content: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: qtyController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Quantity (${item.unit})',
                        ),
                        validator: (v) =>
                            QtyHelper.parse(v ?? '') == null
                                ? 'Enter a valid positive quantity'
                                : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: costController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Unit Cost (Rs.)',
                        ),
                        validator: (v) =>
                            Money.parseRupeesToCents(v ?? '') == null
                                ? 'Enter valid cost'
                                : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: noteController,
                        decoration: const InputDecoration(
                          labelText: 'Note (optional)',
                          hintText: 'Supplier delivery',
                        ),
                      ),
                    ],
                  ),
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
                            final qty = QtyHelper.parse(qtyController.text)!;
                            final costCents = Money.parseRupeesToCents(
                              costController.text,
                            )!;
                            final isDemo = ref.read(authProvider).isDemo;
                            final Item updated;
                            if (isDemo) {
                              updated = Item(
                                id: item.id,
                                name: item.name,
                                price: item.price,
                                cost: costCents,
                                barcode: item.barcode,
                                sku: item.sku,
                                category: item.category,
                                unit: item.unit,
                                stockQty: QtyHelper.round3(item.stockQty + qty),
                                reorderLevel: item.reorderLevel,
                                taxable: item.taxable,
                              );
                            } else {
                              updated = await ref
                                  .read(apiClientProvider)
                                  .receiveStock(
                                    itemId: item.id,
                                    qty: qty,
                                    costCents: costCents,
                                    note: noteController.text,
                                  );
                            }
                            ref
                                .read(itemsProvider.notifier)
                                .upsertLocalItem(updated);
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            _showSnack(
                              'Received stock. New qty: ${QtyHelper.format(updated.stockQty)} ${updated.unit}',
                            );
                          } on ApiException catch (e) {
                            setDialogState(() => saving = false);
                            _showSnack(e.message, isError: true);
                          }
                        },
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _openItemFormDialog({
    Item? existing,
    String initialBarcode = '',
  }) async {
    final isEdit = existing != null;
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final priceCtrl = TextEditingController(
      text: existing != null ? Money.toInputText(existing.price) : '',
    );
    final costCtrl = TextEditingController(
      text: existing != null ? Money.toInputText(existing.cost) : '0.00',
    );
    final barcodeCtrl = TextEditingController(
      text: existing?.barcode ?? initialBarcode,
    );
    final skuCtrl = TextEditingController(text: existing?.sku ?? '');
    final categoryCtrl = TextEditingController(text: existing?.category ?? '');
    final reorderCtrl = TextEditingController(
      text: QtyHelper.format(existing?.reorderLevel ?? 5),
    );
    final openingCtrl = TextEditingController(text: '0');
    String unit = QtyHelper.supportedUnits.contains(existing?.unit)
        ? existing!.unit
        : 'pcs';
    bool taxable = existing?.taxable ?? true;
    final formKey = GlobalKey<FormState>();
    bool saving = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: Text(isEdit ? 'Edit Item' : 'New Item'),
              content: SizedBox(
                width: 420,
                child: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextFormField(
                          controller: nameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Item Name *',
                          ),
                          validator: (v) => v == null || v.trim().isEmpty
                              ? 'Name is required'
                              : null,
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: priceCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  labelText: 'Sell Price (Rs.) *',
                                ),
                                validator: (v) => Money.parseRupeesToCents(
                                          v ?? '',
                                          allowZero: false,
                                        ) ==
                                        null
                                    ? 'Invalid price'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: costCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  labelText: 'Cost (Rs.)',
                                ),
                                validator: (v) =>
                                    Money.parseRupeesToCents(v ?? '') == null
                                        ? 'Invalid cost'
                                        : null,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          controller: barcodeCtrl,
                          decoration: InputDecoration(
                            labelText: 'Barcode',
                            suffixIcon: IconButton(
                              tooltip: 'Scan',
                              icon: const Icon(Icons.qr_code_scanner),
                              onPressed: () async {
                                final scanned = await showBarcodeScannerSheet(
                                  ctx,
                                  title: 'Scan Barcode',
                                );
                                if (scanned != null && scanned.isNotEmpty) {
                                  barcodeCtrl.text = scanned;
                                }
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: unit,
                                decoration: const InputDecoration(
                                  labelText: 'Unit',
                                ),
                                items: QtyHelper.supportedUnits
                                    .map(
                                      (u) => DropdownMenuItem(
                                        value: u,
                                        child: Text(u),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) {
                                  if (val != null) {
                                    setDialogState(() => unit = val);
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: reorderCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: const InputDecoration(
                                  labelText: 'Reorder Level',
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: categoryCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Category',
                                ),
                              ),
                            ),
                            if (!isEdit) ...[
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextFormField(
                                  controller: openingCtrl,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                                  decoration: const InputDecoration(
                                    labelText: 'Opening Stock',
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (!isEdit) ...[
                          const SizedBox(height: 10),
                          TextFormField(
                            controller: skuCtrl,
                            decoration: const InputDecoration(
                              labelText: 'SKU (optional)',
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('VAT Taxable'),
                          value: taxable,
                          onChanged: (v) => setDialogState(() => taxable = v),
                        ),
                      ],
                    ),
                  ),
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
                            final api = ref.read(apiClientProvider);
                            final priceCents =
                                Money.parseRupeesToCents(priceCtrl.text)!;
                            final costCents =
                                Money.parseRupeesToCents(costCtrl.text) ?? 0;
                            final reorder =
                                double.tryParse(reorderCtrl.text.trim()) ?? 5;

                            final isDemo = ref.read(authProvider).isDemo;
                            final Item saved;
                            if (isDemo) {
                              final opening = isEdit
                                  ? existing.stockQty
                                  : QtyHelper.round3(
                                      double.tryParse(openingCtrl.text.trim()) ??
                                          0,
                                    );
                              saved = Item(
                                id: isEdit
                                    ? existing.id
                                    : 'demo-${DateTime.now().millisecondsSinceEpoch}',
                                name: nameCtrl.text.trim(),
                                price: priceCents,
                                cost: costCents,
                                barcode: barcodeCtrl.text.trim(),
                                sku: isEdit ? existing.sku : skuCtrl.text.trim(),
                                category: categoryCtrl.text.trim(),
                                unit: unit,
                                stockQty: opening,
                                reorderLevel: QtyHelper.round3(reorder),
                                taxable: taxable,
                              );
                            } else if (isEdit) {
                              saved = await api.updateItem(
                                existing.id,
                                name: nameCtrl.text,
                                priceCents: priceCents,
                                costCents: costCents,
                                barcode: barcodeCtrl.text,
                                category: categoryCtrl.text,
                                unit: unit,
                                reorderLevel: QtyHelper.round3(reorder),
                                taxable: taxable,
                              );
                            } else {
                              final opening =
                                  double.tryParse(openingCtrl.text.trim()) ?? 0;
                              saved = await api.createItem(
                                name: nameCtrl.text,
                                priceCents: priceCents,
                                costCents: costCents,
                                barcode: barcodeCtrl.text,
                                sku: skuCtrl.text,
                                category: categoryCtrl.text,
                                unit: unit,
                                reorderLevel: QtyHelper.round3(reorder),
                                openingStock: QtyHelper.round3(opening),
                                taxable: taxable,
                              );
                            }
                            ref
                                .read(itemsProvider.notifier)
                                .upsertLocalItem(saved);
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            _showSnack(
                              isEdit
                                  ? 'Updated ${saved.name}'
                                  : 'Created ${saved.name}',
                            );
                          } on ApiException catch (e) {
                            setDialogState(() => saving = false);
                            _showSnack(e.message, isError: true);
                          }
                        },
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(isEdit ? 'Save Changes' : 'Create Item'),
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
    final query = _searchController.text.trim().toLowerCase();
    final filtered = query.isEmpty
        ? itemsState.items
        : itemsState.items.where((item) {
            return item.name.toLowerCase().contains(query) ||
                item.barcode.toLowerCase().contains(query) ||
                item.sku.toLowerCase().contains(query) ||
                item.category.toLowerCase().contains(query);
          }).toList();
    final lowCount = itemsState.items.where((i) => i.isLowStock).length;
    final stockValue = itemsState.items.fold<int>(
      0,
      (s, i) => s + (i.cost * (i.stockQty < 0 ? 0 : i.stockQty)).round(),
    );

    return RefreshIndicator(
      onRefresh: () => ref.read(itemsProvider.notifier).loadItems(),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: GradientStatsCard(
                title: 'Inventory Overview',
                subtitle: 'Scan barcodes to add or restock items',
                stats: [
                  StatData(
                    icon: Icons.inventory_2_rounded,
                    label: 'Items',
                    value: '${itemsState.items.length}',
                  ),
                  StatData(
                    icon: Icons.warning_amber_rounded,
                    label: 'Low stock',
                    value: '$lowCount',
                  ),
                  StatData(
                    icon: Icons.account_balance_wallet_rounded,
                    label: 'Stock value',
                    value: Money.compact(stockValue),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: SearchField(
                      controller: _searchController,
                      hint: 'Search items, barcode, SKU...',
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 10),
                  GradientIconButton(
                    icon: Icons.qr_code_scanner_rounded,
                    tooltip: 'Scan barcode',
                    busy: _lookupBusy,
                    onPressed: _scanAndLookup,
                  ),
                  const SizedBox(width: 8),
                  SoftIconButton(
                    icon: Icons.add_rounded,
                    tooltip: 'Add item',
                    onPressed: () => _openItemFormDialog(),
                  ),
                ],
              ),
            ),
          ),
          if (itemsState.error != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text(
                  itemsState.error!,
                  style: const TextStyle(color: AppColors.danger),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 16, 10),
              child: SectionHeader(title: 'Products', count: filtered.length),
            ),
          ),
          if (itemsState.isLoading && itemsState.items.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            )
          else if (filtered.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.inventory_2_outlined,
                title: 'No items found',
                subtitle: 'Scan a barcode or tap + to add a new product.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.separated(
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final item = filtered[index];
                  return ItemCard(
                    item: item,
                    showCost: true,
                    onTap: () => _showItemActionsSheet(item),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
