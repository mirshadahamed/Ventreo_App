import 'dart:io';

import 'package:flutter/material.dart';

import '../core/app_theme.dart';
import '../core/models.dart';
import '../core/money.dart';
import '../core/product_image_service.dart';
import 'ui_kit.dart';

/// Maps a category name to a representative retail icon.
IconData categoryIcon(String category) {
  final c = category.toLowerCase();
  if (c.contains('electr') ||
      c.contains('mobile') ||
      c.contains('phone') ||
      c.contains('comput') ||
      c.contains('cable') ||
      c.contains('batter') ||
      c.contains('audio') ||
      c.contains('gadget')) {
    return Icons.devices_other_outlined;
  }
  if (c.contains('hardw') ||
      c.contains('tool') ||
      c.contains('plumb') ||
      c.contains('paint') ||
      c.contains('construct')) {
    return Icons.handyman_outlined;
  }
  if (c.contains('station') ||
      c.contains('book') ||
      c.contains('office') ||
      c.contains('pen') ||
      c.contains('paper') ||
      c.contains('school')) {
    return Icons.menu_book_outlined;
  }
  if (c.contains('beaut') ||
      c.contains('cosmet') ||
      c.contains('care') ||
      c.contains('skin') ||
      c.contains('hair')) {
    return Icons.spa_outlined;
  }
  if (c.contains('cloth') ||
      c.contains('apparel') ||
      c.contains('fashion') ||
      c.contains('shoe') ||
      c.contains('wear') ||
      c.contains('bag')) {
    return Icons.checkroom_outlined;
  }
  if (c.contains('home') ||
      c.contains('kitchen') ||
      c.contains('applian') ||
      c.contains('furnit') ||
      c.contains('light')) {
    return Icons.chair_outlined;
  }
  if (c.contains('toy') ||
      c.contains('game') ||
      c.contains('sport') ||
      c.contains('gift')) {
    return Icons.toys_outlined;
  }
  if (c.contains('pharm') || c.contains('health') || c.contains('medic')) {
    return Icons.medical_services_outlined;
  }
  if (c.contains('auto') || c.contains('car') || c.contains('motor')) {
    return Icons.build_circle_outlined;
  }
  if (c.contains('clean') || c.contains('house')) {
    return Icons.cleaning_services_outlined;
  }
  if (c.contains('bever') || c.contains('drink') || c.contains('tea')) {
    return Icons.local_cafe_outlined;
  }
  if (c.contains('grocer') || c.contains('rice')) {
    return Icons.shopping_basket_outlined;
  }
  if (c.contains('dairy') || c.contains('milk') || c.contains('egg')) {
    return Icons.egg_outlined;
  }
  if (c.contains('snack') || c.contains('biscuit')) return Icons.cookie_outlined;
  if (c.contains('fruit') || c.contains('veg') || c.contains('essential')) {
    return Icons.eco_outlined;
  }
  if (c.contains('bak') || c.contains('bread')) {
    return Icons.bakery_dining_outlined;
  }
  return Icons.category_outlined;
}

/// Product photo loaded from cached local file, internet URL, or
/// bundled `assets/products/<barcode>.png`, falling back to a category tile.
class ProductImage extends StatelessWidget {
  const ProductImage({
    super.key,
    required this.item,
    this.fit = BoxFit.contain,
  });

  final Item item;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final fallback = _ProductPlaceholder(item: item);
    final url = item.imageUrl.trim();

    if (url.isNotEmpty) {
      final dataBytes = ProductImageService.decodeDataUri(url);
      if (dataBytes != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.memory(
            dataBytes,
            fit: fit,
            errorBuilder: (_, _, _) => _bundledOrFallback(fallback),
          ),
        );
      }
      if (url.startsWith('http://') || url.startsWith('https://')) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.network(
            url,
            fit: fit,
            headers: const {'User-Agent': ProductImageService.userAgent},
            loadingBuilder: (context, child, progress) {
              if (progress == null) return child;
              return const Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              );
            },
            errorBuilder: (_, _, _) => _bundledOrFallback(fallback),
          ),
        );
      }
      final file = File(url);
      if (file.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.file(
            file,
            fit: fit,
            errorBuilder: (_, _, _) => _bundledOrFallback(fallback),
          ),
        );
      }
    }

    return _bundledOrFallback(fallback);
  }

  Widget _bundledOrFallback(Widget fallback) {
    final code = item.barcode.trim();
    if (code.isEmpty) return fallback;
    return Image.asset(
      'assets/products/$code.png',
      fit: fit,
      errorBuilder: (_, _, _) => fallback,
    );
  }
}

