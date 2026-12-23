import 'package:intl/intl.dart';

/// Money and quantity formatting/calculation helpers matching the Ventreo ERP backend.
class Money {
  Money._();

  static final NumberFormat _lkrFormat = NumberFormat('#,##0.00', 'en_US');
  static final NumberFormat _plainFormat = NumberFormat('0.00', 'en_US');

  /// Formats integer cents (LKR x 100) as `Rs. 1,250.00`.
  static String format(int cents) {
    final negative = cents < 0;
    final absVal = cents.abs() / 100.0;
    final formatted = _lkrFormat.format(absVal);
    return negative ? '-Rs. $formatted' : 'Rs. $formatted';
  }

  /// Compact format for dashboards, e.g. `Rs. 12.5K`.
  static String compact(int cents) {
    final r = cents / 100.0;
    if (r.abs() >= 1000000) return 'Rs. ${(r / 1000000).toStringAsFixed(1)}M';
    if (r.abs() >= 1000) return 'Rs. ${(r / 1000).toStringAsFixed(1)}K';
    return 'Rs. ${r.toStringAsFixed(0)}';
  }

  /// Formats integer cents for text input fields, e.g. `520.00`.
  static String toInputText(int cents) {
    return _plainFormat.format(cents / 100.0);
  }

  /// Parses a rupee string (e.g. `"520.50"`) into integer cents (`52050`).
  /// Returns `null` if invalid or negative.
  static int? parseRupeesToCents(String text, {bool allowZero = true}) {
    final cleaned = text.trim().replaceAll(',', '');
    if (cleaned.isEmpty) return allowZero ? 0 : null;
    final parsed = double.tryParse(cleaned);
    if (parsed == null || parsed.isNaN || parsed.isInfinite || parsed < 0) {
      return null;
    }
    final cents = (parsed * 100).round();
    if (!allowZero && cents <= 0) return null;
    return cents;
  }
}

/// Quantity helpers supporting up to 3 decimal places.
class QtyHelper {
  QtyHelper._();

  static const List<String> supportedUnits = [
    'pcs',
    'kg',
    'g',
    'l',
    'ml',
    'pack',
    'box',
  ];

  /// Rounds a quantity to 3 decimal places.
  static double round3(double qty) {
    return (qty * 1000).round() / 1000.0;
  }

  /// Parses user input to a positive quantity rounded to 3 decimals.
  static double? parse(String text) {
    final parsed = double.tryParse(text.trim());
    if (parsed == null || parsed.isNaN || parsed.isInfinite || parsed <= 0) {
      return null;
    }
    return round3(parsed);
  }

  /// Formats quantity cleanly (e.g. `2`, `1.5`, `0.25`, `1.333`).
  static String format(double qty) {
    final rounded = round3(qty);
    if (rounded == rounded.roundToDouble()) {
      return rounded.toInt().toString();
    }
    return rounded.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  }
}

/// VAT breakdown in integer cents for a line or cart.
class VatBreakdown {
  const VatBreakdown({
    required this.exVatCents,
    required this.vatCents,
    required this.totalCents,
  });

  final int exVatCents;
  final int vatCents;
  final int totalCents;
}

/// Calculates VAT for a net amount in cents matching the backend 1:1.
VatBreakdown calculateVat({
  required int netCents,
  required bool vatRegistered,
  required bool itemTaxable,
  required int vatRateBps,
  required bool pricesIncludeVat,
}) {
  if (netCents <= 0) {
    return const VatBreakdown(exVatCents: 0, vatCents: 0, totalCents: 0);
  }
  if (!vatRegistered || !itemTaxable || vatRateBps <= 0) {
    return VatBreakdown(
      exVatCents: netCents,
      vatCents: 0,
      totalCents: netCents,
    );
  }

  if (pricesIncludeVat) {
    final vat = ((netCents * vatRateBps) / (10000 + vatRateBps)).round();
    final exVat = netCents - vat;
    return VatBreakdown(
      exVatCents: exVat,
      vatCents: vat,
      totalCents: netCents,
    );
  } else {
    final vat = ((netCents * vatRateBps) / 10000).round();
    return VatBreakdown(
      exVatCents: netCents,
      vatCents: vat,
      totalCents: netCents + vat,
    );
  }
}

/// Normalizes Sri Lankan phone numbers to `94XXXXXXXXX` for `https://wa.me/`.
String? normalizeSriLankaPhoneForWhatsApp(String? raw) {
  if (raw == null) return null;
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return null;
  if (digits.startsWith('94') && digits.length >= 11) {
    return digits;
  }
  if (digits.startsWith('0') && digits.length == 10) {
    return '94${digits.substring(1)}';
  }
  if (digits.length == 9) {
    return '94$digits';
  }
  return digits;
}
