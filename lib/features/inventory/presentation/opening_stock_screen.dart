import 'package:flutter/material.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../ingredients/data/ingredient_service.dart';
import '../data/inventory_service.dart';

class OpeningStockScreen extends StatefulWidget {
  const OpeningStockScreen({super.key});

  @override
  State<OpeningStockScreen> createState() => _OpeningStockScreenState();
}

class _OpeningStockScreenState extends State<OpeningStockScreen> {
  final IngredientService _ingredientService = IngredientService();
  final InventoryService _inventoryService = InventoryService();

  List<Map<String, dynamic>> _ingredients = [];
  int? _selectedIngredientId;
  String _unit = '';
  bool _entryByPack = false;
  final TextEditingController _qtyController = TextEditingController();
  final TextEditingController _costController = TextEditingController();
  final TextEditingController _pcsPerPackController = TextEditingController(text: '10');
  final TextEditingController _daysController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();

  DateTime _stockDate = DateTime.now();
  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadIngredients();
  }

  Future<void> _loadIngredients() async {
    final list = await _ingredientService.getIngredients(activeOnly: true);
    if (mounted) {
      setState(() {
        _ingredients = list;
        if (list.isNotEmpty) {
          _selectedIngredientId = list.first['id'] as int;
          final name = list.first['name'] as String;
          _unit = list.first['measurement_unit'] as String;
          _entryByPack = _supportsVariablePack(name);
          if (list.first['default_usable_days'] != null) {
            _daysController.text = list.first['default_usable_days'].toString();
          }
        }
        _isLoading = false;
      });
    }
  }

  void _onIngredientChanged(int? id) {
    if (id == null) return;
    final item = _ingredients.firstWhere((i) => i['id'] == id);
    final name = item['name'] as String;
    setState(() {
      _selectedIngredientId = id;
      _unit = item['measurement_unit'] as String;
      _entryByPack = _supportsVariablePack(name);
      if (_entryByPack && _pcsPerPackController.text.trim().isEmpty) {
        _pcsPerPackController.text = '10';
      }
      if (item['default_usable_days'] != null) {
        _daysController.text = item['default_usable_days'].toString();
      } else {
        _daysController.clear();
      }
    });
  }

  Future<void> _submitOpeningStock() async {
    if (_selectedIngredientId == null) return;

    final rawQty = Formatters.parseDouble(_qtyController.text);
    final rawCost = Formatters.parseDouble(_costController.text);
    final pcsPerPack = Formatters.parseDouble(_pcsPerPackController.text);
    final days = _daysController.text.isNotEmpty ? Formatters.parseInt(_daysController.text) : null;

    if (rawQty <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Quantity must be greater than zero.')));
      return;
    }
    if (_entryByPack && pcsPerPack <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Pieces in a pack must be greater than zero.')));
      return;
    }
    if (rawCost < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Estimated cost cannot be negative.')));
      return;
    }

    final qty = _entryByPack ? (rawQty * pcsPerPack) : rawQty;
    final unitCost = _entryByPack ? (rawCost / pcsPerPack) : rawCost;

    setState(() => _isSaving = true);
    try {
      await _inventoryService.recordOpeningStock(
        ingredientId: _selectedIngredientId!,
        quantity: qty,
        unitCost: unitCost,
        date: Formatters.date(_stockDate),
        usableDurationDays: days,
        notes: _notesController.text.trim(),
      );

      if (mounted) {
        FeedbackService.instance.stockAdded();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Opening stock batch saved successfully!'), backgroundColor: AppColors.success),
        );
        Navigator.pop(context);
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

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selectedIng = _ingredients.firstWhere(
      (i) => i['id'] == _selectedIngredientId,
      orElse: () => {'name': ''},
    );
    final ingName = selectedIng['name'] as String? ?? '';
    final canUsePacks = _supportsVariablePack(ingName);
    final isPerQty = !(_entryByPack && canUsePacks) && _isPerQuantityPreferred(ingName);
    final qtyVal = Formatters.parseDouble(_qtyController.text);
    final costVal = Formatters.parseDouble(_costController.text);
    final pcsPerPackVal = Formatters.parseDouble(_pcsPerPackController.text);
    final effectiveStockQty = (_entryByPack && canUsePacks && pcsPerPackVal > 0) ? (qtyVal * pcsPerPackVal) : qtyVal;
    final effectiveUnitCost = (_entryByPack && canUsePacks && pcsPerPackVal > 0) ? (costVal / pcsPerPackVal) : costVal;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Record Opening Stock'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Card(
                    color: Theme.of(context).brightness == Brightness.dark ? AppColors.darkInfoBackground : AppColors.infoBackground,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Icon(Icons.info_outline, color: Theme.of(context).brightness == Brightness.dark ? AppColors.highlightYellow : AppColors.primary, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Opening stock establishes your initial inventory valuation. It is not counted as a new purchase or weekly expense.',
                              style: TextStyle(fontSize: 11, color: Theme.of(context).brightness == Brightness.dark ? AppColors.textDark : AppColors.primaryDark),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Stock Date', style: TextStyle(fontSize: 14)),
                    subtitle: Text(Formatters.displayDate(Formatters.date(_stockDate))),
                    trailing: const Icon(Icons.calendar_today, size: 20),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _stockDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime(2100),
                      );
                      if (picked != null) {
                        setState(() => _stockDate = picked);
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<int>(
                    value: _selectedIngredientId,
                    decoration: const InputDecoration(labelText: 'Select Ingredient'),
                    items: _ingredients.map((i) {
                      return DropdownMenuItem<int>(
                        value: i['id'] as int,
                        child: Text('${i['name']} (${i['measurement_unit']})'),
                      );
                    }).toList(),
                    onChanged: _onIngredientChanged,
                  ),
                  if (canUsePacks) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        ChoiceChip(
                          label: const Text('By Packs'),
                          selected: _entryByPack,
                          onSelected: (_) => setState(() => _entryByPack = true),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('By Pieces'),
                          selected: !_entryByPack,
                          onSelected: (_) => setState(() => _entryByPack = false),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  if (_entryByPack && canUsePacks) ...[
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _qtyController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Packs Count',
                              suffixText: 'packs',
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: _pcsPerPackController,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            decoration: const InputDecoration(
                              labelText: 'Pieces in a Pack',
                              suffixText: 'pcs/pack',
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _costController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Price per Pack',
                        prefixText: 'LKR ',
                        suffixText: 'per pack',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ] else ...[
                    TextField(
                      controller: _qtyController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Initial Quantity in Stock',
                        suffixText: _unit,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _costController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: isPerQty ? _getPerQuantityPriceLabel(ingName) : 'Estimated Unit Cost (LKR)',
                        prefixText: 'LKR ',
                        suffixText: isPerQty ? 'each' : 'per $_unit',
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                  if (qtyVal > 0 && costVal > 0) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: isDark ? AppColors.borderDark : AppColors.borderLight),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Icon(Icons.calculate_outlined, size: 16, color: isDark ? AppColors.highlightYellow : AppColors.primary),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    (_entryByPack && canUsePacks && pcsPerPackVal > 0)
                                        ? '${Formatters.number(effectiveStockQty)} pcs (${Formatters.currency(effectiveUnitCost)}/pc):'
                                        : 'Total Valuation (${Formatters.number(qtyVal)} × ${Formatters.currency(costVal)}):',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            Formatters.currency(qtyVal * costVal),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: isDark ? AppColors.highlightYellow : AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  TextField(
                    controller: _daysController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Expected Usable Duration (Optional)',
                      suffixText: 'days (1-7)',
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _notesController,
                    decoration: const InputDecoration(
                      labelText: 'Notes (Optional)',
                      hintText: 'e.g. Existing store cupboard count',
                    ),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: _isSaving ? null : _submitOpeningStock,
                      child: _isSaving
                          ? const CircularProgressIndicator(color: Colors.white)
                          : const Text('Save Opening Stock', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
