import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../core/app_theme.dart';
import '../core/models.dart';
import '../core/money.dart';
import '../core/receipt_pdf_service.dart';
import '../providers/auth_provider.dart';
import '../providers/sales_history_provider.dart';
import '../widgets/ui_kit.dart';

String _paymentSummary(SaleRecord r) {
  final methods = r.completed.payments.map((p) => p.method.label).toSet();
  return methods.isEmpty ? 'Cash' : methods.join(' + ');
}

/// List of bills completed on this device.
class TransactionsScreen extends ConsumerWidget {
  const TransactionsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final records = ref.watch(salesHistoryProvider);
    if (records.isEmpty) {
      return const EmptyState(
        icon: Icons.receipt_long_outlined,
        title: 'No transactions yet',
        subtitle: 'Completed bills will appear here.',
      );
    }
    final total = records.fold<int>(0, (s, r) => s + r.completed.sale.total);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Row(
          children: [
            SectionHeader(title: 'Recent bills', count: records.length),
            const Spacer(),
            Text(
              Money.format(total),
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                color: AppColors.primaryDeep,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final r in records) ...[
          _TransactionCard(record: r),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _TransactionCard extends ConsumerWidget {
  const _TransactionCard({required this.record});

  final SaleRecord record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sale = record.completed.sale;
    final itemCount = record.completed.lines.length;
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: AppColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showDetails(context, ref),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.receipt_long_rounded,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sale.receiptNo,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${DateFormat('dd MMM, hh:mm a').format(record.soldAt)} • $itemCount item${itemCount == 1 ? '' : 's'}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.muted,
                      ),
                    ),
                    Text(
                      '${record.customer?.name ?? 'Walk-in'} • ${_paymentSummary(record)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                Money.format(sale.total),
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                  color: AppColors.primaryDeep,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showDetails(BuildContext context, WidgetRef ref) {
    final auth = ref.read(authProvider);
    final business = auth.business!;
    final cashier = auth.user?.name ?? 'Cashier';
    final c = record.completed;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  c.sale.receiptNo,
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  DateFormat('EEEE, d MMM yyyy • hh:mm a')
                      .format(record.soldAt),
                  style: const TextStyle(color: AppColors.muted),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.35,
                  ),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final l in c.lines)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${l.item.name}\n${QtyHelper.format(l.qty)} × ${Money.format(l.item.price)}',
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                              Text(
                                Money.format(l.netCents),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 20),
                _row('Gross total', Money.format(c.grossSubtotalCents)),
                if (c.totalDiscountCents > 0)
                  _row('Discount', '-${Money.format(c.totalDiscountCents)}'),
                if (c.sale.vatTotal > 0)
                  _row('VAT', Money.format(c.sale.vatTotal)),
                _row('Net total', Money.format(c.sale.total), bold: true),
                _row('Paid (${_paymentSummary(record)})',
                    Money.format(c.sale.received)),
                if (c.sale.changeGiven > 0)
                  _row('Balance', Money.format(c.sale.changeGiven)),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => ReceiptPdfService.sharePdf(
                          business: business,
                          completed: c,
                          cashierName: cashier,
                          customer: record.customer,
                        ),
                        icon: const Icon(Icons.picture_as_pdf_outlined),
                        label: const Text('Share PDF'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => ReceiptPdfService.sendPdfToWhatsApp(
                          business: business,
                          completed: c,
                          cashierName: cashier,
                          normalizedCustomerPhone:
                              normalizeSriLankaPhoneForWhatsApp(
                            record.customer?.phone,
                          ),
                          customer: record.customer,
                        ),
                        icon: const Icon(Icons.chat_rounded),
                        label: const Text('WhatsApp'),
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

  Widget _row(String l, String r, {bool bold = false}) {
    final style = TextStyle(
      fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
      fontSize: bold ? 16 : 14,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(l, style: style), Text(r, style: style)],
      ),
    );
  }
}

/// Today's sales summary, payment mix and top-selling items.
class ReportsScreen extends ConsumerWidget {
  const ReportsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final all = ref.watch(salesHistoryProvider);
    final now = DateTime.now();
    final today = all
        .where((r) =>
            r.soldAt.year == now.year &&
            r.soldAt.month == now.month &&
            r.soldAt.day == now.day)
        .toList();