class _ProductPlaceholder extends StatelessWidget {
  const _ProductPlaceholder({required this.item});

  final Item item;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.primary.withValues(alpha: 0.10),
            AppColors.primary.withValues(alpha: 0.22),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Center(
        child: Icon(
          categoryIcon(item.category),
          size: 46,
          color: AppColors.primary,
        ),
      ),
    );
  }
}

/// Grid / list segmented toggle.
class ViewToggle extends StatelessWidget {
  const ViewToggle({super.key, required this.isGrid, required this.onChanged});

  final bool isGrid;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget seg(IconData icon, bool selected, bool value) {
      return InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => onChanged(value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 42,
          height: 34,
          decoration: BoxDecoration(
            gradient: selected ? AppColors.brand : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            icon,
            size: 20,
            color: selected ? Colors.white : AppColors.ink,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg(Icons.grid_view_rounded, isGrid, true),
          seg(Icons.view_list_rounded, !isGrid, false),
        ],
      ),
    );
  }
}

/// Large product tile used in the billing grid.
class ProductGridCard extends StatefulWidget {
  const ProductGridCard({
    super.key,
    required this.item,
    required this.onAdd,
    this.cartQty,
  });

  final Item item;
  final VoidCallback onAdd;
  final double? cartQty;

  @override
  State<ProductGridCard> createState() => _ProductGridCardState();
}

class _ProductGridCardState extends State<ProductGridCard> {
  bool _favorite = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final inCart = widget.cartQty != null && widget.cartQty! > 0;
    final code = item.barcode.isNotEmpty
        ? item.barcode
        : (item.sku.isNotEmpty ? item.sku : '—');

    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: inCart
              ? AppColors.primary.withValues(alpha: 0.55)
              : AppColors.line,
          width: inCart ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onAdd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                      child: ProductImage(item: item),
                    ),
                  ),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => setState(() => _favorite = !_favorite),
                      icon: Icon(
                        _favorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: _favorite ? AppColors.danger : AppColors.ink,
                        size: 22,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 10, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      const Icon(
                        Icons.view_week_outlined,
                        size: 14,
                        color: AppColors.muted,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  StockBadge(item: item),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            Money.format(item.price),
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primaryDeep,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      _CartButton(
                        qty: widget.cartQty,
                        onTap: widget.onAdd,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CartButton extends StatelessWidget {
  const _CartButton({required this.qty, required this.onTap});

  final double? qty;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final inCart = qty != null && qty! > 0;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: AppColors.brand,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: AppColors.primary.withValues(alpha: 0.30),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: const SizedBox(
                width: 44,
                height: 38,
                child: Icon(
                  Icons.shopping_cart_outlined,
                  color: Colors.white,
                  size: 21,
                ),
              ),
            ),
          ),
        ),
        if (inCart)
          Positioned(
            top: -7,
            right: -6,
            child: Container(
              constraints: const BoxConstraints(minWidth: 20),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.primary, width: 1.5),
              ),
              child: Text(
                QtyHelper.format(qty!),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.primaryDeep,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Orange initials badge used for the signed-in user.
class InitialsBadge extends StatelessWidget {
  const InitialsBadge({super.key, required this.name, this.size = 48});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final words =
        name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final initials = words.isEmpty
        ? '?'
        : words.take(2).map((w) => w[0].toUpperCase()).join();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: AppColors.brand,
        borderRadius: BorderRadius.circular(size * 0.32),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.30),
            blurRadius: 12,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Text(
        initials,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: size * 0.36,
        ),
      ),
    );
  }
}
