import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_theme.dart';
import '../core/printer_service.dart';
import '../providers/auth_provider.dart';
import '../widgets/bluetooth_printer_sheet.dart';
import '../widgets/product_widgets.dart';
import '../widgets/ui_kit.dart';
import 'mobile_bill_screen.dart';
import 'sales_screens.dart';
import 'scan_stock_screen.dart';

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _selectedIndex = 0;

  void _showAccountSheet() {
    final auth = ref.read(authProvider);
    final user = auth.user;
    final business = auth.business;
    if (user == null || business == null) return;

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
                  business.name,
                  style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 4),
                Text('${user.name} (${user.role.label}) • ${user.email}'),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(
                      Icons.chat_outlined,
                      size: 16,
                      color: Color(0xFF10B981),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Seller WhatsApp: ${business.sellerPhone}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _editReceiptProfileDialog(business);
                      },
                      child: const Text('Edit Receipt'),
                    ),
                  ],
                ),
                Text(
                  'Server: ${auth.baseUrl}',
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                if (business.vatRegistered) ...[
                  const SizedBox(height: 6),
                  Text(
                    'VAT ${(business.vatRateBps / 100).toStringAsFixed(2)}% '
                    '(${business.pricesIncludeVat ? 'Prices include VAT' : 'VAT added at checkout'})',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      ref.read(authProvider.notifier).logout();
                    },
                    icon: Icon(auth.isDemo ? Icons.login : Icons.logout),
                    label: Text(
                      auth.isDemo ? 'Connect to Server (Sign In)' : 'Sign Out',
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _editReceiptProfileDialog(dynamic business) async {
    final nameCtrl = TextEditingController(text: business.name as String);
    final taglineCtrl = TextEditingController(text: business.tagline as String);
    final addrCtrl = TextEditingController(text: business.address as String);
    final phoneCtrl =
        TextEditingController(text: business.sellerPhone as String);
    final vatCtrl = TextEditingController(text: business.vatRegNo as String);
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Receipt & Seller Details'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Supermarket / Store Name',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: taglineCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Subtitle (e.g. Supermarket & Grocery)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: addrCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Street Address, City',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(
                    labelText: 'Seller Tel / WhatsApp',
                    hintText: '0769084080',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: vatCtrl,
                  decoration: const InputDecoration(
                    labelText: 'VAT Reg No',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await ref.read(authProvider.notifier).updateReceiptProfile(
                      name: nameCtrl.text,
                      tagline: taglineCtrl.text,
                      address: addrCtrl.text,
                      sellerPhone: phoneCtrl.text,
                      vatRegNo: vatCtrl.text,
                    );
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final user = auth.user!;
    final business = auth.business!;
    final canManageStock = user.role.canManageStock;
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good morning'
        : hour < 17
            ? 'Good afternoon'
            : 'Good evening';

    final tabs = <_TabSpec>[
      const _TabSpec(
        label: 'Mobile Bill',
        title: 'Mobile POS',
        icon: Icons.point_of_sale_outlined,
        selectedIcon: Icons.point_of_sale_rounded,
        body: MobileBillScreen(),
      ),
      if (canManageStock)
        const _TabSpec(
          label: 'Products',
          title: 'Products',
          icon: Icons.grid_view_outlined,
          selectedIcon: Icons.grid_view_rounded,
          body: ScanStockScreen(),
        ),
      const _TabSpec(
        label: 'Transactions',
        title: 'Transactions',
        icon: Icons.receipt_long_outlined,
        selectedIcon: Icons.receipt_long_rounded,
        body: TransactionsScreen(),
      ),
      const _TabSpec(
        label: 'Reports',
        title: 'Reports',
        icon: Icons.bar_chart_outlined,
        selectedIcon: Icons.bar_chart_rounded,
        body: ReportsScreen(),
      ),
      _TabSpec(
        label: 'More',
        title: 'More',
        icon: Icons.more_horiz_rounded,
        selectedIcon: Icons.more_horiz_rounded,
        body: _MoreTab(
          onEditReceipt: () => _editReceiptProfileDialog(business),
          onAccount: _showAccountSheet,
        ),
      ),
    ];
    final activeIndex = _selectedIndex.clamp(0, tabs.length - 1);
    final tab = tabs[activeIndex];

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 84,
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                gradient: AppColors.brand,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.35),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Icon(tab.selectedIcon, color: Colors.white, size: 26),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$greeting, ${user.name.split(' ').first}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.muted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    tab.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 24,
                      letterSpacing: -0.5,
                      color: AppColors.ink,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Consumer(
            builder: (context, ref, _) {
              final printer = ref.watch(printerProvider);
              return Padding(
                padding: const EdgeInsets.only(right: 10),
                child: SoftIconButton(
                  size: 48,
                  tooltip: printer.isConnected
                      ? 'Printer: ${printer.connectedName}'
                      : 'Connect Bluetooth printer',
                  icon: printer.isConnected
                      ? Icons.print_rounded
                      : Icons.print_outlined,
                  color: printer.isConnected
                      ? AppColors.success
                      : AppColors.ink,
                  onPressed: () => showBluetoothPrinterSheet(context),
                ),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: _showAccountSheet,
              child: InitialsBadge(name: user.name, size: 48),
            ),
          ),
        ],
      ),
      body: IndexedStack(
        index: activeIndex,
        children: [for (final t in tabs) t.body],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: [
            BoxShadow(
              color: AppColors.ink.withValues(alpha: 0.06),
              blurRadius: 20,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: NavigationBar(
            selectedIndex: activeIndex,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            onDestinationSelected: (idx) {
              setState(() => _selectedIndex = idx);
            },
            destinations: [
              for (final t in tabs)
                NavigationDestination(
                  icon: Icon(t.icon),
                  selectedIcon: Icon(t.selectedIcon),
                  label: t.label,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabSpec {
  const _TabSpec({
    required this.label,
    required this.title,
    required this.icon,
    required this.selectedIcon,
    required this.body,
  });

  final String label;
  final String title;
  final IconData icon;
  final IconData selectedIcon;
  final Widget body;
}

class _MoreTab extends ConsumerWidget {
  const _MoreTab({required this.onEditReceipt, required this.onAccount});

  final VoidCallback onEditReceipt;
  final VoidCallback onAccount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final printer = ref.watch(printerProvider);
    final user = auth.user!;
    final business = auth.business!;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            children: [
              InitialsBadge(name: user.name, size: 56),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      user.name,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${user.role.label} • ${business.name}',
                      style: const TextStyle(color: AppColors.muted),
                    ),
                    Text(
                      user.email,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _MoreTile(
          icon: Icons.storefront_outlined,
          title: 'Receipt & Store Details',
          subtitle: business.name,
          onTap: onEditReceipt,
        ),
        _MoreTile(
          icon: Icons.chat_outlined,
          title: 'Seller WhatsApp',
          subtitle: business.sellerPhone,
          onTap: onEditReceipt,
        ),
        _MoreTile(
          icon: Icons.print_outlined,
          title: 'Bluetooth Printer',
          subtitle: printer.isConnected
              ? 'Connected: ${printer.connectedName ?? printer.connectedMac}'
              : 'Not connected',
          onTap: () => showBluetoothPrinterSheet(context),
        ),
        _MoreTile(
          icon: Icons.dns_outlined,
          title: auth.isDemo
              ? 'Server (Offline Preview)'
              : 'Neon PostgreSQL Connected',
          subtitle: '${auth.baseUrl} • ${auth.isDemo ? 'Demo' : 'Live DB'}',
          onTap: onAccount,
        ),
        _MoreTile(
          icon: auth.isDemo ? Icons.login_rounded : Icons.logout_rounded,
          title: auth.isDemo ? 'Connect to Server (Sign In)' : 'Sign Out',
          subtitle: auth.isDemo ? 'Currently in preview mode' : user.email,
          onTap: () => ref.read(authProvider.notifier).logout(),
        ),
        const SizedBox(height: 20),
        const Center(
          child: Text(
            'Ventro v1.0 • by Dattreo',
            style: TextStyle(color: AppColors.muted, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          onTap: onTap,
          leading: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: AppColors.primary),
          ),
          title: Text(
            title,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(
            Icons.chevron_right_rounded,
            color: AppColors.muted,
          ),
        ),
      ),
    );
  }
}
