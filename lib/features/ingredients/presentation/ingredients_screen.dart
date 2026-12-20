import 'package:flutter/material.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/services/low_stock_alert_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../data/ingredient_service.dart';

class IngredientsScreen extends StatefulWidget {
  const IngredientsScreen({super.key});

  @override
  State<IngredientsScreen> createState() => _IngredientsScreenState();
}

class _IngredientsScreenState extends State<IngredientsScreen> {
  final IngredientService _ingredientService = IngredientService();
  List<Map<String, dynamic>> _ingredients = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadIngredients();
  }

  Future<void> _loadIngredients() async {
    setState(() => _isLoading = true);
    final list = await _ingredientService.getIngredients();
    if (mounted) {
      setState(() {
        _ingredients = list;
        _isLoading = false;
      });
    }
  }

  void _showAddEditIngredientModal([Map<String, dynamic>? ingredient]) {
    final nameCtrl = TextEditingController(text: ingredient?['name'] ?? '');
    final unitCtrl = ingredient?['measurement_unit'] ?? AppConstants.standardUnits.first;
    final minCtrl = TextEditingController(text: ingredient != null ? ingredient['min_stock_level'].toString() : '10');
    final daysCtrl = TextEditingController(text: ingredient?['default_usable_days']?.toString() ?? '');
    final storageCtrl = TextEditingController(text: ingredient?['default_storage_info'] ?? '');
    String selectedUnit = unitCtrl;

    final isEdit = ingredient != null;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          final isDark = Theme.of(context).brightness == Brightness.dark;
          return AlertDialog(
            title: Text(isEdit ? 'Edit Ingredient' : 'New Ingredient'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'Ingredient Name'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: AppConstants.standardUnits.contains(selectedUnit) ? selectedUnit : AppConstants.standardUnits.first,
                    decoration: const InputDecoration(labelText: 'Base Measurement Unit'),
                    items: AppConstants.standardUnits.map((u) => DropdownMenuItem(value: u, child: Text(u))).toList(),
                    onChanged: (v) => setModalState(() => selectedUnit = v!),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: minCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Minimum Stock Alert Level'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: daysCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Default Usable Shelf Days (1-7, Optional)'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: storageCtrl,
                    decoration: const InputDecoration(labelText: 'Storage Info (e.g. Fridge 2-4 C)'),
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
                  if (name.isEmpty) return;
                  final minStock = Formatters.parseDouble(minCtrl.text);
                  final days = daysCtrl.text.isNotEmpty ? Formatters.parseInt(daysCtrl.text) : null;

                  int targetId;
                  if (isEdit) {
                    targetId = ingredient['id'] as int;
                    await _ingredientService.updateIngredient(
                      id: targetId,
                      name: name,
                      measurementUnit: selectedUnit,
                      minStockLevel: minStock,
                      defaultUsableDays: days,
                      defaultStorageInfo: storageCtrl.text.trim(),
                    );
                  } else {
                    targetId = await _ingredientService.createIngredient(
                      name: name,
                      measurementUnit: selectedUnit,
                      minStockLevel: minStock,
                      defaultUsableDays: days,
                      defaultStorageInfo: storageCtrl.text.trim(),
                    );
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  FeedbackService.instance.actionSuccess();
                  _loadIngredients();
                  if (mounted && minStock > 0) {
                    await LowStockAlertService.instance.notifyIfLowStock(
                      context: context,
                      onlyIngredientIds: {targetId},
                      requireStockHistory: true,
                      forcePopup: true,
                    );
                  }
                },
              ),
            ],
          );
        },
      ),
    );
  }

  void _showUnitConversionsModal(int ingredientId, String ingredientName, String stockUnit) async {
    final conversions = await _ingredientService.getConversions(ingredientId);
    final pkgUnitCtrl = TextEditingController();
    final multCtrl = TextEditingController();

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
                    Text('Unit Conversions: $ingredientName', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    const SizedBox(height: 4),
                    Text('Stock Unit: $stockUnit. Converts purchased packaging to stock units.', style: const TextStyle(fontSize: 12, color: AppColors.secondaryText)),
                    const Divider(height: 20),
                    if (conversions.isEmpty)
                      const Text('No conversions configured (e.g. 1 bottle = 500 ml)', style: TextStyle(fontSize: 12, color: AppColors.secondaryText))
                    else
                      ...conversions.map((c) {
                        return ListTile(
                          dense: true,
                          title: Text('1 ${c['purchase_unit']} = ${c['multiplier']} $stockUnit', style: const TextStyle(fontWeight: FontWeight.bold)),
                        );
                      }),
                    const SizedBox(height: 14),
                    const Text('Add / Update Conversion:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: pkgUnitCtrl,
                            decoration: const InputDecoration(labelText: 'Purchase Unit (e.g. bottle, pack)'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: multCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: InputDecoration(labelText: 'Multiplier (in $stockUnit)'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                          foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
                          elevation: isDark ? 2 : 0,
                        ),
                        child: const Text('Save Conversion', style: TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          final pkgUnit = pkgUnitCtrl.text.trim();
                          final mult = Formatters.parseDouble(multCtrl.text);
                          if (pkgUnit.isEmpty || mult <= 0) return;
                          await _ingredientService.setConversion(
                            ingredientId: ingredientId,
                            purchaseUnit: pkgUnit,
                            stockUnit: stockUnit,
                            multiplier: mult,
                          );
                          Navigator.pop(ctx);
                          _loadIngredients();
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ingredients & Supplies'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _ingredients.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, idx) {
                final ing = _ingredients[idx];
                final id = ing['id'] as int;
                final name = ing['name'] as String;
                final unit = ing['measurement_unit'] as String;
                final minStock = (ing['min_stock_level'] as num).toDouble();
                final storage = ing['default_storage_info'] ?? 'General storage';
                final days = ing['default_usable_days'];

                return Card(
                  child: ListTile(
                    title: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        Text(
                          'Base: $unit',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            color: isDark ? AppColors.highlightYellow : AppColors.primary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 2),
                        Text('Min Alert: $minStock $unit • Shelf: ${days != null ? "$days days" : "Standard"}', style: const TextStyle(fontSize: 11)),
                        Text(
                          'Storage: $storage',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.edit, size: 14),
                                label: const Text('Edit', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                                  backgroundColor: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                                  side: BorderSide(
                                    color: isDark ? AppColors.highlightYellow.withValues(alpha: 0.65) : AppColors.primary.withValues(alpha: 0.5),
                                    width: 1.2,
                                  ),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                ),
                                onPressed: () => _showAddEditIngredientModal(ing),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                icon: const Icon(Icons.sync_alt, size: 14),
                                label: const Text('Conversions', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: isDark ? AppColors.highlightOrange : AppColors.primary,
                                  backgroundColor: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                                  side: BorderSide(
                                    color: isDark ? AppColors.highlightOrange.withValues(alpha: 0.65) : AppColors.primary.withValues(alpha: 0.5),
                                    width: 1.2,
                                  ),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                ),
                                onPressed: () => _showUnitConversionsModal(id, name, unit),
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
        onPressed: () => _showAddEditIngredientModal(),
        child: const Icon(Icons.add),
      ),
    );
  }
}
