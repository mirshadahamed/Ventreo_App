import 'money.dart';

enum UserRole {
  owner,
  manager,
  cashier;

  static UserRole fromString(String? value) {
    switch (value?.toLowerCase().trim()) {
      case 'owner':
        return UserRole.owner;
      case 'manager':
        return UserRole.manager;
      case 'cashier':
      default:
        return UserRole.cashier;
    }
  }

  bool get canManageStock =>
      this == UserRole.owner || this == UserRole.manager;

  bool get canOverridePrice =>
      this == UserRole.owner || this == UserRole.manager;

  double get maxDiscountPercent => this == UserRole.cashier ? 10.0 : 100.0;

  String get label {
    switch (this) {
      case UserRole.owner:
        return 'Owner';
      case UserRole.manager:
        return 'Manager';
      case UserRole.cashier:
        return 'Cashier';
    }
  }
}

class AppUser {
  const AppUser({
    required this.id,
    required this.businessId,
    required this.name,
    required this.email,
    required this.role,
    required this.language,
  });

  final String id;
  final String businessId;
  final String name;
  final String email;
  final UserRole role;
  final String language;

  factory AppUser.fromJson(Map<String, dynamic> json) {
    return AppUser(
      id: json['id']?.toString() ?? '',
      businessId: json['business_id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      role: UserRole.fromString(json['role']?.toString()),
      language: json['language']?.toString() ?? 'en',
    );
  }
}

class BusinessConfig {
  const BusinessConfig({
    required this.id,
    required this.name,
    required this.vatRegistered,
    required this.vatRateBps,
    required this.pricesIncludeVat,
    required this.invoiceCode,
    required this.receiptFooter,
    this.sellerPhone = '0769084080',
    this.tagline = 'Supermarket & Grocery',
    this.address = 'Main Street, Colombo',
    this.vatRegNo = '114000000-7000',
  });

  final String id;
  final String name;
  final bool vatRegistered;
  final int vatRateBps;
  final bool pricesIncludeVat;
  final String invoiceCode;
  final String receiptFooter;
  final String sellerPhone;
  final String tagline;
  final String address;
  final String vatRegNo;

  BusinessConfig copyWith({
    String? name,
    String? sellerPhone,
    String? tagline,
    String? address,
    String? vatRegNo,
  }) {
    return BusinessConfig(
      id: id,
      name: name ?? this.name,
      vatRegistered: vatRegistered,
      vatRateBps: vatRateBps,
      pricesIncludeVat: pricesIncludeVat,
      invoiceCode: invoiceCode,
      receiptFooter: receiptFooter,
      sellerPhone: sellerPhone ?? this.sellerPhone,
      tagline: tagline ?? this.tagline,
      address: address ?? this.address,
      vatRegNo: vatRegNo ?? this.vatRegNo,
    );
  }

  factory BusinessConfig.fromJson(Map<String, dynamic> json) {
    final rawPhone =
        (json['seller_phone'] ?? json['phone'])?.toString().trim() ?? '';
    final rawAddress = json['address']?.toString().trim() ?? '';
    final rawVatNo =
        (json['vat_reg_no'] ?? json['tin'])?.toString().trim() ?? '';
    return BusinessConfig(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Ventreo Supermarket',
      vatRegistered: _asBool(json['vat_registered']),
      vatRateBps: _asInt(json['vat_rate_bps']),
      pricesIncludeVat: _asBool(json['prices_include_vat']),
      invoiceCode: json['invoice_code']?.toString() ?? '',
      receiptFooter: json['receipt_footer']?.toString() ?? '',
      sellerPhone: rawPhone.isNotEmpty ? rawPhone : '0769084080',
      address: rawAddress.isNotEmpty ? rawAddress : 'Main Street, Colombo',
      vatRegNo: rawVatNo.isNotEmpty ? rawVatNo : '114000000-7000',
    );
  }
}

class AuthSession {
  const AuthSession({
    required this.token,
    required this.user,
    required this.business,
  });

  final String token;
  final AppUser user;
  final BusinessConfig business;
}

class Item {
  const Item({
    required this.id,
    required this.name,
    required this.price,
    required this.cost,
    required this.barcode,
    required this.sku,
    required this.category,
    required this.unit,
    required this.stockQty,
    required this.reorderLevel,
    required this.taxable,
    this.imageUrl = '',
  });

  final String id;
  final String name;
  final int price;
  final int cost;
  final String barcode;
  final String sku;
  final String category;
  final String unit;
  final double stockQty;
  final double reorderLevel;
  final bool taxable;
  final String imageUrl;

  bool get isLowStock => stockQty <= reorderLevel;

