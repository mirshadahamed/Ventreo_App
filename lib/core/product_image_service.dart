import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'api_client.dart';
import 'models.dart';

/// Metadata, selling price, and candidate images discovered when scanning a barcode.
class BarcodeLookupResult {
  const BarcodeLookupResult({
    this.suggestedName,
    this.suggestedPriceCents,
    this.suggestedCategory,
    this.suggestedUnit,
    this.images = const [],
  });

  final String? suggestedName;

  /// Suggested retail selling price in LKR integer cents (e.g. `11000` = `Rs. 110.00`).
  final int? suggestedPriceCents;
  final String? suggestedCategory;
  final String? suggestedUnit;
  final List<String> images;

  String? get imageUrl => images.isNotEmpty ? images.first : null;

  bool get hasData =>
      (suggestedName != null && suggestedName!.trim().isNotEmpty) ||
      (suggestedPriceCents != null && suggestedPriceCents! > 0) ||
      images.isNotEmpty;
}

/// Discovers product names, selling prices (LKR), categories, and photos across
/// Sri Lankan retail catalogs (Atlas stationery, books, household, electronics,
/// general merchandise) and global UPC/EAN/ISBN product registries.
class ProductImageService {
  ProductImageService._();

  static const String userAgent = 'VentroMobile/1.0 (https://dattreo.com)';

  static const Set<String> bundledBarcodes = {
    '4791111000011',
    '4791111000028',
    '4791111000035',
    '4791111000042',
  };

