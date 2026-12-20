import 'package:flutter/material.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../data/product_service.dart';

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final ProductService _productService = ProductService();
  List<Map<String, dynamic>> _products = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadProducts();
  }

  Future<void> _loadProducts() async {
    setState(() => _isLoading = true);
    final prods = await _productService.getProducts();
    if (mounted) {
      setState(() {
        _products = prods;
        _isLoading = false;
      });
    }
  }

  void _showAddEditProductModal([Map<String, dynamic>? product]) {
    final nameCtrl = TextEditingController(text: product?['name'] ?? '');
    final priceCtrl = TextEditingController(text: product != null ? product['selling_price'].toString() : '');
    final descCtrl = TextEditingController(text: product?['description'] ?? '');
    final isEdit = product != null;

    showDialog(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          title: Text(isEdit ? 'Edit Product' : 'Add New Product'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Product Name'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: priceCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Selling Price (LKR)', prefixText: 'LKR '),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(labelText: 'Description (Optional)'),
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx),
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
                elevation: isDark ? 2 : 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final price = Formatters.parseDouble(priceCtrl.text);
                if (name.isEmpty || price < 0) return;

                try {
                  if (isEdit) {
                    await _productService.updateProduct(
                      id: product['id'] as int,
                      name: name,
                      newPrice: price,
                      description: descCtrl.text.trim(),
                    );
                  } else {
                    await _productService.createProduct(
                      name: name,
                      sellingPrice: price,
                      description: descCtrl.text.trim(),
                    );
                  }
                  FeedbackService.instance.actionSuccess();
                  Navigator.pop(ctx);
                  _loadProducts();
                } catch (e) {
                  FeedbackService.instance.errorAlert();
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger),
                  );
                }
              },
            ),
          ],
        );
      },
    );
  }

  void _showPriceHistory(int productId, String productName) async {
    final history = await _productService.getPriceHistory(productId);
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$productName - Price History'),
        content: SizedBox(
          width: double.maxFinite,
          child: history.isEmpty
              ? const Text('No price changes recorded.')
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: history.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, idx) {
                    final h = history[idx];
                    final oldP = (h['old_price'] as num).toDouble();
                    final newP = (h['new_price'] as num).toDouble();
                    final changedAt = h['changed_at'] as String;
                    final reason = h['reason'] ?? 'Price update';
                    return ListTile(
                      dense: true,
                      title: Text('${Formatters.currency(oldP)} → ${Formatters.currency(newP)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Text('$reason\n${Formatters.displayDateTime(changedAt)}', style: const TextStyle(fontSize: 11)),
                    );
                  },
                ),
        ),
        actions: [
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).brightness == Brightness.dark ? AppColors.highlightYellow : AppColors.primary,
              foregroundColor: Theme.of(context).brightness == Brightness.dark ? AppColors.primaryDark : Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            ),
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Products & Selling Prices'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _products.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, idx) {
                final p = _products[idx];
                final id = p['id'] as int;
                final name = p['name'] as String;
                final price = (p['selling_price'] as num).toDouble();
                final desc = p['description'] ?? '';
                final isActive = (p['is_active'] as int) == 1;

                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    title: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  name,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                    color: isDark ? AppColors.textDark : AppColors.darkText,
                                  ),
                                ),
                              ),
                              if (!isActive)
                                Container(
                                  margin: const EdgeInsets.only(left: 6),
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isDark ? AppColors.borderDark : Colors.grey.shade300,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'Inactive',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: isDark ? AppColors.secondaryTextDark : Colors.black54,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: (isDark ? AppColors.highlightYellow : AppColors.primary).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            Formatters.currency(price),
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              color: isDark ? AppColors.highlightYellow : AppColors.primary,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      ],
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (desc.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            desc,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.edit, size: 15),
                                label: const Text('Edit', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                                  backgroundColor: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                                  side: BorderSide(
                                    color: isDark ? AppColors.highlightYellow.withValues(alpha: 0.65) : AppColors.primary.withValues(alpha: 0.5),
                                    width: 1.2,
                                  ),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                ),
                                onPressed: () => _showAddEditProductModal(p),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.history, size: 15),
                                label: const Text('History', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: isDark ? AppColors.highlightOrange : AppColors.primary,
                                  backgroundColor: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                                  side: BorderSide(
                                    color: isDark ? AppColors.highlightOrange.withValues(alpha: 0.65) : AppColors.primary.withValues(alpha: 0.5),
                                    width: 1.2,
                                  ),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                ),
                                onPressed: () => _showPriceHistory(id, name),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
        foregroundColor: isDark ? const Color(0xFF160E0A) : Colors.white,
        onPressed: () => _showAddEditProductModal(),
        child: const Icon(Icons.add),
      ),
    );
  }
}