    final sales = today.fold<int>(0, (s, r) => s + r.completed.sale.total);
    final bills = today.length;
    final itemsSold = today.fold<double>(
      0,
      (s, r) => s + r.completed.lines.fold<double>(0, (a, l) => a + l.qty),
    );
    final vat = today.fold<int>(0, (s, r) => s + r.completed.sale.vatTotal);
    final discounts =
        today.fold<int>(0, (s, r) => s + r.completed.totalDiscountCents);
    final avg = bills == 0 ? 0 : (sales / bills).round();

    final byMethod = <PaymentMethod, int>{};
    for (final r in today) {
      var change = r.completed.sale.changeGiven;
      for (final p in r.completed.payments) {
        var amt = p.amountCents;
        if (p.method == PaymentMethod.cash && change > 0) {
          final deduct = change > amt ? amt : change;
          amt -= deduct;
          change -= deduct;
        }
        byMethod[p.method] = (byMethod[p.method] ?? 0) + amt;
      }
    }
    final methodTotal = byMethod.values.fold<int>(0, (s, v) => s + v);

    final topItems = <String, ({double qty, int amount})>{};
    for (final r in today) {
      for (final l in r.completed.lines) {
        final prev = topItems[l.item.name];
        topItems[l.item.name] = (
          qty: (prev?.qty ?? 0) + l.qty,
          amount: (prev?.amount ?? 0) + l.netCents,
        );
      }
    }
    final top = topItems.entries.toList()
      ..sort((a, b) => b.value.amount.compareTo(a.value.amount));

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        GradientStatsCard(
          title: "Today's Sales",
          subtitle: DateFormat('EEEE, d MMM yyyy').format(now),
          stats: [
            StatData(
              icon: Icons.payments_rounded,
              label: 'Sales',
              value: Money.compact(sales),
            ),
            StatData(
              icon: Icons.receipt_long_rounded,
              label: 'Bills',
              value: '$bills',
            ),
            StatData(
              icon: Icons.shopping_bag_rounded,
              label: 'Items sold',
              value: QtyHelper.format(itemsSold),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: _MiniStat('Avg. bill', Money.format(avg))),
            const SizedBox(width: 10),
            Expanded(child: _MiniStat('VAT', Money.format(vat))),
            const SizedBox(width: 10),
            Expanded(child: _MiniStat('Discounts', Money.format(discounts))),
          ],
        ),
        const SizedBox(height: 22),
        if (today.isEmpty)
          const EmptyState(
            icon: Icons.insights_outlined,
            title: 'No sales today yet',
            subtitle: 'Complete a bill to see live reports here.',
          )
        else ...[
          const SectionHeader(title: 'Payment methods'),
          const SizedBox(height: 10),
          _Panel(
            children: [
              for (final e in byMethod.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            e.key.label,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const Spacer(),
                          Text(
                            Money.format(e.value),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: methodTotal == 0 ? 0 : e.value / methodTotal,
                          minHeight: 8,
                          backgroundColor:
                              AppColors.primary.withValues(alpha: 0.12),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 22),
          const SectionHeader(title: 'Top selling items'),
          const SizedBox(height: 10),
          _Panel(
            children: [
              for (var i = 0; i < top.length && i < 5; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          gradient: i == 0 ? AppColors.brand : null,
                          color: i == 0
                              ? null
                              : AppColors.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          '${i + 1}',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            color: i == 0 ? Colors.white : AppColors.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          top[i].key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      Text(
                        '× ${QtyHelper.format(top[i].value.qty)}   ',
                        style: const TextStyle(color: AppColors.muted),
                      ),
                      Text(
                        Money.format(top[i].value.amount),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14,
                color: AppColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(children: children),
    );
  }
}