  static const Set<String> _upperTokens = {
    'A3',
    'A4',
    'A5',
    'A6',
    'B5',
    'CR',
    'EX',
    'USB',
    'LED',
    'LCD',
    'AA',
    'AAA',
    'HD',
    'GB',
    'TB',
    'MB',
    'ML',
    'KG',
    'MG',
    'MM',
    'CM',
    'PVC',
  };

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
      headers: {
        'User-Agent': userAgent,
        'Accept': 'application/json, text/html, */*',
      },
    ),
  );

  static final ImagePicker _picker = ImagePicker();

  /// Captures a photo from the phone camera or picks one from the gallery,
  /// compressed to a compact JPEG data URI (`data:image/jpeg;base64,...`)
  /// so it saves directly in Neon PostgreSQL and syncs to any phone.
  static Future<String?> pickFromPhone(ImageSource source) async {
    final xfile = await _picker.pickImage(
      source: source,
      maxWidth: 420,
      maxHeight: 420,
      imageQuality: 72,
    );
    if (xfile == null) return null;
    final bytes = await xfile.readAsBytes();
    if (bytes.isEmpty) return null;
    return 'data:image/jpeg;base64,${base64Encode(bytes)}';
  }

  /// Decodes a `data:image/...;base64,...` URI into raw image bytes, or `null`.
  static Uint8List? decodeDataUri(String value) {
    final trimmed = value.trim();
    if (!trimmed.startsWith('data:image/')) return null;
    final commaIdx = trimmed.indexOf(',');
    if (commaIdx < 0 || commaIdx + 1 >= trimmed.length) return null;
    try {
      return base64Decode(trimmed.substring(commaIdx + 1));
    } catch (_) {
      return null;
    }
  }

  /// Decodes HTML entities such as `&#8211;`, `&#039;`, `&amp;` from web catalogs.
  static String decodeHtmlEntities(String raw) {
    return raw
        .replaceAll(
          RegExp(r'&#8211;|&#8212;|&ndash;|&mdash;', caseSensitive: false),
          '-',
        )
        .replaceAll(RegExp(r'&#0?39;|&#8217;|&apos;', caseSensitive: false), "'")
        .replaceAll(RegExp(r'&quot;', caseSensitive: false), '"')
        .replaceAll(RegExp(r'&amp;', caseSensitive: false), '&')
        .replaceAll(RegExp(r'&lt;', caseSensitive: false), '<')
        .replaceAll(RegExp(r'&gt;', caseSensitive: false), '>')
        .replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
          final code = int.tryParse(m.group(1) ?? '');
          return code != null ? String.fromCharCode(code) : '';
        })
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Formats ALL-CAPS retail catalog titles into clean Title Case while keeping
  /// sizes/acronyms like `A4`, `A5`, `CR`, `USB`, `245G` uppercase.
  static String formatRetailTitle(String raw) {
    final clean = decodeHtmlEntities(raw);
    if (clean.isEmpty) return '';
    if (clean != clean.toUpperCase()) return clean;
    return clean
        .split(' ')
        .map((word) {
          if (word.isEmpty) return word;
          final bare = word.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();
          if (_upperTokens.contains(bare) ||
              RegExp(r'^\d+[A-Z]{1,4}$').hasMatch(bare)) {
            return word.toUpperCase();
          }
          if (word.length <= 1) return word.toUpperCase();
          return '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}';
        })
        .join(' ');
  }

  /// Converts a retail price in [currency] into approximate LKR integer cents.
  static int? convertPriceToLkrCents(num? amount, {String currency = 'LKR'}) {
    if (amount == null || !amount.isFinite || amount <= 0) return null;
    final code = currency.trim().toUpperCase();
    double lkr;
    switch (code) {
      case 'LKR':
      case 'RS':
        lkr = amount.toDouble();
        return (lkr * 100).round();
      case 'INR':
        lkr = amount.toDouble() * 3.55;
        break;
      case 'USD':
      case '':
        lkr = amount.toDouble() * 300.0;
        break;
      case 'EUR':
        lkr = amount.toDouble() * 325.0;
        break;
      case 'GBP':
        lkr = amount.toDouble() * 380.0;
        break;
      case 'CAD':
        lkr = amount.toDouble() * 215.0;
        break;
      case 'AUD':
        lkr = amount.toDouble() * 195.0;
        break;
      case 'SGD':
        lkr = amount.toDouble() * 225.0;
        break;
      default:
        lkr = amount.toDouble() * 300.0;
    }
    // Round converted foreign prices to the nearest Rs. 5 for clean retail pricing.
    final roundedRupees = ((lkr / 5.0).round() * 5).clamp(5, 10000000);
    return roundedRupees * 100;
  }

  /// Cleans breadcrumb or tagged category strings from retail barcode databases
  /// (e.g. `"Electronics > Power > Batteries"` -> `"Batteries"`).
  static String? cleanCategoryLabel(String? raw) {
    if (raw == null) return null;
    final trimmed = decodeHtmlEntities(raw);
    if (trimmed.isEmpty) return null;

    final upper = trimmed.toUpperCase();
    if (upper == 'STATIONARY' || upper == 'STATIONERY') return 'Stationery';
    if (upper == 'HOUSE HOLD' || upper == 'HOUSEHOLD') return 'Household';

    if (trimmed.contains('>')) {
      final parts = trimmed
          .split('>')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (parts.isEmpty) return null;
      final leaf = parts.last;
      if (leaf.length <= 28) return leaf;
      return parts.first.length <= 28 ? parts.first : leaf.substring(0, 28);
    }

    if (trimmed.contains(',')) {
      final parts = trimmed
          .split(',')
          .map(
            (s) => s
                .replaceAll(RegExp(r'^[a-z]{2}:', caseSensitive: false), '')
                .trim(),
          )
          .where((s) => s.isNotEmpty)
          .toList();
      if (parts.isEmpty) return null;
      return formatRetailTitle(_titleCase(parts.first));
    }

    final cleaned = trimmed
        .replaceAll(RegExp(r'^[a-z]{2}:', caseSensitive: false), '')
        .replaceAll('-', ' ')
        .trim();
    if (cleaned.isEmpty) return null;
    if (cleaned == cleaned.toUpperCase()) return formatRetailTitle(cleaned);
    return _titleCase(cleaned);
  }

  static String _titleCase(String input) {
    if (input.isEmpty) return input;
    return input
        .split(RegExp(r'\s+'))
        .map((w) {
          if (w.isEmpty) return w;
          if (w.toUpperCase() == w && w.length <= 4) return w;
          return '${w[0].toUpperCase()}${w.substring(1)}';
        })
        .join(' ');
  }

  /// Looks up a barcode across Sri Lankan & global retail registries to auto-fill
  /// Product Name, Selling Price (LKR), Category, Unit, and Candidate Images:
  /// 1. Ventro cloud catalog (`/api/catalog/barcode/:code` -> Neon DB + Sri Lankan POS stores)
  /// 2. Direct Sri Lankan retail catalogs (`mart.mrdeal.lk` & `acisbookstore.com` WooCommerce API)
  /// 3. UPCitemdb global retail UPC/EAN registry (with currency -> LKR price conversion)
  /// 4. Open Library ISBN registry (`978`/`979` books)
  /// 5. Open Products / Beauty / Food Facts
  /// 6. Automatic image search supplement if a product name was found without a photo
  static Future<BarcodeLookupResult> lookupByBarcode(
    String barcode, {
    ApiClient? api,
  }) async {
    final clean = barcode.trim();
    if (clean.length < 6) return const BarcodeLookupResult();

    String? bestName;
    int? bestPriceCents;
    String? bestCategory;
    String? bestUnit;
    final images = <String>[];

    void addImg(dynamic candidate, {bool allowDataUri = false}) {
      final s = candidate?.toString().trim() ?? '';
      if (allowDataUri && s.startsWith('data:image/')) {
        if (!images.contains(s)) images.add(s);
        return;
      }
      final valid = validImageUrl(s);
      if (valid != null && !images.contains(valid)) {
        images.add(valid);
      }
    }

    void absorbPriceRupees(dynamic rawRupees) {
      if (bestPriceCents != null && bestPriceCents! > 0) return;
      final parsed = rawRupees is num
          ? rawRupees.toDouble()
          : double.tryParse(rawRupees?.toString().trim() ?? '');
      if (parsed != null && parsed > 0) {
        bestPriceCents = (parsed * 100).round();
      }
    }

    // 1. Ventro Cloud Barcode Catalog (Neon DB + server-side Sri Lankan retail catalogs)
    if (api != null) {
      final catalog = await api.lookupCatalogBarcode(clean);
      if (catalog != null) {
        final cName = formatRetailTitle(catalog['name']?.toString() ?? '');
        final cCat = cleanCategoryLabel(catalog['category']?.toString());
        final cUnit = catalog['unit']?.toString().trim() ?? '';
        if (cName.isNotEmpty) bestName = cName;
        if (cCat != null && cCat.isNotEmpty) bestCategory = cCat;
        if (cUnit.isNotEmpty) bestUnit = cUnit;
        absorbPriceRupees(catalog['price']);
        addImg(catalog['image_url'], allowDataUri: true);
        final cImages = catalog['images'];
        if (cImages is List) {
          for (final u in cImages) {
            addImg(u, allowDataUri: true);
          }
        }
        if (bestName != null &&
            bestPriceCents != null &&
            bestPriceCents! > 0 &&
            images.isNotEmpty) {
          return BarcodeLookupResult(
            suggestedName: bestName,
            suggestedPriceCents: bestPriceCents,
            suggestedCategory: bestCategory,
            suggestedUnit: bestUnit,
            images: images.take(6).toList(),
          );
        }
      }
    }

    // 2. Direct Client-Side Sri Lankan Retail Barcode & LKR Price Lookups
    // (covers Atlas books, stationery, household, electronics, personal care, and local 479 items)
    if (bestName == null || bestPriceCents == null || images.isEmpty) {
      final slResults = await Future.wait([
        _lookupMrDealMartBarcode(clean),
        _lookupAcisBookstoreBarcode(clean),
      ]);
      for (final r in slResults) {
        if (r == null) continue;
        if (bestName == null &&
            r.suggestedName != null &&
            r.suggestedName!.isNotEmpty) {
          bestName = r.suggestedName;
        }
        if ((bestPriceCents == null || bestPriceCents! <= 0) &&
            r.suggestedPriceCents != null &&
            r.suggestedPriceCents! > 0) {
          bestPriceCents = r.suggestedPriceCents;
        }
        bestCategory ??= r.suggestedCategory;
        bestUnit ??= r.suggestedUnit;
        for (final img in r.images) {
          addImg(img);
        }
      }
      if (bestName != null &&
          bestPriceCents != null &&
          bestPriceCents! > 0 &&
          images.isNotEmpty) {
        return BarcodeLookupResult(
          suggestedName: bestName,
          suggestedPriceCents: bestPriceCents,
          suggestedCategory: bestCategory,
          suggestedUnit: bestUnit,
          images: images.take(6).toList(),
        );
      }
    }

    // 3. UPCitemdb Global Retail Lookup (electronics, imported stationery, tools, home, beauty, etc.)
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://api.upcitemdb.com/prod/trial/lookup',
        queryParameters: {'upc': clean},
      );
      final items = res.data?['items'];
      if (items is List && items.isNotEmpty) {
        for (final entry in items.whereType<Map>()) {
          final title = formatRetailTitle(entry['title']?.toString() ?? '');
          final brand = entry['brand']?.toString().trim() ?? '';
          if (bestName == null && title.isNotEmpty) {
            if (brand.isNotEmpty &&
                !title.toLowerCase().contains(brand.toLowerCase())) {
              bestName = '$brand $title';
            } else {
              bestName = title;
            }
          }
          bestCategory ??= cleanCategoryLabel(entry['category']?.toString());

          if (bestPriceCents == null || bestPriceCents! <= 0) {
            final currency = entry['currency']?.toString().trim() ?? '';
            final isSriLankanPrefix = clean.startsWith('479');
            // Avoid inflated overseas eBay export prices on local 479 barcodes unless priced in LKR
            if (!isSriLankanPrefix || currency.toUpperCase() == 'LKR') {
              num? rawPrice;
              String priceCurrency = currency;
              final offers = entry['offers'];
              if (offers is List) {
                for (final o in offers.whereType<Map>()) {
                  final p = o['price'];
                  if (p is num && p > 0) {
                    rawPrice = p;
                    final oc = o['currency']?.toString().trim() ?? '';
                    if (oc.isNotEmpty) priceCurrency = oc;
                    break;
                  }
                }
              }
              rawPrice ??= (entry['lowest_recorded_price'] as num?) ??
                  (entry['highest_recorded_price'] as num?);
              bestPriceCents = convertPriceToLkrCents(
                rawPrice,
                currency: priceCurrency,
              );
            }
          }

          final imgs = entry['images'];
          if (imgs is List) {
            for (final u in imgs) {
              addImg(u);
            }
          }
        }
      }
    } catch (_) {}

    // 4. Open Library ISBN Lookup for books & publications (978/979 EAN-13 or 10-digit ISBN)
    if ((bestName == null || images.isEmpty) &&
        (clean.startsWith('978') ||
            clean.startsWith('979') ||
            clean.length == 10)) {
      try {
        final key = 'ISBN:$clean';
        final res = await _dio.get<Map<String, dynamic>>(
          'https://openlibrary.org/api/books',
          queryParameters: {
            'bibkeys': key,
            'format': 'json',
            'jscmd': 'data',
          },
        );
        final book = res.data?[key];
        if (book is Map) {
          final title = book['title']?.toString().trim() ?? '';
          if (bestName == null && title.isNotEmpty) {
            bestName = title;
          }
          bestCategory ??= 'Books & Stationery';
          final cover = book['cover'];
          if (cover is Map) {
            addImg(cover['large'] ?? cover['medium'] ?? cover['small']);
          }
        }
      } catch (_) {}
    }

    // 5. Open Products Facts & Open Beauty Facts, with Open Food Facts as final fallback
    if (bestName == null || images.isEmpty) {
      const openHosts = [
        'https://world.openproductsfacts.org',
        'https://world.openbeautyfacts.org',
        'https://world.openfoodfacts.org',
      ];

      for (final host in openHosts) {
        if (host.contains('openfoodfacts') &&
            (bestName != null || images.isNotEmpty)) {
          break;
        }
        try {
          final res = await _dio.get<Map<String, dynamic>>(
            '$host/api/v2/product/${Uri.encodeComponent(clean)}',
            queryParameters: {
              'fields':
                  'product_name,generic_name,brands,categories,image_front_url,image_url',
            },
          );
          final data = res.data;
          if (data == null || data['status'] != 1) continue;
          final product = data['product'];
          if (product is! Map) continue;

          final rawName =
              (product['product_name'] ?? product['generic_name'])
                      ?.toString()
                      .trim() ??
                  '';
          final brand =
              product['brands']?.toString().split(',').first.trim() ?? '';
          if (bestName == null && rawName.isNotEmpty) {
            bestName = (brand.isNotEmpty &&
                    !rawName.toLowerCase().contains(brand.toLowerCase()))
                ? '$brand $rawName'
                : rawName;
          }
          bestCategory ??= cleanCategoryLabel(product['categories']?.toString());
          addImg(product['image_front_url']);
          addImg(product['image_url']);

          if (bestName != null && images.isNotEmpty) {
            break;
          }
        } catch (_) {}
      }
    }

    // 6. If barcode yielded a product name (e.g. from JoyFoodCity/UPC) without an image,
    // automatically search Sri Lankan & global image catalogs using that product name.
    if (bestName != null && bestName.trim().length >= 2 && images.isEmpty) {
      final foundImgs = await searchImages(
        name: bestName,
        skipBarcodeLookup: true,
        limit: 5,
      );
      for (final u in foundImgs) {
        addImg(u);
      }
    }

    return BarcodeLookupResult(
      suggestedName: bestName,
      suggestedPriceCents: bestPriceCents,
      suggestedCategory: bestCategory,
      suggestedUnit: bestUnit,
      images: images.take(6).toList(),
    );
  }

  /// Direct lookup on `mart.mrdeal.lk` for Sri Lankan & imported retail barcodes + LKR prices.
  static Future<BarcodeLookupResult?> _lookupMrDealMartBarcode(
    String code,
  ) async {
    try {
      final res = await _dio.get<String>(
        'https://mart.mrdeal.lk/product/x/${Uri.encodeComponent(code)}',
        options: Options(responseType: ResponseType.plain),
      );
      final html = res.data ?? '';
      if (html.isEmpty ||
          html.contains('<title>Server Error</title>') ||
          html.contains('<title>Not Found</title>')) {
        return null;
      }

      String rawTitle = '';
      final h3Match = RegExp(
        r'<h3[^>]*class="wrapper-heading"[^>]*>[\s\S]*?<a[^>]*>([\s\S]*?)</a>',
        caseSensitive: false,
      ).firstMatch(html);
      if (h3Match != null) {
        rawTitle = (h3Match.group(1) ?? '').replaceAll(RegExp(r'<[^>]+>'), '');
      } else {
        final ogTitle = RegExp(
          r'<meta\s+property="og:title"\s+content="([^"|]+)',
          caseSensitive: false,
        ).firstMatch(html);
        if (ogTitle != null) rawTitle = ogTitle.group(1) ?? '';
      }
      final name = formatRetailTitle(rawTitle);
      if (name.isEmpty) return null;

      final imgs = <String>[];
      final ogImg = RegExp(
        r'<meta\s+property="og:image"\s+content="([^"]+)"',
        caseSensitive: false,
      ).firstMatch(html);
      if (ogImg != null) {
        final u = validImageUrl(ogImg.group(1));
        if (u != null &&
            !u.toLowerCase().contains('logo') &&
            !u.toLowerCase().contains('no_image')) {
          imgs.add(u);
        }
      }

      int? priceCents;
      final priceMatch = RegExp(
        r'<span\s+class="new-price">\s*(?:LKR|Rs\.?)\s*([0-9,]+(?:\.[0-9]+)?)\s*</span>',
        caseSensitive: false,
      ).firstMatch(html);
      if (priceMatch != null) {
        final numStr = (priceMatch.group(1) ?? '').replaceAll(',', '');
        final parsed = double.tryParse(numStr);
        if (parsed != null && parsed > 0) {
          priceCents = (parsed * 100).round();
        }
      }

      String? category;
      final catMatch = RegExp(
        r'Category\s*:\s*<span[^>]*>\s*<a[^>]*>([^<]+)</a>',
        caseSensitive: false,
      ).firstMatch(html);
      if (catMatch != null) {
        category = cleanCategoryLabel(catMatch.group(1));
      }

      return BarcodeLookupResult(
        suggestedName: name,
        suggestedPriceCents: priceCents,
        suggestedCategory: category,
        suggestedUnit: 'pcs',
        images: imgs,
      );
    } catch (_) {
      return null;
    }
  }

  /// Direct lookup on `acisbookstore.com` WooCommerce Store API for Sri Lankan
  /// stationery, Atlas books, school & office supplies + LKR prices.
  static Future<BarcodeLookupResult?> _lookupAcisBookstoreBarcode(
    String code,
  ) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://acisbookstore.com/wp-json/wc/store/v1/products',
        queryParameters: {
          'search': code,
          'per_page': 5,
        },
      );
      final data = res.data;
      if (data is! List || data.isEmpty) return null;

      Map? matched;
      for (final entry in data.whereType<Map>()) {
        final sku = entry['sku']?.toString().trim() ?? '';
        final guid = entry['global_unique_id']?.toString().trim() ?? '';
        if (sku == code || guid == code) {
          matched = entry;
          break;
        }
      }
      matched ??= data.whereType<Map>().firstOrNull;
      if (matched == null) return null;

      final name = formatRetailTitle(matched['name']?.toString() ?? '');
      if (name.isEmpty) return null;

      int? priceCents;
      final prices = matched['prices'];
      if (prices is Map) {
        final minorRaw =
            prices['price'] ?? prices['sale_price'] ?? prices['regular_price'];
        final minorVal = double.tryParse(minorRaw?.toString() ?? '');
        final minorUnit =
            int.tryParse(prices['currency_minor_unit']?.toString() ?? '') ?? 2;
        if (minorVal != null && minorVal > 0) {
          if (minorUnit == 2) {
            priceCents = minorVal.round();
          } else {
            double divisor = 1;
            for (var i = 0; i < minorUnit; i++) {
              divisor *= 10;
            }
            priceCents = ((minorVal / divisor) * 100).round();
          }
        }
      }

      final imgs = <String>[];
      final rawImgs = matched['images'];
      if (rawImgs is List) {
        for (final img in rawImgs.whereType<Map>()) {
          final u = validImageUrl(img['src']);
          if (u != null && !imgs.contains(u)) imgs.add(u);
        }
      }

      String? category = 'Stationery';
      final cats = matched['categories'];
      if (cats is List && cats.isNotEmpty && cats.first is Map) {
        category = cleanCategoryLabel((cats.first as Map)['name']?.toString()) ??
            'Stationery';
      }

      return BarcodeLookupResult(
        suggestedName: name,
        suggestedPriceCents: priceCents,
        suggestedCategory: category,
        suggestedUnit: 'pcs',
        images: imgs,
      );
    } catch (_) {
      return null;
    }
  }

  /// Searches the internet for up to [limit] matching product image URLs across
  /// Sri Lankan retail catalogs (`acisbookstore.com`, `mart.mrdeal.lk`, `spar2u.lk`)
  /// and global product/object image databases (`upcitemdb`, `dummyjson`, `openverse`, `wikipedia`).
  static Future<List<String>> searchImages({
    String name = '',
    String barcode = '',
    int limit = 6,
    bool skipBarcodeLookup = false,
    ApiClient? api,
  }) async {
    final results = <String>[];

    void addUrl(dynamic candidate) {
      final url = validImageUrl(candidate);
      if (url != null && !results.contains(url)) {
        results.add(url);
      }
    }

    bool hitUpcItemDb = false;

    if (!skipBarcodeLookup && barcode.trim().length >= 6) {
      hitUpcItemDb = true;
      final byCode = await lookupByBarcode(barcode, api: api);
      for (final img in byCode.images) {
        if (img.startsWith('data:image/')) {
          if (!results.contains(img)) results.add(img);
        } else {
          addUrl(img);
        }
      }
      if (results.length >= limit) {
        return results.take(limit).toList();
      }
    }

    final rawName = name.trim();
    if (rawName.length < 2) {
      return results.take(limit).toList();
    }

    final baseName = rawName
        .replaceAll(
          RegExp(
            r'\b\d+(\.\d+)?\s*(kg|g|mg|l|ml|pcs|pack|box|pkt|mm|cm|m|inch|in|w|kw|v|mah|gb|tb|oz|pg|pgs|page|pages)\b',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final searchQuery = baseName.length >= 2 ? baseName : rawName;

    await Future.wait([
      _searchAcisBookstore(rawName, addUrl),
      _searchMrDealMart(searchQuery, addUrl),
      _searchSparSriLanka(searchQuery, addUrl),
      if (!skipBarcodeLookup && !hitUpcItemDb)
        _searchUpcItemDb(searchQuery, addUrl),
      _searchDummyJson(searchQuery, addUrl),
      _searchOpenverse(searchQuery, addUrl),
      _searchWikipedia(searchQuery, addUrl),
    ]);

    if (results.length < 2) {
      final words = searchQuery.split(' ').where((w) => w.length >= 2).toList();
      if (words.length > 2) {
        final firstTwo = words.take(2).join(' ');
        final lastTwo = words.sublist(words.length - 2).join(' ');
        await Future.wait([
          _searchMrDealMart(firstTwo, addUrl),
          _searchAcisBookstore(firstTwo, addUrl),
          _searchOpenverse(lastTwo, addUrl),
          _searchWikipedia(lastTwo, addUrl),
        ]);
      }
    }

    return results.take(limit).toList();
  }

  static Future<void> _searchAcisBookstore(
    String query,
    void Function(dynamic) addUrl,
  ) async {
    try {
      final res = await _dio.get<dynamic>(
        'https://acisbookstore.com/wp-json/wc/store/v1/products',
        queryParameters: {
          'search': query,
          'per_page': 4,
        },
      );
      final data = res.data;
      if (data is List) {
        for (final item in data.whereType<Map>()) {
          final imgs = item['images'];
          if (imgs is List && imgs.isNotEmpty && imgs.first is Map) {
            addUrl((imgs.first as Map)['src']);
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> _searchMrDealMart(
    String query,
    void Function(dynamic) addUrl,
  ) async {
    try {
      final res = await _dio.get<String>(
        'https://mart.mrdeal.lk/shop',
        queryParameters: {'keywords': query},
        options: Options(responseType: ResponseType.plain),
      );
      final html = res.data ?? '';
      if (html.isEmpty) return;
      final matches = RegExp(
        r'https://[0-9a-z.-]*bpos\.cloud/mrdeal/images/product/[^"\s>]+',
        caseSensitive: false,
      ).allMatches(html);
      var count = 0;
      for (final m in matches) {
        addUrl(m.group(0));
        if (++count >= 5) break;
      }
    } catch (_) {}
  }

  static Future<void> _searchSparSriLanka(
    String query,
    void Function(dynamic) addUrl,
  ) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://spar2u.lk/search/suggest.json',
        queryParameters: {
          'q': query,
          'resources[type]': 'product',
        },
      );
      final products = res.data?['resources']?['results']?['products'];
      if (products is List) {
        for (final p in products.take(4)) {
          if (p is Map) {
            addUrl(p['image']);
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> _searchUpcItemDb(
    String query,
    void Function(dynamic) addUrl,
  ) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://api.upcitemdb.com/prod/trial/search',
        queryParameters: {
          's': query,
          'type': 'product',
        },
      );
      final items = res.data?['items'];
      if (items is List) {
        for (final item in items.take(4)) {
          if (item is Map) {
            final imgs = item['images'];
            if (imgs is List && imgs.isNotEmpty) {
              addUrl(imgs.first);
            }
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> _searchDummyJson(
    String query,
    void Function(dynamic) addUrl,
  ) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://dummyjson.com/products/search',
        queryParameters: {
          'q': query,
          'limit': 3,
        },
      );
      final products = res.data?['products'];
      if (products is List) {
        for (final p in products) {
          if (p is Map) {
            addUrl(p['thumbnail']);
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> _searchWikipedia(
    String query,
    void Function(dynamic) addUrl,
  ) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://en.wikipedia.org/w/api.php',
        queryParameters: {
          'action': 'query',
          'generator': 'search',
          'gsrsearch': query,
          'gsrlimit': 3,
          'prop': 'pageimages',
          'piprop': 'thumbnail',
          'pithumbsize': 400,
          'format': 'json',
        },
      );
      final pages = res.data?['query']?['pages'];
      if (pages is Map) {
        final sorted = pages.values.whereType<Map>().toList()
          ..sort((a, b) {
            final ia = (a['index'] as num?)?.toInt() ?? 99;
            final ib = (b['index'] as num?)?.toInt() ?? 99;
            return ia.compareTo(ib);
          });
        for (final page in sorted) {
          final thumb = page['thumbnail'];
          if (thumb is Map) {
            addUrl(thumb['source']);
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> _searchOpenverse(
    String query,
    void Function(dynamic) addUrl,
  ) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://api.openverse.org/v1/images/',
        queryParameters: {
          'q': query,
          'page_size': 4,
        },
      );
      final list = res.data?['results'];
      if (list is List) {
        for (final item in list) {
          if (item is Map) {
            addUrl(item['thumbnail'] ?? item['url']);
          }
        }
      }
    } catch (_) {}
  }

  /// Validates an HTTP(S) image URL, rejecting vector `.svg` icons (including
  /// rasterized `.svg.png` icons) and placeholder pixels.
  static String? validImageUrl(dynamic value) {
    final s = value?.toString().trim() ?? '';
    if (s.startsWith('https://') || s.startsWith('http://')) {
      final lower = s.toLowerCase();
      if (lower.contains('.svg')) return null;
      if (lower.contains('spacer.gif') ||
          lower.contains('placeholder') ||
          lower.contains('no_image')) {
        return null;
      }
      return s;
    }
    return null;
  }

  // --- Local Persistence & Offline Image Caching ---

  static Future<File> _registryFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/item_images.json');
  }

  static Future<Map<String, String>> _loadRegistry() async {
    try {
      final file = await _registryFile();
      if (!await file.exists()) return {};
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return decoded.map(
          (k, v) => MapEntry(k.toString(), v.toString()),
        );
      }
    } catch (_) {}
    return {};
  }

  static Future<void> _saveRegistry(Map<String, String> map) async {
    try {
      final file = await _registryFile();
      await file.writeAsString(jsonEncode(map), flush: true);
    } catch (_) {}
  }

  /// Downloads [remoteUrl] to local storage (so it works offline) and records
  /// the mapping for [itemId] and [barcode]. Returns the local file path (or [remoteUrl] if download failed).
  static Future<String> persistItemImage({
    required String itemId,
    required String barcode,
    required String remoteUrl,
  }) async {
    final trimmed = remoteUrl.trim();
    if (trimmed.isEmpty) return '';

    if (trimmed.startsWith('data:image/')) {
      return trimmed;
    }

    String resolvedPath = trimmed;

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      try {
        final dir = await getApplicationSupportDirectory();
        final imgDir = Directory('${dir.path}/product_images');
        if (!await imgDir.exists()) {
          await imgDir.create(recursive: true);
        }
        final safeId = (itemId.isNotEmpty ? itemId : barcode)
            .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
        final filePath =
            '${imgDir.path}/${safeId}_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final response = await _dio.get<List<int>>(
          trimmed,
          options: Options(responseType: ResponseType.bytes),
        );
        final bytes = response.data;
        if (bytes != null && bytes.isNotEmpty) {
          final file = File(filePath);
          await file.writeAsBytes(bytes, flush: true);
          resolvedPath = file.path;
        }
      } catch (_) {}
    }

    final registry = await _loadRegistry();
    if (itemId.trim().isNotEmpty) {
      registry['id:${itemId.trim()}'] = resolvedPath;
    }
    if (barcode.trim().isNotEmpty) {
      registry['bc:${barcode.trim()}'] = resolvedPath;
    }
    await _saveRegistry(registry);
    return resolvedPath;
  }

  /// Attaches saved local/remote image paths to a list of [Item]s.
  static Future<List<Item>> enrichItems(List<Item> items) async {
    final registry = await _loadRegistry();
    if (registry.isEmpty) return items;
    return items.map((item) {
      if (item.imageUrl.isNotEmpty) return item;
      final saved = registry['id:${item.id}'] ??
          (item.barcode.isNotEmpty ? registry['bc:${item.barcode}'] : null);
      if (saved != null && saved.isNotEmpty) {
        return item.copyWith(imageUrl: saved);
      }
      return item;
    }).toList();
  }
}
