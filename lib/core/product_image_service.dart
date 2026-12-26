import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'models.dart';

/// Automatically discovers product images from public grocery & media databases
/// (Open Food Facts, Open Beauty/Products Facts, Wikipedia, and Openverse)
/// and caches downloaded photos locally for instant offline POS display.
class ProductImageService {
  ProductImageService._();

  static const String userAgent = 'VentreoMobile/1.0 (https://dattreo.com)';

  static const Set<String> bundledBarcodes = {
    '4791111000011',
    '4791111000028',
    '4791111000035',
    '4791111000042',
  };

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 7),
      headers: {
        'User-Agent': userAgent,
        'Accept': 'application/json',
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

  /// Looks up a product barcode across Open Food / Beauty / Products Facts.
  /// Returns an image URL and optional suggested product name if found.
  static Future<({String? imageUrl, String? suggestedName})> lookupByBarcode(
    String barcode,
  ) async {
    final clean = barcode.trim();
    if (clean.length < 6) return (imageUrl: null, suggestedName: null);

    const hosts = [
      'https://world.openfoodfacts.org',
      'https://world.openbeautyfacts.org',
      'https://world.openproductsfacts.org',
    ];

    for (final host in hosts) {
      try {
        final res = await _dio.get<Map<String, dynamic>>(
          '$host/api/v2/product/${Uri.encodeComponent(clean)}',
          queryParameters: {
            'fields': 'product_name,image_front_url,image_url',
          },
        );
        final data = res.data;
        if (data == null || data['status'] != 1) continue;
        final product = data['product'];
        if (product is! Map) continue;
        final img = _validHttpUrl(
          product['image_front_url'] ?? product['image_url'],
        );
        final name = product['product_name']?.toString().trim();
        if (img != null || (name != null && name.isNotEmpty)) {
          return (imageUrl: img, suggestedName: name);
        }
      } catch (_) {
        // Continue to next registry.
      }
    }

    return (imageUrl: null, suggestedName: null);
  }

  /// Searches the internet for up to [limit] matching product image URLs
  /// using barcode first, then product name across grocery & general image APIs.
  static Future<List<String>> searchImages({
    String name = '',
    String barcode = '',
    int limit = 6,
  }) async {
    final results = <String>[];

    void addUrl(dynamic candidate) {
      final url = _validHttpUrl(candidate);
      if (url != null && !results.contains(url)) {
        results.add(url);
      }
    }

    // 1. Exact barcode lookup first if barcode looks like EAN/UPC.
    if (barcode.trim().length >= 8) {
      final byCode = await lookupByBarcode(barcode);
      addUrl(byCode.imageUrl);
    }

    final rawName = name.trim();
    if (rawName.length < 2) {
      return results.take(limit).toList();
    }

    // Strip trailing pack sizes like "400g", "1.5L", "500 ml", "1kg" for broader fallback queries.
    final baseName = rawName
        .replaceAll(
          RegExp(
            r'\b\d+(\.\d+)?\s*(kg|g|mg|l|ml|pcs|pack|box|pkt)\b',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final searchQuery = baseName.length >= 2 ? baseName : rawName;

    // 2. Open Food Facts v2 Search + Wikipedia PageImages in parallel.
    await Future.wait([
      _searchOpenFoodFacts(rawName, addUrl),
      if (baseName != rawName && baseName.length >= 2)
        _searchOpenFoodFacts(baseName, addUrl),
      _searchWikipedia(searchQuery, addUrl),
    ]);

    // 3. Fallback to Openverse Creative Commons search if still empty.
    if (results.length < 2) {
      await _searchOpenverse(searchQuery, addUrl);
    }

    return results.take(limit).toList();
  }

  static Future<void> _searchOpenFoodFacts(
    String query,
    void Function(dynamic) addUrl,
  ) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://search.openfoodfacts.org/search',
        queryParameters: {
          'q': query,
          'page_size': 5,
          'fields': 'image_front_url,image_front_small_url',
        },
      );
      final hits = res.data?['hits'];
      if (hits is List) {
        for (final h in hits) {
          if (h is Map) {
            addUrl(h['image_front_url'] ?? h['image_front_small_url']);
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
          'gsrlimit': 4,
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

  static String? _validHttpUrl(dynamic value) {
    final s = value?.toString().trim() ?? '';
    if (s.startsWith('https://') || s.startsWith('http://')) {
      if (s.toLowerCase().endsWith('.svg')) return null;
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

    // Base64 data URIs from phone camera/gallery are already self-contained and stored in Neon.
    if (trimmed.startsWith('data:image/')) {
      return trimmed;
    }

    String resolvedPath = trimmed;

    // Download image bytes locally if it's a remote URL.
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
      } catch (_) {
        // Keep remote HTTPS URL as fallback if file download fails.
      }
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
