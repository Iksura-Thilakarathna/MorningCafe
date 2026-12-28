import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/services/low_stock_alert_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../ingredients/data/ingredient_service.dart';
import '../../inventory/data/inventory_service.dart';
import '../data/wastage_service.dart';

class WastageScreen extends StatefulWidget {
  const WastageScreen({super.key});

  @override
  State<WastageScreen> createState() => _WastageScreenState();
}

class _WastageScreenState extends State<WastageScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final WastageService _wastageService = WastageService();
  final IngredientService _ingredientService = IngredientService();
  final InventoryService _inventoryService = InventoryService();

  final TextEditingController _notesController = TextEditingController();
  final ValueNotifier<Map<int, double>> _quickQuantitiesNotifier =
      ValueNotifier<Map<int, double>>({});

  List<Map<String, dynamic>> _ingredients = [];
  List<Map<String, dynamic>> _quickIngredients = [];
  Map<int, double> _usableStockByIngredient = {};
  String _selectedReason = AppConstants.quickWastageReasons.first;
  DateTime _wastageDate = DateTime.now();

  List<Map<String, dynamic>> _wastageHistory = [];
  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _notesController.dispose();
    _quickQuantitiesNotifier.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final ings = await _ingredientService.getIngredients(activeOnly: true);
    final invDash = await _inventoryService.getInventoryDashboard();
    final history = await _wastageService.getWastageList();

    final stockMap = <int, double>{
      for (final row in invDash)
        row['id'] as int: (row['usable_stock'] as num).toDouble(),
    };

    // Prioritize high-spoilage stall items for the 15-second closing stepper list
    final priorityNames = [
      'sausage buns',
      'omelette burger buns',
      'chinese rolls',
      'sausages',
      'eggs',
      'tomatoes',
      'salad leaves',
    ];
    final quickList = <Map<String, dynamic>>[];
    for (final ing in ings) {
      final lower = (ing['name'] as String).toLowerCase();
      if (priorityNames.contains(lower)) {
        quickList.add(ing);
      }
    }
    if (quickList.isEmpty && ings.isNotEmpty) {
      quickList.addAll(ings.take(5));
    }

    if (mounted) {
      setState(() {
        _ingredients = ings;
        _quickIngredients = quickList;
        _usableStockByIngredient = stockMap;
        _wastageHistory = history;
        _isLoading = false;
      });
    }
  }

  void _stepQuantity(int ingredientId, double delta) {
    FeedbackService.instance.selectionClick();
    final next = Map<int, double>.from(_quickQuantitiesNotifier.value);
    final current = next[ingredientId] ?? 0.0;
    final updated = (current + delta) < 0 ? 0.0 : (current + delta);
    if (updated <= 0) {
      next.remove(ingredientId);
    } else {
      next[ingredientId] = updated;
    }
    _quickQuantitiesNotifier.value = next;
  }

  Future<void> _addExtraIngredientSheet() async {
    final existingIds = _quickIngredients.map((e) => e['id'] as int).toSet();
    final remaining = _ingredients.where((i) => !existingIds.contains(i['id'] as int)).toList();
    if (remaining.isEmpty) return;

    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => ListView.separated(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        itemCount: remaining.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, idx) {
          final ing = remaining[idx];
          return ListTile(
            title: Text(ing['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('Unit: ${ing['measurement_unit']}'),
            onTap: () => Navigator.pop(ctx, ing),
          );
        },
      ),
    );

    if (picked != null && mounted) {
      setState(() => _quickIngredients = [..._quickIngredients, picked]);
      _stepQuantity(picked['id'] as int, 1.0);
    }
  }

  double _estimateWastageCost(Map<int, double> qtyMap) {
    double sum = 0.0;
    for (final entry in qtyMap.entries) {
      final ing = _ingredients.firstWhere(
        (i) => i['id'] == entry.key,
        orElse: () => const {},
      );
      final unitCost = (ing['last_unit_cost'] as num?)?.toDouble() ?? 0.0;
      sum += entry.value * unitCost;
    }
    return sum;
  }

  Future<void> _saveBatchWastage() async {
    final qtyMap = _quickQuantitiesNotifier.value;
    if (qtyMap.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tap + on at least one item to log end-of-day wastage.')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final dateStr = Formatters.date(_wastageDate);
      final entries = qtyMap.entries.map((e) {
        final ing = _ingredients.firstWhere((i) => i['id'] == e.key);
        return {
          'ingredient_id': e.key,
          'quantity': e.value,
          'unit': ing['measurement_unit'] as String,
          'reason': _selectedReason,
        };
      }).toList();

      final recordedCost = await _wastageService.recordBatchWastage(
        entries,
        reason: _selectedReason,
        wastageDate: dateStr,
        notes: _notesController.text.trim(),
      );

      await HapticFeedback.lightImpact();
      if (!mounted) return;
      FeedbackService.instance.actionSuccess();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Logged wastage (${Formatters.currency(recordedCost)}) cleanly!'),
          backgroundColor: AppColors.success,
        ),
      );
      final affectedIds = qtyMap.keys.toSet();
      _quickQuantitiesNotifier.value = {};
      _notesController.clear();
      setState(() => _isSaving = false);
      await _loadData();
      if (mounted) {
        _tabController.animateTo(1);
        await LowStockAlertService.instance.notifyIfLowStock(
          context: context,
          onlyIngredientIds: affectedIds,
          forcePopup: true,
        );
      }
    } catch (e) {
      if (mounted) {
        FeedbackService.instance.errorAlert();
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return Scaffold(
      appBar: AppBar(
        title: const Text('End-of-Day Wastage Log'),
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
                Tab(height: 36, text: '15-Sec Closing Log'),
                Tab(height: 36, text: 'Wastage History'),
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
                _buildRecordTab(),
                _buildHistoryTab(),
              ],
            ),
    );
  }

  Widget _buildRecordTab() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
    final cardBg = isDark ? AppColors.cardDark : AppColors.cardLight;
    final borderColor = isDark ? AppColors.borderDark : AppColors.borderLight;

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Closing Wastage',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: isDark ? AppColors.textDark : AppColors.darkText,
                          ),
                        ),
                        Text(
                          'Deducts stock & separates loss from sales profit',
                          style: TextStyle(fontSize: 11.5, color: subColor),
                        ),
                      ],
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _wastageDate,
                          firstDate: DateTime(2025),
                          lastDate: DateTime.now().add(const Duration(days: 1)),
                        );
                        if (picked != null && mounted) setState(() => _wastageDate = picked);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: borderColor),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.calendar_today_outlined, size: 14, color: accentColor),
                            const SizedBox(width: 6),
                            Text(
                              Formatters.displayDate(Formatters.date(_wastageDate)),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                Text(
                  'Reason Chip',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: subColor),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: AppConstants.quickWastageReasons.map((reason) {
                    final selected = _selectedReason == reason;
                    return ChoiceChip(
                      label: Text(reason),
                      selected: selected,
                      onSelected: (_) {
                        FeedbackService.instance.selectionClick();
                        setState(() => _selectedReason = reason);
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),

                ValueListenableBuilder<Map<int, double>>(
                  valueListenable: _quickQuantitiesNotifier,
                  builder: (_, qtyMap, __) {
                    return Column(
                      children: _quickIngredients.map((ing) {
                        final id = ing['id'] as int;
                        final name = ing['name'] as String;
                        final unit = ing['measurement_unit'] as String;
                        final stepSize = unit == 'grams' ? 10.0 : 1.0;
                        final curQty = qtyMap[id] ?? 0.0;
                        final isActive = curQty > 0;

                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isActive ? accentColor.withValues(alpha: 0.7) : borderColor,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: isDark ? AppColors.textDark : AppColors.darkText,
                                      ),
                                    ),
                                    Text(
                                      'In stock: ${Formatters.quantity(_usableStockByIngredient[id] ?? 0.0, unit)}'
                                      '${unit == 'grams' ? ' • Step: 10g' : ''}',
                                      style: TextStyle(fontSize: 11, color: subColor),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                width: 48,
                                height: 48,
                                child: IconButton(
                                  icon: Icon(Icons.remove_circle_outline, color: subColor),
                                  onPressed: curQty > 0 ? () => _stepQuantity(id, -stepSize) : null,
                                ),
                              ),
                              SizedBox(
                                width: 46,
                                child: Text(
                                  Formatters.number(curQty),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: isActive ? accentColor : subColor,
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 48,
                                height: 48,
                                child: IconButton(
                                  icon: Icon(Icons.add_circle_outline, color: accentColor),
                                  onPressed: () => _stepQuantity(id, stepSize),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),

                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: OutlinedButton.icon(
                    onPressed: _addExtraIngredientSheet,
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add Another Ingredient'),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _notesController,
                  decoration: const InputDecoration(
                    labelText: 'Closing Notes (Optional)',
                    hintText: 'e.g. Leftover end-of-day buns or torn rolls',
                  ),
                ),
              ],
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
              border: Border(top: BorderSide(color: borderColor)),
            ),
            child: ValueListenableBuilder<Map<int, double>>(
              valueListenable: _quickQuantitiesNotifier,
              builder: (_, qtyMap, __) {
                final estCost = _estimateWastageCost(qtyMap);
                return SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isDark ? AppColors.highlightOrange : AppColors.warning,
                      foregroundColor: AppColors.primaryDark,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: _isSaving ? null : _saveBatchWastage,
                    child: _isSaving
                        ? const CircularProgressIndicator(color: AppColors.primaryDark)
                        : Text(
                            'Log $_selectedReason Wastage · Est. ${Formatters.currency(estCost)}',
                            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                          ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryTab() {
    if (_wastageHistory.isEmpty) {
      return const Center(child: Text('No wastage recorded.'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _wastageHistory.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final w = _wastageHistory[idx];
        final cost = (w['total_cost'] as num).toDouble();
        final qty = (w['quantity'] as num).toDouble();
        final unit = w['unit'] as String;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return Card(
          child: ListTile(
            title: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(w['ingredient_name'], style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(
                  Formatters.currency(cost),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: isDark ? AppColors.highlightOrange : AppColors.warning,
                  ),
                ),
              ],
            ),
            subtitle: Text('Wasted: ${Formatters.quantity(qty, unit)} • Reason: ${w['reason']}\nDate: ${w['wastage_date']}'),
          ),
        );
      },
    );
  }
}
