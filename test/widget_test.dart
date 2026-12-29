import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ventreo_mobile/core/models.dart';
import 'package:ventreo_mobile/core/money.dart';
import 'package:ventreo_mobile/core/product_image_service.dart';
import 'package:ventreo_mobile/core/receipt_pdf_service.dart';
import 'package:ventreo_mobile/providers/cart_provider.dart';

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

  group('Supermarket PDF receipt generator', () {
    test('builds valid continuous thermal PDF receipt bytes', () async {
      const biz = BusinessConfig(
        id: 'biz-1',
        name: 'Ventreo Supermarket',
        vatRegistered: true,
        vatRateBps: 1800,
        pricesIncludeVat: true,
        invoiceCode: 'INV',
        receiptFooter: 'Thank you for shopping with us!',
        sellerPhone: '0769084080',
      );
      const item1 = Item(
        id: '1',
        name: 'Keeri Samba Rice 5kg',
        price: 130000,
        cost: 110000,
        barcode: '4791001',
        sku: 'RICE-5K',
        category: 'Groceries',
        unit: 'pcs',
        stockQty: 20,
        reorderLevel: 5,
        taxable: false,
      );
      const item2 = Item(
        id: '2',
        name: 'Fresh Milk 1L',
        price: 52000,
        cost: 43000,
        barcode: '4791002',
        sku: 'MILK-1L',
        category: 'Dairy',
        unit: 'pcs',
        stockQty: 15,
        reorderLevel: 4,
        taxable: true,
      );
      final completed = CompletedSale(
        sale: const SaleResponse(
          id: 'sale-1',
          receiptNo: 'BILL-0042',
          taxInvoiceNo: 'TAX-0042',
          shareToken: null,
          total: 223000,
          vatTotal: 15864,
          received: 250000,
          changeGiven: 27000,
          credit: 0,
        ),
        lines: const [
          CartLine(item: item1, qty: 1),
          CartLine(item: item2, qty: 2),
        ],
        lowStockItems: const [],
        billDiscountCents: 11000,
        payments: const [
          PaymentEntry(method: PaymentMethod.cash, amountCents: 250000),
        ],
      );

      final bytes = await ReceiptPdfService.buildPdfBytes(
        business: biz,
        completed: completed,
        cashierName: 'Store Owner',
      );
      expect(bytes.length, greaterThan(500));
      expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    });
  });

  group('Decimal DB money JSON & Base64 phone photos', () {
    test('parses decimal rupee JSON prices from Neon DB accurately', () {
      final item = Item.fromJson({
        'id': 'item-1',
        'name': 'Chilli sauce',
        'price': 550.00,
        'cost': '500.00',
        'unit': 'pcs',
        'stock_qty': 10,
        'reorder_level': 2,
        'taxable': true,
      });
      expect(item.price, 55000);
      expect(item.cost, 50000);
      expect(Money.format(item.price), 'Rs. 550.00');
    });

    test('decodes Base64 phone camera data URI', () {
      final sample = 'data:image/jpeg;base64,${base64Encode([1, 2, 3, 4])}';
      final decoded = ProductImageService.decodeDataUri(sample);
      expect(decoded, [1, 2, 3, 4]);
    });

    test('general retail image & category helpers filter SVGs and clean breadcrumbs', () {
      expect(
        ProductImageService.validImageUrl(
          'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ac/USB_icon.svg/500px-USB_icon.svg.png',
        ),
        isNull,
      );
      expect(
        ProductImageService.validImageUrl(
          'https://upload.wikimedia.org/wikipedia/commons/thumb/e/e6/USB-C_plug.jpg/500px-USB-C_plug.jpg',
        ),
        isNotNull,
      );
      expect(
        ProductImageService.cleanCategoryLabel(
          'Electronics > Power > Batteries',
        ),
        'Batteries',
      );
      expect(
        ProductImageService.cleanCategoryLabel(
          'Office Supplies > Writing Instruments > Pens & Pencils',
        ),
        'Pens & Pencils',
      );
      expect(
        ProductImageService.cleanCategoryLabel('en:stationery, Ballpoint pens'),
        'Stationery',
      );

      final biz = BusinessConfig.fromJson({});
      expect(biz.name, 'Ventro Store');
      expect(biz.tagline, 'Retail & General Store');
    });

    test('formats Sri Lankan retail titles, HTML entities, and selling prices', () {
      expect(
        ProductImageService.formatRetailTitle(
          'ATLAS A4 SINGLE RULED 40 PAGE',
        ),
        'Atlas A4 Single Ruled 40 Page',
      );
      expect(
        ProductImageService.formatRetailTitle(
          'Atlas A5 &#8211; practical book &#8211; 80pgs',
        ),
        'Atlas A5 - practical book - 80pgs',
      );
      expect(
        ProductImageService.cleanCategoryLabel('STATIONARY'),
        'Stationery',
      );
      expect(
        ProductImageService.convertPriceToLkrCents(110.0, currency: 'LKR'),
        11000,
      );
      expect(
        ProductImageService.convertPriceToLkrCents(3.30, currency: 'CAD'),
        71000,
      );
    });
  });
}
