import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/app_theme.dart';
import '../core/printer_service.dart';
import '../providers/auth_provider.dart';
import '../widgets/bluetooth_printer_sheet.dart';
import '../widgets/ui_kit.dart';
import 'mobile_bill_screen.dart';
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

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final user = auth.user!;
    final canManageStock = user.role.canManageStock;
    final activeIndex = canManageStock ? _selectedIndex : 0;
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good morning'
        : hour < 17
            ? 'Good afternoon'
            : 'Good evening';

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 72,
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                gradient: AppColors.brand,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.3),
                    blurRadius: 12,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Icon(
                activeIndex == 0
                    ? Icons.point_of_sale_rounded
                    : Icons.inventory_2_rounded,
                color: Colors.white,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$greeting, ${user.name.split(' ').first}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.muted,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    activeIndex == 0 ? 'Mobile Bill' : 'Scan & Stock',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 20,
                      letterSpacing: -0.4,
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
                padding: const EdgeInsets.only(right: 8),
                child: SoftIconButton(
                  size: 44,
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
              borderRadius: BorderRadius.circular(22),
              onTap: _showAccountSheet,
              child: ItemAvatar(name: user.name, size: 44),
            ),
          ),
        ],
      ),
      body: IndexedStack(
        index: activeIndex,
        children: [
          const MobileBillScreen(),
          if (canManageStock) const ScanStockScreen(),
        ],
      ),
      bottomNavigationBar: canManageStock
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: AppColors.ink.withValues(alpha: 0.06),
                    blurRadius: 20,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: NavigationBar(
                selectedIndex: activeIndex,
                onDestinationSelected: (idx) {
                  setState(() => _selectedIndex = idx);
                },
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.point_of_sale_outlined),
                    selectedIcon: Icon(Icons.point_of_sale_rounded),
                    label: 'Mobile Bill',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.qr_code_scanner_outlined),
                    selectedIcon: Icon(Icons.qr_code_scanner_rounded),
                    label: 'Scan & Stock',
                  ),
                ],
              ),
            )
          : null,
    );
  }
}