  Item copyWith({
    String? id,
    String? name,
    int? price,
    int? cost,
    String? barcode,
    String? sku,
    String? category,
    String? unit,
    double? stockQty,
    double? reorderLevel,
    bool? taxable,
    String? imageUrl,
  }) {
    return Item(
      id: id ?? this.id,
      name: name ?? this.name,
      price: price ?? this.price,
      cost: cost ?? this.cost,
      barcode: barcode ?? this.barcode,
      sku: sku ?? this.sku,
      category: category ?? this.category,
      unit: unit ?? this.unit,
      stockQty: stockQty ?? this.stockQty,
      reorderLevel: reorderLevel ?? this.reorderLevel,
      taxable: taxable ?? this.taxable,
      imageUrl: imageUrl ?? this.imageUrl,
    );
  }

  factory Item.fromJson(Map<String, dynamic> json) {
    return Item(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      price: _rupeesToCents(json['price']),
      cost: _rupeesToCents(json['cost']),
      barcode: json['barcode']?.toString() ?? '',
      sku: json['sku']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      unit: json['unit']?.toString() ?? 'pcs',
      stockQty: _asDouble(json['stock_qty'] ?? json['stock'] ?? 0),
      reorderLevel: _asDouble(json['reorder_level']),
      taxable: json['taxable'] == null ? true : _asBool(json['taxable']),
      imageUrl: json['image_url']?.toString() ?? '',
    );
  }
}

class Customer {
  const Customer({
    required this.id,
    required this.name,
    required this.phone,
    required this.balance,
    required this.creditLimit,
    required this.tin,
  });

  final String id;
  final String name;
  final String phone;
  final int balance;
  final int creditLimit;
  final String tin;

  factory Customer.fromJson(Map<String, dynamic> json) {
    return Customer(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      balance: _rupeesToCents(json['balance']),
      creditLimit: _rupeesToCents(json['credit_limit']),
      tin: json['tin']?.toString() ?? '',
    );
  }
}

class CartLine {
  const CartLine({
    required this.item,
    required this.qty,
    this.discountCents = 0,
  });

  final Item item;
  final double qty;
  final int discountCents;

  /// Gross line total before discount, in cents.
  int get grossCents => (item.price * qty).round();

  /// Net line total after line discount, in cents.
  int get netCents {
    final net = grossCents - discountCents;
    return net < 0 ? 0 : net;
  }

  VatBreakdown vatBreakdown(BusinessConfig business) {
    return calculateVat(
      netCents: netCents,
      vatRegistered: business.vatRegistered,
      itemTaxable: item.taxable,
      vatRateBps: business.vatRateBps,
      pricesIncludeVat: business.pricesIncludeVat,
    );
  }

  CartLine copyWith({
    Item? item,
    double? qty,
    int? discountCents,
  }) {
    return CartLine(
      item: item ?? this.item,
      qty: qty ?? this.qty,
      discountCents: discountCents ?? this.discountCents,
    );
  }
}

enum PaymentMethod {
  cash('cash', 'Cash'),
  qr('qr', 'QR'),
  card('card', 'Card'),
  bank('bank', 'Bank'),
  credit('credit', 'Credit');

  const PaymentMethod(this.apiValue, this.label);
  final String apiValue;
  final String label;
}

class PaymentEntry {
  const PaymentEntry({
    required this.method,
    required this.amountCents,
    this.reference = '',
  });

  final PaymentMethod method;
  final int amountCents;
  final String reference;

  Map<String, dynamic> toJson() => {
        'method': method.apiValue,
        'amount': double.parse((amountCents / 100.0).toStringAsFixed(2)),
        'reference': reference,
      };
}

class SaleResponse {
  const SaleResponse({
    required this.id,
    required this.receiptNo,
    required this.taxInvoiceNo,
    required this.shareToken,
    required this.total,
    required this.vatTotal,
    required this.received,
    required this.changeGiven,
    required this.credit,
  });

  final String id;
  final String receiptNo;
  final String? taxInvoiceNo;
  final String? shareToken;
  final int total;
  final int vatTotal;
  final int received;
  final int changeGiven;
  final int credit;

  factory SaleResponse.fromJson(Map<String, dynamic> json) {
    return SaleResponse(
      id: json['id']?.toString() ?? '',
      receiptNo: json['receipt_no']?.toString() ?? '',
      taxInvoiceNo: json['tax_invoice_no']?.toString(),
      shareToken: json['share_token']?.toString(),
      total: _rupeesToCents(json['total']),
      vatTotal: _rupeesToCents(json['vat_total']),
      received: _rupeesToCents(json['received']),
      changeGiven: _rupeesToCents(json['change_given']),
      credit: _rupeesToCents(json['credit']),
    );
  }
}

/// Converts a decimal rupee JSON field (e.g. `500.00` or `"500.00"`) into integer cents (`50000`).
int _rupeesToCents(dynamic value) {
  if (value is num) return (value * 100).round();
  if (value is String) {
    final parsed = double.tryParse(value.trim());
    if (parsed != null) return (parsed * 100).round();
  }
  return 0;
}

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value) ?? double.tryParse(value)?.round() ?? 0;
  return 0;
}

double _asDouble(dynamic value) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0.0;
  return 0.0;
}

bool _asBool(dynamic value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) return value.toLowerCase() == 'true' || value == '1';
  return false;
}
