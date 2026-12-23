import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/printer_service.dart';

/// Opens a modal bottom sheet to browse paired Bluetooth printers and connect.
Future<bool?> showBluetoothPrinterSheet(BuildContext context) {
  return showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _BluetoothPrinterSheet(),
  );
}

class _BluetoothPrinterSheet extends ConsumerStatefulWidget {
  const _BluetoothPrinterSheet();

  @override
  ConsumerState<_BluetoothPrinterSheet> createState() =>
      _BluetoothPrinterSheetState();
}

class _BluetoothPrinterSheetState
    extends ConsumerState<_BluetoothPrinterSheet> {
  @override
  void initState() {
    super.initState();
    Future.microtask(
      () => ref.read(printerProvider.notifier).refreshPairedDevices(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final printer = ref.watch(printerProvider);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Bluetooth Thermal Printer',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Refresh paired devices',
                  icon: const Icon(Icons.refresh),
                  onPressed: () =>
                      ref.read(printerProvider.notifier).refreshPairedDevices(),
                ),
              ],
            ),
            if (printer.isConnected)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.bluetooth_connected,
                      color: Color(0xFF10B981),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Connected: ${printer.connectedName ?? printer.connectedMac}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    TextButton(
                      onPressed: () =>
                          ref.read(printerProvider.notifier).disconnect(),
                      child: const Text('Disconnect'),
                    ),
                  ],
                ),
              ),
            if (printer.error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  printer.error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const Text(
              'Paired Bluetooth Devices',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: 6),
            if (printer.pairedDevices.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: Text(
                    'No paired Bluetooth printers found.\nPair your thermal printer in phone Bluetooth settings first.',
                    textAlign: TextAlign.center,
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: printer.pairedDevices.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (ctx, i) {
                    final d = printer.pairedDevices[i];
                    final isCurrent = printer.connectedMac == d.macAdress;
                    return ListTile(
                      leading: Icon(
                        isCurrent
                            ? Icons.print
                            : Icons.bluetooth,
                        color: isCurrent ? const Color(0xFF10B981) : null,
                      ),
                      title: Text(d.name.isEmpty ? 'Unknown Device' : d.name),
                      subtitle: Text(d.macAdress),
                      trailing: printer.isConnecting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : isCurrent
                              ? const Chip(label: Text('Connected'))
                              : FilledButton.tonal(
                                  onPressed: () async {
                                    final ok = await ref
                                        .read(printerProvider.notifier)
                                        .connect(d);
                                    if (ok && context.mounted) {
                                      Navigator.of(context).pop(true);
                                    }
                                  },
                                  child: const Text('Connect'),
                                ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
