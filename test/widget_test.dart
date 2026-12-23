import 'package:flutter_test/flutter_test.dart';
import 'package:ventreo_mobile/core/models.dart';
import 'package:ventreo_mobile/core/money.dart';

void main() {
  group('Money helpers', () {
    test('parses rupees to integer cents accurately', () {
      expect(Money.parseRupeesToCents('520.00'), 52000);
      expect(Money.parseRupeesToCents('520.5'), 52050);
      expect(Money.parseRupeesToCents('1,250.75'), 125075);
      expect(Money.parseRupeesToCents('-10'), isNull);
      expect(Money.parseRupeesToCents('0', allowZero: false), isNull);
    });

    test('formats cents as LKR Rs.', () {
      expect(Money.format(52000), 'Rs. 520.00');
      expect(Money.format(125075), 'Rs. 1,250.75');
      expect(Money.format(-500), '-Rs. 5.00');
    });
  });

  group('QtyHelper', () {
    test('supports up to 3 decimal places', () {
      expect(QtyHelper.parse('1.25'), 1.25);
      expect(QtyHelper.parse('0.3336'), 0.334);
      expect(QtyHelper.parse('0'), isNull);
      expect(QtyHelper.format(2.0), '2');
      expect(QtyHelper.format(1.500), '1.5');
      expect(QtyHelper.format(0.125), '0.125');
    });
  });

  group('VAT calculation', () {
    test('prices include VAT (18% = 1800 bps)', () {
      final res = calculateVat(
        netCents: 11800,
        vatRegistered: true,
        itemTaxable: true,
        vatRateBps: 1800,
        pricesIncludeVat: true,
      );
      expect(res.vatCents, 1800);
      expect(res.exVatCents, 10000);
      expect(res.totalCents, 11800);
    });

    test('prices exclude VAT (18% = 1800 bps)', () {
      final res = calculateVat(
        netCents: 10000,
        vatRegistered: true,
        itemTaxable: true,
        vatRateBps: 1800,
        pricesIncludeVat: false,
      );
      expect(res.vatCents, 1800);
      expect(res.exVatCents, 10000);
      expect(res.totalCents, 11800);
    });

    test('non-taxable item or non-VAT business has zero VAT', () {
      final nonTaxable = calculateVat(
        netCents: 10000,
        vatRegistered: true,
        itemTaxable: false,
        vatRateBps: 1800,
        pricesIncludeVat: false,
      );
      expect(nonTaxable.vatCents, 0);
      expect(nonTaxable.totalCents, 10000);

      final notRegistered = calculateVat(
        netCents: 10000,
        vatRegistered: false,
        itemTaxable: true,
        vatRateBps: 1800,
        pricesIncludeVat: false,
      );
      expect(notRegistered.vatCents, 0);
      expect(notRegistered.totalCents, 10000);
    });
  });

  group('Sri Lanka WhatsApp phone normalization', () {
    test('normalizes 077, +94, and 9-digit numbers', () {
      expect(normalizeSriLankaPhoneForWhatsApp('0771234567'), '94771234567');
      expect(normalizeSriLankaPhoneForWhatsApp('+94 77 123 4567'), '94771234567');
      expect(normalizeSriLankaPhoneForWhatsApp('771234567'), '94771234567');
    });
  });

  group('Role permissions', () {
    test('enforces cashier vs manager/owner rules', () {
      expect(UserRole.cashier.canManageStock, isFalse);
      expect(UserRole.cashier.canOverridePrice, isFalse);
      expect(UserRole.cashier.maxDiscountPercent, 10.0);

      expect(UserRole.manager.canManageStock, isTrue);
      expect(UserRole.manager.canOverridePrice, isTrue);
      expect(UserRole.manager.maxDiscountPercent, 100.0);

      expect(UserRole.owner.canManageStock, isTrue);
      expect(UserRole.owner.canOverridePrice, isTrue);
      expect(UserRole.owner.maxDiscountPercent, 100.0);
    });
  });
}
