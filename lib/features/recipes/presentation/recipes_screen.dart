import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../ingredients/data/ingredient_service.dart';
import '../../products/data/product_service.dart';
import '../data/recipe_service.dart';

class RecipesScreen extends StatefulWidget {
  const RecipesScreen({super.key});

  @override
  State<RecipesScreen> createState() => _RecipesScreenState();
}

class _RecipesScreenState extends State<RecipesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final ProductService _productService = ProductService();
  final RecipeService _recipeService = RecipeService();
  final IngredientService _ingredientService = IngredientService();

  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _liveMargins = [];
  Map<int, Map<String, dynamic>> _activeVersions = {};
  Map<int, List<Map<String, dynamic>>> _recipeItems = {};
  double _minMarginThreshold = 30.0;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadAllRecipes();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAllRecipes() async {
    setState(() => _isLoading = true);
    final prods = await _productService.getProducts();
    final margins = await _recipeService.getLiveProductMargins();
    final threshold = await _recipeService.getMinMarginThreshold();
    final versions = <int, Map<String, dynamic>>{};
    final itemsMap = <int, List<Map<String, dynamic>>>{};

    for (final p in prods) {
      final pid = p['id'] as int;
      final recipe = await _recipeService.getRecipeForProduct(pid);
      if (recipe != null) {
        final ver = await _recipeService.getActiveRecipeVersion(recipe['id'] as int);
        if (ver != null) {
          final vid = ver['id'] as int;
          versions[pid] = ver;
          final items = await _recipeService.getRecipeItems(vid);
          itemsMap[pid] = items;
        }
      }
    }

    if (mounted) {
      setState(() {
        _products = prods;
        _liveMargins = margins;
        _minMarginThreshold = threshold;
        _activeVersions = versions;
        _recipeItems = itemsMap;
        _isLoading = false;
      });
    }
  }

  Future<void> _editThresholdDialog() async {
    final ctrl = TextEditingController(text: _minMarginThreshold.toStringAsFixed(0));
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    final nextThreshold = await showDialog<double>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Low Margin Alert Threshold'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Minimum Healthy Margin (%)',
            suffixText: '%',
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dlgCtx),
            style: OutlinedButton.styleFrom(
              foregroundColor: subColor,
              side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
            ),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor,
              foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
            ),
            onPressed: () => Navigator.pop(dlgCtx, Formatters.parseDouble(ctrl.text)),
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (nextThreshold != null && nextThreshold >= 0) {
      await _recipeService.setMinMarginThreshold(nextThreshold);
      FeedbackService.instance.actionSuccess();
      await _loadAllRecipes();
    }
  }

  Future<void> _editSellingPriceDialog(Map<String, dynamic> marginItem) async {
    final pid = marginItem['product_id'] as int;
    final name = marginItem['product_name'] as String;
    final desc = marginItem['description'] as String? ?? '';
    final curPrice = (marginItem['selling_price'] as num).toDouble();

    final ctrl = TextEditingController(
      text: curPrice % 1 == 0 ? curPrice.toInt().toString() : curPrice.toStringAsFixed(2),
    );
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    final updatedPrice = await showDialog<double>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text('Update Price: $name'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Selling Price (LKR)',
            prefixText: 'LKR ',
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dlgCtx),
            style: OutlinedButton.styleFrom(
              foregroundColor: subColor,
              side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
            ),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor,
              foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
            ),
            onPressed: () => Navigator.pop(dlgCtx, Formatters.parseDouble(ctrl.text)),
            child: const Text('Update Price', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (updatedPrice != null && updatedPrice > 0) {
      await _productService.updateProduct(
        id: pid,
        name: name,
        newPrice: updatedPrice,
        description: desc,
        priceChangeReason: 'Adjusted from Recipe & Margin Costing',
      );
      await HapticFeedback.lightImpact();
      FeedbackService.instance.actionSuccess();
      await _loadAllRecipes();
    }
  }

  void _showEditRecipeDialog(int productId, String productName) async {
    final allIngredients = await _ingredientService.getIngredients(activeOnly: true);
    final currentItems = _recipeItems[productId] ?? [];
    final recipe = await _recipeService.getRecipeForProduct(productId);
    if (recipe == null) return;

    int rowCounter = 0;
    final itemsToEdit = currentItems.map((it) {
      return {
        'uid': rowCounter++,
        'ingredient_id': it['ingredient_id'] as int,
        'quantity': (it['quantity'] as num).toDouble(),
        'unit': it['unit'] as String,
      };
    }).toList();

    DateTime effectiveDate = DateTime.now();

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(context).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Configure Recipe: $productName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const SizedBox(height: 6),
                    Text('Changes save as a new version. Historical sales preserve previous versions.', style: TextStyle(fontSize: 11, color: AppColors.subtext(context))),
                    const Divider(height: 20),
                    ...itemsToEdit.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final it = entry.value;
                      final rowUid = it['uid'] as int;
                      final ingId = it['ingredient_id'] as int;
                      final ing = allIngredients.firstWhere((i) => i['id'] == ingId, orElse: () => {'name': 'Item $ingId', 'measurement_unit': 'units'});

                      return Padding(
                        key: ValueKey('recipe_row_$rowUid'),
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: DropdownButtonFormField<int>(
                                value: ingId,
                                isDense: true,
                                decoration: const InputDecoration(
                                  contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                ),
                                items: allIngredients.map((i) {
                                  return DropdownMenuItem<int>(
                                    value: i['id'] as int,
                                    child: Text(
                                      i['name'] as String,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                    ),
                                  );
                                }).toList(),
                                onChanged: (newId) {
                                  if (newId != null) {
                                    final selected = allIngredients.firstWhere((i) => i['id'] == newId);
                                    setModalState(() {
                                      it['ingredient_id'] = newId;
                                      it['unit'] = selected['measurement_unit'] as String;
                                    });
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: TextFormField(
                                initialValue: it['quantity'].toString(),
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                decoration: InputDecoration(
                                  suffixText: it['unit'] as String? ?? ing['measurement_unit'],
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                ),
                                onChanged: (v) {
                                  it['quantity'] = Formatters.parseDouble(v);
                                },
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, color: AppColors.danger, size: 20),
                              onPressed: () {
                                setModalState(() => itemsToEdit.removeAt(idx));
                              },
                            ),
                          ],
                        ),
                      );
                    }),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('Add Ingredient to Recipe'),
                      onPressed: () {
                        if (allIngredients.isNotEmpty) {
                          final existingIds = itemsToEdit.map((e) => e['ingredient_id'] as int).toSet();
                          final candidate = allIngredients.firstWhere(
                            (i) => !existingIds.contains(i['id']),
                            orElse: () => allIngredients.first,
                          );
                          setModalState(() {
                            itemsToEdit.add({
                              'uid': rowCounter++,
                              'ingredient_id': candidate['id'] as int,
                              'quantity': 1.0,
                              'unit': candidate['measurement_unit'] as String,
                            });
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                          foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
                          elevation: isDark ? 2 : 0,
                        ),
                        child: const Text('Save as New Recipe Version', style: TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          final validItems = itemsToEdit
                              .where((e) => (e['quantity'] as num).toDouble() > 0)
                              .toList();
                          if (validItems.isEmpty) return;

                          await _recipeService.createNewRecipeVersion(
                            recipeId: recipe['id'] as int,
                            items: validItems,
                            effectiveFrom: Formatters.date(effectiveDate),
                            notes: 'Updated recipe for $productName',
                          );
                          FeedbackService.instance.actionSuccess();
                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                          }
                          await _loadAllRecipes();
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Recipes & Live Margins'),
        actions: [
          IconButton(
            icon: const Icon(Icons.tune_rounded),
            tooltip: 'Margin Alert Threshold',
            onPressed: _editThresholdDialog,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(38),
          child: SizedBox(
            height: 38,
            child: TabBar(
              controller: _tabController,
              labelColor: accentColor,
              unselectedLabelColor: subColor,
              indicatorColor: accentColor,
              indicatorWeight: 2.5,
              tabs: const [
                Tab(height: 36, text: 'Item Margins'),
                Tab(height: 36, text: 'BOM Formulations'),
              ],
            ),
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildLiveMarginsTab(),
                _buildFormulationsTab(),
              ],
            ),
    );
  }

  Widget _buildLiveMarginsTab() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _liveMargins.length + 1,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (ctx, idx) {
        if (idx == 0) {
          final lowCount = _liveMargins.where((m) => m['is_low_margin'] == true).length;
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _editThresholdDialog,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: isDark ? AppColors.borderDark : AppColors.borderLight),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      lowCount > 0
                          ? '$lowCount item${lowCount == 1 ? '' : 's'} below ${_minMarginThreshold.toStringAsFixed(0)}% margin target'
                          : 'Costs auto-sync from latest confirmed purchases (Target ≥ ${_minMarginThreshold.toStringAsFixed(0)}%)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: lowCount > 0
                            ? (isDark ? AppColors.highlightOrange : AppColors.warning)
                            : subColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Threshold: ${_minMarginThreshold.toStringAsFixed(0)}%',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: accentColor),
                  ),
                ],
              ),
            ),
          );
        }

        final m = _liveMargins[idx - 1];
        final pid = m['product_id'] as int;
        final name = m['product_name'] as String;
        final prodCost = (m['production_cost'] as num).toDouble();
        final sellPrice = (m['selling_price'] as num).toDouble();
        final profit = (m['unit_profit'] as num).toDouble();
        final marginPct = (m['margin_percent'] as num).toDouble();
        final isLow = m['is_low_margin'] == true;
        final breakdown = (m['items'] as List<dynamic>).cast<Map<String, dynamic>>();

        final marginColor = isLow
            ? (marginPct < 15 ? (isDark ? AppColors.highlightRed : AppColors.danger) : (isDark ? AppColors.highlightOrange : AppColors.warning))
            : (isDark ? AppColors.highlightGreen : AppColors.success);

        return Card(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: isLow
                  ? marginColor.withValues(alpha: 0.7)
                  : (isDark ? AppColors.borderDark : AppColors.borderLight),
              width: isLow ? 1.4 : 1.0,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      decoration: BoxDecoration(
                        color: marginColor.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        prodCost > 0 ? '${marginPct.toStringAsFixed(1)}% Margin' : 'No Cost Data',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: marginColor),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _buildMetricBox(
                      label: 'Production Cost',
                      value: Formatters.currency(prodCost),
                      valueColor: isDark ? AppColors.highlightOrange : AppColors.warning,
                      subColor: subColor,
                    ),
                    _buildMetricBox(
                      label: 'Selling Price',
                      value: Formatters.currency(sellPrice),
                      valueColor: accentColor,
                      subColor: subColor,
                    ),
                    _buildMetricBox(
                      label: 'Unit Profit',
                      value: Formatters.currency(profit),
                      valueColor: marginColor,
                      subColor: subColor,
                    ),
                  ],
                ),
                if (breakdown.isNotEmpty) ...[
                  const Divider(height: 18),
                  ...breakdown.map((it) {
                    final lineCost = (it['line_cost'] as num).toDouble();
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              '${it['ingredient_name']} (${Formatters.quantity(it['quantity'], it['unit'])})',
                              style: TextStyle(fontSize: 12, color: subColor),
                            ),
                          ),
                          Text(
                            Formatters.currency(lineCost),
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.sell_outlined, size: 15),
                          label: const Text('Selling Price', style: TextStyle(fontSize: 12.5)),
                          onPressed: () => _editSellingPriceDialog(m),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.edit_outlined, size: 15),
                          label: const Text('Edit Recipe', style: TextStyle(fontSize: 12.5)),
                          onPressed: () => _showEditRecipeDialog(pid, name),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildMetricBox({
    required String label,
    required String value,
    required Color valueColor,
    required Color subColor,
  }) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 10.5, color: subColor)),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: valueColor),
          ),
        ],
      ),
    );
  }

  Widget _buildFormulationsTab() {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _products.length,
      separatorBuilder: (_, __) => const SizedBox(height: 14),
      itemBuilder: (ctx, idx) {
        final p = _products[idx];
        final pid = p['id'] as int;
        final name = p['name'] as String;
        final ver = _activeVersions[pid];
        final items = _recipeItems[pid] ?? [];

        return Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    if (ver != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: (Theme.of(context).brightness == Brightness.dark ? AppColors.highlightYellow : AppColors.primary).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'Version ${ver['version_number']}',
                          style: TextStyle(
                            color: Theme.of(context).brightness == Brightness.dark ? AppColors.highlightYellow : AppColors.primary,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ],
                ),
                if (ver != null) ...[
                  const SizedBox(height: 2),
                  Text('Effective From: ${ver['effective_from']}', style: TextStyle(fontSize: 11, color: AppColors.subtext(context))),
                ],
                const Divider(height: 20),
                if (items.isEmpty)
                  Text('No ingredients configured.', style: TextStyle(fontSize: 12, color: AppColors.subtext(context)))
                else
                  ...items.map((it) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(it['ingredient_name'], style: const TextStyle(fontSize: 13)),
                          Text(
                            Formatters.quantity(it['quantity'], it['unit']),
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ],
                      ),
                    );
                  }),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 46,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.edit, size: 15),
                    label: const Text('Edit Recipe Formulation', style: TextStyle(fontWeight: FontWeight.w700)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).brightness == Brightness.dark ? AppColors.highlightYellow : AppColors.primary,
                      backgroundColor: Theme.of(context).brightness == Brightness.dark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                      side: BorderSide(
                        color: Theme.of(context).brightness == Brightness.dark
                            ? AppColors.highlightYellow.withValues(alpha: 0.65)
                            : AppColors.primary.withValues(alpha: 0.5),
                        width: 1.2,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                    onPressed: () => _showEditRecipeDialog(pid, name),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
