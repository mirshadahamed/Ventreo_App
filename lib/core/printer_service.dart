import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

import 'models.dart';
import 'money.dart';

class PrinterState {
  const PrinterState({
    this.pairedDevices = const [],
    this.connectedMac,
    this.connectedName,
    this.isConnecting = false,
    this.isPrinting = false,
    this.error,
  });

  final List<BluetoothInfo> pairedDevices;
  final String? connectedMac;
  final String? connectedName;
  final bool isConnecting;
  final bool isPrinting;
  final String? error;

  bool get isConnected => connectedMac != null && connectedMac!.isNotEmpty;

  PrinterState copyWith({
    List<BluetoothInfo>? pairedDevices,
    String? connectedMac,
    String? connectedName,
    bool clearConnection = false,
    bool? isConnecting,
    bool? isPrinting,
    String? error,
    bool clearError = false,
  }) {
    return PrinterState(
      pairedDevices: pairedDevices ?? this.pairedDevices,
      connectedMac:
          clearConnection ? null : (connectedMac ?? this.connectedMac),
      connectedName:
          clearConnection ? null : (connectedName ?? this.connectedName),
      isConnecting: isConnecting ?? this.isConnecting,
      isPrinting: isPrinting ?? this.isPrinting,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final printerProvider = NotifierProvider<PrinterNotifier, PrinterState>(
  PrinterNotifier.new,
);

class PrinterNotifier extends Notifier<PrinterState> {
  @override
  PrinterState build() => const PrinterState();

  Future<void> refreshPairedDevices() async {
    state = state.copyWith(clearError: true);
    try {
      final granted = await PrintBluetoothThermal.isPermissionBluetoothGranted;
      if (!granted) {
        state = state.copyWith(
          error:
              'Bluetooth permission is required. Please enable Bluetooth & Nearby Devices permission in Settings.',
        );
        return;
      }
      final enabled = await PrintBluetoothThermal.bluetoothEnabled;
      if (!enabled) {
        state = state.copyWith(
          error: 'Bluetooth is turned off. Please enable Bluetooth first.',
        );
        return;
      }
      final list = await PrintBluetoothThermal.pairedBluetooths;
      final stillConnected = await PrintBluetoothThermal.connectionStatus;
      state = state.copyWith(
        pairedDevices: list,
        clearConnection: !stillConnected,
      );
    } catch (e) {
      state = state.copyWith(error: 'Failed to scan paired printers: $e');
    }
  }

  Future<bool> connect(BluetoothInfo device) async {
    state = state.copyWith(isConnecting: true, clearError: true);
    try {
      final ok = await PrintBluetoothThermal.connect(
        macPrinterAddress: device.macAdress,
      );
      if (ok) {
        state = state.copyWith(
          isConnecting: false,
          connectedMac: device.macAdress,
          connectedName: device.name,
        );
        return true;
      }
      state = state.copyWith(
        isConnecting: false,
        error: 'Could not connect to ${device.name}. Make sure it is powered on.',
      );
      return false;
    } catch (e) {
      state = state.copyWith(
        isConnecting: false,
        error: 'Connection error: $e',
      );
      return false;
    }
  }

  Future<void> disconnect() async {
    try {
      await PrintBluetoothThermal.disconnect;
    } finally {
      state = state.copyWith(clearConnection: true, clearError: true);
    }
  }

  Future<bool> printSaleReceipt({
    required BusinessConfig business,
    required SaleResponse sale,
    required List<CartLine> lines,
    Customer? customer,
  }) async {
    state = state.copyWith(isPrinting: true, clearError: true);
    try {
      final connected = await PrintBluetoothThermal.connectionStatus;
      if (!connected) {
        state = state.copyWith(
          isPrinting: false,
          clearConnection: true,
          error: 'Printer is not connected. Connect a Bluetooth printer first.',
        );
        return false;
      }

      final bytes = EscPosReceiptBuilder.build(
        business: business,
        sale: sale,
        lines: lines,
        customer: customer,
      );
      final ok = await PrintBluetoothThermal.writeBytes(bytes);
      state = state.copyWith(
        isPrinting: false,
        error: ok ? null : 'Printer failed to receive receipt bytes.',
      );
      return ok;
    } catch (e) {
      state = state.copyWith(
        isPrinting: false,
        error: 'Print error: $e',
      );
      return false;
    }
  }
}

/// Builds 58mm (32-column) ESC/POS thermal receipt bytes.
class EscPosReceiptBuilder {
  EscPosReceiptBuilder._();

  static const int _lineWidth = 32;

  static List<int> build({
    required BusinessConfig business,
    required SaleResponse sale,
    required List<CartLine> lines,
    Customer? customer,
  }) {
    final bytes = <int>[];
    final timestamp = DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now());

    // ESC @ (Initialize printer)
    bytes.addAll([0x1B, 0x40]);

    // Center + Bold + Double height for Business Name
    bytes.addAll([0x1B, 0x61, 0x01]); // align center
    bytes.addAll([0x1B, 0x45, 0x01]); // bold on
    bytes.addAll(utf8.encode('${business.name}\n'));
    bytes.addAll([0x1B, 0x45, 0x00]); // bold off
    if (business.sellerPhone.isNotEmpty) {
      bytes.addAll(utf8.encode('Tel: ${business.sellerPhone}\n'));
    }
    bytes.addAll(utf8.encode('Ventreo POS Receipt\n'));
    bytes.addAll(utf8.encode('${'-' * _lineWidth}\n'));

    // Left align metadata
    bytes.addAll([0x1B, 0x61, 0x00]);
    bytes.addAll(utf8.encode('Receipt : ${sale.receiptNo}\n'));
    if (sale.taxInvoiceNo != null && sale.taxInvoiceNo!.isNotEmpty) {
      bytes.addAll(utf8.encode('Tax Inv : ${sale.taxInvoiceNo}\n'));
    }
    bytes.addAll(utf8.encode('Date    : $timestamp\n'));
    if (customer != null) {
      bytes.addAll(utf8.encode('Customer: ${customer.name}\n'));
    }
    bytes.addAll(utf8.encode('${'-' * _lineWidth}\n'));

    // Items
    for (final line in lines) {
      final name = line.item.name.length > _lineWidth
          ? line.item.name.substring(0, _lineWidth)
          : line.item.name;
      bytes.addAll(utf8.encode('$name\n'));
      final left =
          '${QtyHelper.format(line.qty)} ${line.item.unit} x ${Money.toInputText(line.item.price)}';
      final right = Money.toInputText(line.netCents);
      bytes.addAll(utf8.encode('${_lr(left, right)}\n'));
      if (line.discountCents > 0) {
        bytes.addAll(
          utf8.encode(
            '${_lr('  Line Disc', '-${Money.toInputText(line.discountCents)}')}\n',
          ),
        );
      }
    }

    bytes.addAll(utf8.encode('${'-' * _lineWidth}\n'));
    if (sale.vatTotal > 0) {
      bytes.addAll(
        utf8.encode('${_lr('VAT Included', Money.format(sale.vatTotal))}\n'),
      );
    }

    bytes.addAll([0x1B, 0x45, 0x01]); // bold on
    bytes.addAll(
      utf8.encode('${_lr('TOTAL', Money.format(sale.total))}\n'),
    );
    bytes.addAll([0x1B, 0x45, 0x00]); // bold off

    bytes.addAll(
      utf8.encode('${_lr('Paid', Money.format(sale.received))}\n'),
    );
    if (sale.changeGiven > 0) {
      bytes.addAll(
        utf8.encode('${_lr('Change', Money.format(sale.changeGiven))}\n'),
      );
    }
    if (sale.credit > 0) {
      bytes.addAll(
        utf8.encode('${_lr('Credit', Money.format(sale.credit))}\n'),
      );
    }

    bytes.addAll(utf8.encode('${'-' * _lineWidth}\n'));
    bytes.addAll([0x1B, 0x61, 0x01]); // center
    if (business.receiptFooter.isNotEmpty) {
      bytes.addAll(utf8.encode('${business.receiptFooter}\n'));
    }
    bytes.addAll(utf8.encode('Powered by Ventreo (Dattreo)\n\n\n'));

    // GS V 66 0 (Partial cut if supported by printer)
    bytes.addAll([0x1D, 0x56, 0x42, 0x00]);
    return bytes;
  }

  static String _lr(String left, String right) {
    final totalLen = left.length + right.length;
    if (totalLen >= _lineWidth) {
      return '$left $right';
    }
    return '$left${' ' * (_lineWidth - totalLen)}$right';
  }
}
