import 'package:flutter/material.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/services/low_stock_alert_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../ingredients/data/ingredient_service.dart';
import '../data/purchase_service.dart';

class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final PurchaseService _purchaseService = PurchaseService();
  final IngredientService _ingredientService = IngredientService();

  DateTime _purchaseDate = DateTime.now();
  final TextEditingController _supplierController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();
  String _paymentStatus = 'paid';

  List<Map<String, dynamic>> _allIngredients = [];
  Map<int, List<Map<String, dynamic>>> _conversions = {};
  final List<Map<String, dynamic>> _items = [];

  List<Map<String, dynamic>> _purchaseHistory = [];
  final Set<int> _expandedPurchaseIds = {};
  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadInitialData();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);
    final ings = await _ingredientService.getIngredients(activeOnly: true);
    final history = await _purchaseService.getPurchasesWithItems();
    final convMap = <int, List<Map<String, dynamic>>>{};
    for (final ing in ings) {
      final id = ing['id'] as int;
      convMap[id] = await _ingredientService.getConversions(id);
    }

    if (mounted) {
      setState(() {
        _allIngredients = ings;
        _conversions = convMap;
        _purchaseHistory = history;
        if (ings.isNotEmpty && _items.isEmpty) {
          _addItemRow();
        }
        _isLoading = false;
      });
    }
  }

  List<String> _getAvailableUnits(int ingredientId, String baseUnit) {
    final list = <String>[baseUnit];
    final convs = _conversions[ingredientId] ?? [];
    for (final c in convs) {
      final u = c['purchase_unit'] as String;
      if (!list.contains(u)) {
        list.add(u);
      }
    }
    return list;
  }

  double _getConversionMultiplier(int ingredientId, String packageUnit) {
    final convs = _conversions[ingredientId] ?? [];
    for (final c in convs) {
      if ((c['purchase_unit'] as String).toLowerCase() == packageUnit.toLowerCase()) {
        return (c['multiplier'] as num).toDouble();
      }
    }
    return 1.0;
  }

  bool _isPerQuantityPreferred(String name) {
    final lower = name.toLowerCase();
    return lower.contains('bun') || lower.contains('egg') || lower.contains('roll');
  }

  bool _supportsVariablePack(String name) {
    final lower = name.toLowerCase();
    return (lower.contains('sausage') && !lower.contains('bun')) || lower.contains('roll');
  }

  String _getPerQuantityPriceLabel(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('sausage bun')) return 'Price per Sausage Bun';
    if (lower.contains('burger bun')) return 'Price per Burger Bun';
    if (lower.contains('egg')) return 'Price per Egg';
    if (lower.contains('roll')) return 'Price per Roll';
    if (lower.contains('bun')) return 'Price per Bun';
    return 'Price per Unit (LKR)';
  }

  void _addItemRow() {
    if (_allIngredients.isEmpty) return;
    final firstIng = _allIngredients.first;
    final ingId = firstIng['id'] as int;
    final name = firstIng['name'] as String;
    final baseUnit = firstIng['measurement_unit'] as String;
    final units = _getAvailableUnits(ingId, baseUnit);
    final usePack = _supportsVariablePack(name) && units.contains('pack');
    setState(() {
      _items.add({
        'ingredient_id': ingId,
        'package_quantity': 1.0,
        'package_unit': usePack ? 'pack' : baseUnit,
        'conversion_multiplier': usePack ? _getConversionMultiplier(ingId, 'pack') : null,
        'unit_price': 0.0,
        'total_cost': 0.0,
        'usable_duration_days': firstIng['default_usable_days'] ?? 3,
        'use_by_date': null,
      });
    });
  }

  double _calculateTotal() {
    double sum = 0.0;
    for (final it in _items) {
      sum += (it['total_cost'] as num).toDouble();
    }
    return sum;
  }

  Future<void> _savePurchase() async {
    if (_items.isEmpty) return;

    for (final it in _items) {
      final qty = (it['package_quantity'] as num).toDouble();
      final cost = (it['total_cost'] as num).toDouble();
      final ingId = it['ingredient_id'] as int;
      final ing = _allIngredients.firstWhere(
        (i) => i['id'] == ingId,
        orElse: () => {'name': ''},
      );
      final isVarPack = _supportsVariablePack(ing['name'] as String? ?? '') &&
          (it['package_unit'] as String? ?? '').toLowerCase() == 'pack';
      final pcsPerPack = (it['conversion_multiplier'] as num?)?.toDouble() ?? 0.0;
      if (qty <= 0 || cost < 0 || (isVarPack && pcsPerPack <= 0)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please enter valid quantities, pack sizes, and costs for all items.')),
        );
        return;
      }
    }

    setState(() => _isSaving = true);
    try {
      final date = Formatters.date(_purchaseDate);
      await _purchaseService.createPurchase(
        purchaseDate: date,
        supplierName: _supplierController.text.trim(),
        paymentStatus: _paymentStatus,
        items: _items,
        notes: _notesController.text.trim(),
      );

      if (mounted) {
        FeedbackService.instance.stockAdded();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Purchase and stock batches created successfully!'), backgroundColor: AppColors.success),
        );
        _items.clear();
        _addItemRow();
        _notesController.clear();
        _isSaving = false;
        _loadInitialData();
        _tabController.animateTo(1); // switch to history tab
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Purchases & Inventory Inflow'),
        bottom: TabBar(
          controller: _tabController,
          labelColor: isDark ? AppColors.highlightYellow : AppColors.primary,
          unselectedLabelColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
          indicatorColor: isDark ? AppColors.highlightYellow : AppColors.primary,
          tabs: const [
            Tab(text: 'New Purchase'),
            Tab(text: 'Purchase History'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildNewPurchaseTab(),
                _buildPurchaseHistoryTab(),
              ],
            ),
    );
  }

  String _entryModeLabel(String unit) {
    final lower = unit.toLowerCase();
    if (lower == 'pack' || lower == 'packs') return 'Packs';
    if (lower == 'pieces' || lower == 'pcs') return 'Pieces';
    if (lower == 'grams' || lower == 'g') return 'Grams';
    if (lower == 'kg') return 'Kg';
    if (lower == 'ml') return 'ml';
    if (lower == 'litres') return 'Litres';
    if (lower == 'bottle') return 'Bottle';
    if (lower == 'bundle') return 'Bundle';
    return unit;
  }

  Widget _buildNewPurchaseTab() {
    final total = _calculateTotal();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  controller: _supplierController,
                  decoration: const InputDecoration(
                    labelText: 'Supplier Name (Optional)',
                    hintText: 'e.g. Keells Super',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: InkWell(
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: _purchaseDate,
                      firstDate: DateTime(2025),
                      lastDate: DateTime.now().add(const Duration(days: 1)),
                    );
                    if (picked != null) setState(() => _purchaseDate = picked);
                  },
                  child: InputDecorator(
                    decoration: const InputDecoration(labelText: 'Purchase Date'),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            Formatters.displayDate(Formatters.date(_purchaseDate)),
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                          ),
                        ),
                        Icon(Icons.calendar_today_outlined, size: 15, color: subColor),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Purchased Items', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              TextButton.icon(
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add Item'),
                onPressed: () {
                  FeedbackService.instance.selectionClick();
                  _addItemRow();
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          ..._items.asMap().entries.map((entry) {
            final idx = entry.key;
            final it = entry.value;
            final ingId = it['ingredient_id'] as int;
            final ing = _allIngredients.firstWhere(
              (i) => i['id'] == ingId,
              orElse: () => {'name': 'Item', 'measurement_unit': 'units'},
            );
            final ingName = ing['name'] as String;
            final baseUnit = ing['measurement_unit'] as String;
            final availableUnits = _getAvailableUnits(ingId, baseUnit);
            final currentPkgUnit = it['package_unit'] as String? ?? baseUnit;
            final bool isVariablePackRow = _supportsVariablePack(ingName) && currentPkgUnit.toLowerCase() == 'pack';
            final double defaultMultiplier = _getConversionMultiplier(ingId, currentPkgUnit);
            final double customMult = (it['conversion_multiplier'] as num?)?.toDouble() ?? defaultMultiplier;
            final double multiplier = (isVariablePackRow && customMult > 0) ? customMult : defaultMultiplier;
            final double stockYield = (it['package_quantity'] as num).toDouble() * multiplier;

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF1A110C) : AppColors.cardLight,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isDark ? const Color(0xFF3B281D) : AppColors.borderLight,
                ),
              ),
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<int>(
                          value: it['ingredient_id'] as int,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Ingredient',
                            contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          ),
                          items: _allIngredients.map((item) {
                            return DropdownMenuItem<int>(
                              value: item['id'] as int,
                              child: Text(
                                '${item['name']} (${item['measurement_unit']})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: (v) {
                            if (v != null) {
                              final selected = _allIngredients.firstWhere((i) => i['id'] == v);
                              final selName = selected['name'] as String;
                              final selBaseUnit = selected['measurement_unit'] as String;
                              final selUnits = _getAvailableUnits(v, selBaseUnit);
                              final defaultPack = _supportsVariablePack(selName) && selUnits.contains('pack');
                              setState(() {
                                it['ingredient_id'] = v;
                                it['package_unit'] = defaultPack ? 'pack' : selBaseUnit;
                                it['conversion_multiplier'] = defaultPack ? _getConversionMultiplier(v, 'pack') : null;
                                it['usable_duration_days'] = selected['default_usable_days'] ?? 3;
                              });
                            }
                          },
                        ),
                      ),
                      if (availableUnits.length > 1) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: DropdownButtonFormField<String>(
                            value: availableUnits.contains(currentPkgUnit) ? currentPkgUnit : baseUnit,
                            isExpanded: true,
                            decoration: InputDecoration(
                              labelText: 'Entry Mode',
                              labelStyle: TextStyle(color: accentColor, fontWeight: FontWeight.w600),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: accentColor, width: 1.3),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(color: accentColor, width: 1.7),
                              ),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            ),
                            items: availableUnits.map((u) {
                              return DropdownMenuItem<String>(
                                value: u,
                                child: Text(_entryModeLabel(u), overflow: TextOverflow.ellipsis),
                              );
                            }).toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setState(() {
                                  it['package_unit'] = v;
                                  it['conversion_multiplier'] = (v.toLowerCase() == 'pack' && _supportsVariablePack(ingName))
                                      ? _getConversionMultiplier(ingId, 'pack')
                                      : null;
                                  final up = (it['unit_price'] as num?)?.toDouble() ?? 0.0;
                                  final qty = (it['package_quantity'] as num).toDouble();
                                  if (up > 0) {
                                    it['total_cost'] = qty * up;
                                  }
                                });
                              }
                            },
                          ),
                        ),
                      ],
                      if (_items.length > 1)
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline, color: AppColors.danger),
                          onPressed: () => setState(() => _items.removeAt(idx)),
                        ),
                    ],
                  ),
                  if (multiplier != 1.0 || isVariablePackRow) ...[
                    const SizedBox(height: 9),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF241810) : AppColors.surfaceWarm,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: isDark ? const Color(0xFF3E2A1E) : AppColors.borderLight,
                        ),
                      ),
                      child: Text(
                        () {
                          final totalCost = (it['total_cost'] as num).toDouble();
                          final perPiece = stockYield > 0 ? totalCost / stockYield : 0.0;
                          final shortBase = _shortStockUnit(baseUnit);
                          final baseMsg =
                              'Yields ${Formatters.number(stockYield)} $shortBase in stock (${Formatters.number(multiplier)} $shortBase / $currentPkgUnit)';
                          return (isVariablePackRow && perPiece > 0)
                              ? '$baseMsg  •  ${Formatters.currency(perPiece)} / pc'
                              : baseMsg;
                        }(),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: accentColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 11),
                  Builder(builder: (context) {
                    final isPerQtyItem = !isVariablePackRow && _isPerQuantityPreferred(ingName);
                    final double currentQty = (it['package_quantity'] as num).toDouble();
                    final double currentTotalCost = (it['total_cost'] as num).toDouble();
                    final double currentUnitPrice = (it['unit_price'] as num?)?.toDouble() ??
                        (currentQty > 0 && currentTotalCost > 0 ? (currentTotalCost / currentQty) : 0.0);

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (isVariablePackRow) ...[
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  key: ValueKey('packs_${idx}_${it['ingredient_id']}'),
                                  initialValue: currentQty % 1 == 0 ? currentQty.toInt().toString() : currentQty.toString(),
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: const InputDecoration(
                                    labelText: 'Packs Count',
                                    suffixText: 'packs',
                                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  onChanged: (v) {
                                    final qty = Formatters.parseDouble(v);
                                    setState(() {
                                      it['package_quantity'] = qty;
                                      final up = (it['unit_price'] as num?)?.toDouble() ?? 0.0;
                                      if (up > 0) {
                                        it['total_cost'] = qty * up;
                                      }
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextFormField(
                                  key: ValueKey('pcs_pack_${idx}_${it['ingredient_id']}'),
                                  initialValue: multiplier % 1 == 0 ? multiplier.toInt().toString() : multiplier.toString(),
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: const InputDecoration(
                                    labelText: 'Pieces per Pack',
                                    suffixText: 'pcs',
                                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  onChanged: (v) {
                                    final pcs = Formatters.parseDouble(v);
                                    setState(() {
                                      it['conversion_multiplier'] = pcs;
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                flex: 4,
                                child: TextFormField(
                                  key: ValueKey('pack_price_${idx}_${it['ingredient_id']}'),
                                  initialValue: currentUnitPrice > 0
                                      ? (currentUnitPrice % 1 == 0 ? currentUnitPrice.toInt().toString() : currentUnitPrice.toStringAsFixed(2))
                                      : '',
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: const InputDecoration(
                                    labelText: 'Price per Pack',
                                    prefixText: 'LKR ',
                                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  onChanged: (v) {
                                    final up = Formatters.parseDouble(v);
                                    setState(() {
                                      it['unit_price'] = up;
                                      it['total_cost'] = (it['package_quantity'] as num).toDouble() * up;
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 3,
                                child: TextFormField(
                                  key: ValueKey('dur_${idx}_${it['ingredient_id']}_$currentPkgUnit'),
                                  initialValue: it['usable_duration_days']?.toString() ?? '3',
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Shelf Life',
                                    suffixText: 'days',
                                    contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  onChanged: (v) => it['usable_duration_days'] = Formatters.parseInt(v),
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          Row(
                            children: [
                              Expanded(
                                flex: 3,
                                child: TextFormField(
                                  key: ValueKey('qty_${idx}_${it['ingredient_id']}_$currentPkgUnit'),
                                  initialValue: currentQty % 1 == 0 ? currentQty.toInt().toString() : currentQty.toString(),
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: InputDecoration(
                                    labelText: 'Quantity',
                                    suffixText: _shortStockUnit(currentPkgUnit),
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  onChanged: (v) {
                                    final qty = Formatters.parseDouble(v);
                                    setState(() {
                                      it['package_quantity'] = qty;
                                      final up = (it['unit_price'] as num?)?.toDouble() ?? 0.0;
                                      if (up > 0) {
                                        it['total_cost'] = qty * up;
                                      }
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 4,
                                child: TextFormField(
                                  key: ValueKey('price_${idx}_${it['ingredient_id']}_$currentPkgUnit'),
                                  initialValue: currentUnitPrice > 0
                                      ? (currentUnitPrice % 1 == 0 ? currentUnitPrice.toInt().toString() : currentUnitPrice.toStringAsFixed(2))
                                      : '',
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: InputDecoration(
                                    labelText: isPerQtyItem
                                        ? _getPerQuantityPriceLabel(ingName)
                                        : 'Price per ${_singularStockUnit(currentPkgUnit)}',
                                    prefixText: 'LKR ',
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  ),
                                  onChanged: (v) {
                                    final up = Formatters.parseDouble(v);
                                    setState(() {
                                      it['unit_price'] = up;
                                      it['total_cost'] = (it['package_quantity'] as num).toDouble() * up;
                                    });
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                flex: 2,
                                child: TextFormField(
                                  key: ValueKey('dur_${idx}_$currentPkgUnit'),
                                  initialValue: it['usable_duration_days']?.toString() ?? '3',
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Shelf',
                                    suffixText: 'd',
                                    contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                  ),
                                  onChanged: (v) => it['usable_duration_days'] = Formatters.parseInt(v),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),
                        InkWell(
                          borderRadius: BorderRadius.circular(9),
                          onTap: () async {
                            final ctrl = TextEditingController(
                              text: currentTotalCost > 0 ? currentTotalCost.toStringAsFixed(2) : '',
                            );
                            final customTotal = await showDialog<double>(
                              context: context,
                              builder: (dlgCtx) => AlertDialog(
                                title: Text('Edit Total Cost ($ingName)'),
                                content: TextField(
                                  controller: ctrl,
                                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                  decoration: const InputDecoration(
                                    labelText: 'Total Cost (LKR)',
                                    prefixText: 'LKR ',
                                  ),
                                ),
                                actions: [
                                  OutlinedButton(
                                    onPressed: () => Navigator.pop(dlgCtx),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: subColor,
                                      side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                    ),
                                    child: const Text('Cancel'),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: accentColor,
                                      foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
                                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                                    ),
                                    onPressed: () => Navigator.pop(dlgCtx, Formatters.parseDouble(ctrl.text)),
                                    child: const Text('Apply', style: TextStyle(fontWeight: FontWeight.bold)),
                                  ),
                                ],
                              ),
                            );
                            if (customTotal != null && customTotal >= 0) {
                              setState(() {
                                it['total_cost'] = customTotal;
                                if (currentQty > 0) {
                                  it['unit_price'] = customTotal / currentQty;
                                }
                              });
                            }
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: isDark ? const Color(0xFF22160F) : AppColors.surfaceWarm,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: isDark ? const Color(0xFF3B281D) : AppColors.borderLight,
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  children: [
                                    Icon(Icons.calculate_outlined, size: 14, color: accentColor),
                                    const SizedBox(width: 6),
                                    Text(
                                      currentUnitPrice > 0
                                          ? 'Auto Total (${Formatters.number(currentQty)} × ${Formatters.currency(currentUnitPrice)}):'
                                          : 'Total Cost:',
                                      style: TextStyle(fontSize: 11.5, color: subColor),
                                    ),
                                  ],
                                ),
                                Row(
                                  children: [
                                    Text(
                                      Formatters.currency(currentTotalCost),
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.bold,
                                        color: accentColor,
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Icon(Icons.edit_outlined, size: 12, color: subColor),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                ],
              ),
            );
          }),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _notesController,
                  decoration: const InputDecoration(
                    labelText: 'Notes (Optional)',
                    hintText: 'e.g. Goldi / Keells',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF1A110C) : AppColors.cardLight,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark ? const Color(0xFF3B281D) : AppColors.borderLight,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildPaymentPill('paid', 'Paid', isDark),
                    const SizedBox(width: 3),
                    _buildPaymentPill('pending', 'Pending', isDark),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text('Total Stock Value:', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
              Text(
                Formatters.currency(total),
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: accentColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: accentColor,
                foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
              ),
              onPressed: _isSaving ? null : _savePurchase,
              child: _isSaving
                  ? CircularProgressIndicator(color: isDark ? AppColors.primaryDark : Colors.white)
                  : const Text('Save & Add to Stock Batches', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _buildPaymentPill(String value, String label, bool isDark) {
    final selected = _paymentStatus == value;
    final selectedBg = value == 'paid'
        ? (isDark ? const Color(0xFF16361D) : const Color(0xFFDCFCE7))
        : (isDark ? const Color(0xFF3E2610) : const Color(0xFFFEF3C7));
    final selectedFg = value == 'paid'
        ? (isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D))
        : (isDark ? AppColors.highlightOrange : AppColors.warning);

    return InkWell(
      borderRadius: BorderRadius.circular(7),
      onTap: () {
        if (_paymentStatus != value) {
          FeedbackService.instance.selectionClick();
          setState(() => _paymentStatus = value);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? selectedBg : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected
                ? selectedFg
                : (isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
          ),
        ),
      ),
    );
  }

  String _shortStockUnit(String unit) {
    final lower = unit.toLowerCase();
    if (lower == 'pieces' || lower == 'pcs') return 'pcs';
    if (lower == 'grams' || lower == 'g') return 'g';
    if (lower == 'litres') return 'L';
    return unit;
  }

  String _singularStockUnit(String unit) {
    final lower = unit.toLowerCase();
    if (lower == 'pieces' || lower == 'pcs') return 'pc';
    if (lower == 'grams' || lower == 'g') return 'g';
    if (lower == 'litres') return 'L';
    if (lower == 'leaves') return 'leaf';
    if (lower == 'slices') return 'slice';
    if (lower == 'packs' || lower == 'pack') return 'pack';
    return unit;
  }

  Widget _buildPurchaseHistoryTab() {
    if (_purchaseHistory.isEmpty) {
      return const Center(child: Text('No purchase records found.'));
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? const Color(0xFFB39E8C) : AppColors.secondaryText;
    final qtyColor = isDark ? const Color(0xFFDCD0C4) : AppColors.darkText;
    final amountColor = isDark ? AppColors.highlightYellow : AppColors.primary;

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      itemCount: _purchaseHistory.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (ctx, idx) {
        final p = _purchaseHistory[idx];
        final id = p['id'] as int;
        final ref = p['reference_no'] as String;
        final date = p['purchase_date'] as String;
        final rawSupplier = (p['supplier_name'] as String? ?? '').trim();
        final supplier = rawSupplier.isNotEmpty ? rawSupplier : 'Direct Market';
        final total = (p['total_amount'] as num).toDouble();
        final status = p['status'] as String;
        final paymentStatus = (p['payment_status'] as String? ?? 'paid').toUpperCase();
        final notes = (p['notes'] as String? ?? '').trim();
        final isCancelled = status == 'cancelled';
        final isExpanded = _expandedPurchaseIds.contains(id);
        final items = (p['items'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];

        final String titleText;
        final String qtyLineText;
        if (items.length == 1) {
          final item = items.first;
          titleText = item['ingredient_name'] as String? ?? ref;
          final stockQty = (item['stock_quantity'] as num).toDouble();
          final stockUnit = item['stock_unit'] as String? ?? 'pieces';
          final unitCost = (item['unit_cost'] as num).toDouble();
          qtyLineText =
              '${Formatters.number(stockQty)} ${_shortStockUnit(stockUnit)}  •  ${Formatters.currency(unitCost)} / ${_singularStockUnit(stockUnit)}';
        } else if (items.length > 1) {
          final firstName = items.first['ingredient_name'] as String? ?? ref;
          titleText = '$firstName +${items.length - 1} more';
          final units = items.map((e) => _shortStockUnit(e['stock_unit'] as String? ?? 'pieces')).toSet();
          final sumQty = items.fold<double>(0.0, (s, e) => s + (e['stock_quantity'] as num).toDouble());
          qtyLineText = units.length == 1
              ? '${items.length} items  •  ${Formatters.number(sumQty)} ${units.first} total'
              : '${items.length} ingredients  •  ${Formatters.displayDate(date)}';
        } else {
          titleText = ref;
          qtyLineText = Formatters.displayDate(date);
        }

        final statusBg = isCancelled
            ? (isDark ? const Color(0xFF3A181A) : const Color(0xFFFEE2E2))
            : (isDark ? const Color(0xFF16361D) : const Color(0xFFDCFCE7));
        final statusFg = isCancelled
            ? (isDark ? const Color(0xFFF87171) : AppColors.danger)
            : (isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D));
        final statusLabel = isCancelled ? 'Cancelled' : 'Confirmed';

        return Container(
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1A110C) : AppColors.cardLight,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? const Color(0xFF3B281D) : AppColors.borderLight,
              width: 1.0,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      titleText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: isCancelled
                            ? subColor
                            : (isDark ? AppColors.textDark : AppColors.darkText),
                        decoration: isCancelled ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    Formatters.currency(total),
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: isCancelled ? Colors.grey : amountColor,
                      decoration: isCancelled ? TextDecoration.lineThrough : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                qtyLineText,
                style: TextStyle(
                  fontSize: 13,
                  color: qtyColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(Icons.storefront_outlined, size: 14, color: subColor),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'Supplier: $supplier',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.5, color: subColor),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: statusBg,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(color: statusFg, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              statusLabel,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: statusFg,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          FeedbackService.instance.selectionClick();
                          setState(() {
                            if (isExpanded) {
                              _expandedPurchaseIds.remove(id);
                            } else {
                              _expandedPurchaseIds.add(id);
                            }
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                isExpanded ? 'Less' : 'View more',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? AppColors.highlightYellow.withValues(alpha: 0.9)
                                      : AppColors.primary,
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                                size: 15,
                                color: isDark
                                    ? AppColors.highlightYellow.withValues(alpha: 0.9)
                                    : AppColors.primary,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (!isCancelled)
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => _confirmCancelPurchase(id, ref),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF241710) : AppColors.surfaceWarm,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isDark ? const Color(0xFF4D3526) : AppColors.borderLight,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.replay,
                              size: 14,
                              color: amountColor,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              'Reverse',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: isDark ? AppColors.textDark : AppColors.darkText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              if (isExpanded) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF130C08) : AppColors.surfaceWarm,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark ? const Color(0xFF2F2017) : AppColors.borderLight,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Invoice: #$ref  •  ${Formatters.displayDate(date)}  •  $paymentStatus',
                        style: TextStyle(fontSize: 11, color: subColor, fontWeight: FontWeight.w600),
                      ),
                      if (items.length == 1 &&
                          (items.first['package_unit'] as String? ?? '') !=
                              (items.first['stock_unit'] as String? ?? '')) ...[
                        const SizedBox(height: 3),
                        Text(
                          'Pack: ${Formatters.number((items.first['package_quantity'] as num).toDouble())} ${items.first['package_unit']} (${Formatters.number((items.first['conversion_multiplier'] as num).toDouble())} ${_shortStockUnit(items.first['stock_unit'] as String? ?? 'pieces')} each)',
                          style: TextStyle(fontSize: 11, color: subColor),
                        ),
                      ],
                      if (items.length > 1) ...[
                        const SizedBox(height: 4),
                        ...items.map((it) {
                          final iName = it['ingredient_name'] as String? ?? 'Item';
                          final sQty = (it['stock_quantity'] as num).toDouble();
                          final sUnit = _shortStockUnit(it['stock_unit'] as String? ?? 'pieces');
                          final uCost = (it['unit_cost'] as num).toDouble();
                          final tCost = (it['total_cost'] as num).toDouble();
                          return Padding(
                            padding: const EdgeInsets.only(top: 1.5),
                            child: Text(
                              '• $iName: ${Formatters.number(sQty)} $sUnit @ ${Formatters.currency(uCost)} = ${Formatters.currency(tCost)}',
                              style: TextStyle(fontSize: 11, color: qtyColor),
                            ),
                          );
                        }),
                      ],
                      if (notes.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text('Notes: $notes', style: TextStyle(fontSize: 11, color: subColor)),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  void _confirmCancelPurchase(int purchaseId, String ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          title: Text('Cancel Purchase #$ref?'),
          content: const Text('This will safely reverse the stock movements and reduce the corresponding inventory batches.'),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, false),
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              child: const Text('No, Keep'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? AppColors.highlightRed : AppColors.danger,
                foregroundColor: Colors.white,
                elevation: isDark ? 2 : 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Yes, Cancel Purchase', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (confirmed == true) {
      await _purchaseService.cancelPurchase(purchaseId, 'Cancelled by user');
      FeedbackService.instance.actionSuccess();
      _loadInitialData();
      if (mounted) {
        await LowStockAlertService.instance.notifyIfLowStock(
          context: context,
          requireStockHistory: true,
          forcePopup: true,
        );
      }
    }
  }
}
