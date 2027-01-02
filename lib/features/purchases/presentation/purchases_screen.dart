import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/services/low_stock_alert_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../ingredients/data/ingredient_service.dart';
import '../data/purchase_service.dart';

class PurchasesScreen extends StatefulWidget {
  final int? initialIngredientId;
  final double? initialQuantity;
  final String? initialSupplierName;

  const PurchasesScreen({
    super.key,
    this.initialIngredientId,
    this.initialQuantity,
    this.initialSupplierName,
  });

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final PurchaseService _purchaseService = PurchaseService();
  final IngredientService _ingredientService = IngredientService();

  // Controllers (all disposed in dispose())
  final TextEditingController _qtyController = TextEditingController(text: '1');
  final TextEditingController _unitPriceController = TextEditingController();
  final TextEditingController _unitsPerPackController = TextEditingController(text: '1');
  final TextEditingController _notesController = TextEditingController();

  // Narrow ValueNotifiers so high-frequency field edits do not rebuild the whole screen
  final ValueNotifier<double> _activeQtyNotifier = ValueNotifier<double>(1.0);
  final ValueNotifier<double> _activeUnitPriceNotifier = ValueNotifier<double>(0.0);
  final ValueNotifier<double> _unitsPerPackNotifier = ValueNotifier<double>(1.0);
  final ValueNotifier<String> _unitModeNotifier = ValueNotifier<String>('pcs'); // 'pcs' | 'packs'
  final ValueNotifier<List<Map<String, dynamic>>> _stagedItemsNotifier =
      ValueNotifier<List<Map<String, dynamic>>>([]);

  DateTime _purchaseDate = DateTime.now();
  String _selectedSupplier = 'Shantha Bakery';
  String _selectedCategory = 'Bakery / Savory Buns';
  String _paymentTerms = AppConstants.paymentTermCod;
  int? _selectedIngredientId;
  double? _lastConfirmedPerUnitCost;

  List<Map<String, dynamic>> _allIngredients = [];
  List<Map<String, String>> _supplierOptions = List<Map<String, String>>.from(AppConstants.defaultSuppliers);
  List<Map<String, dynamic>> _presets = [];
  List<Map<String, dynamic>> _purchaseHistory = [];
  bool _isLoading = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    if (widget.initialSupplierName != null && widget.initialSupplierName!.trim().isNotEmpty) {
      _selectedSupplier = widget.initialSupplierName!.trim();
    }
    _loadInitialData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _qtyController.dispose();
    _unitPriceController.dispose();
    _unitsPerPackController.dispose();
    _notesController.dispose();
    _activeQtyNotifier.dispose();
    _activeUnitPriceNotifier.dispose();
    _unitsPerPackNotifier.dispose();
    _unitModeNotifier.dispose();
    _stagedItemsNotifier.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);
    final ings = await _ingredientService.getIngredients(activeOnly: true);
    final history = await _purchaseService.getPurchasesWithItems();
    final presets = await _purchaseService.getInflowPresets();

    final supplierMap = <String, String>{
      for (final s in AppConstants.defaultSuppliers) s['name']!: s['subtitle']!,
    };
    for (final p in history) {
      final raw = (p['supplier_name'] as String? ?? '').trim();
      if (raw.isNotEmpty && !supplierMap.containsKey(raw)) {
        supplierMap[raw] = 'Saved Supplier';
      }
    }

    int? targetId = widget.initialIngredientId ?? _selectedIngredientId;
    if (targetId == null || !ings.any((i) => i['id'] == targetId)) {
      targetId = ings.isNotEmpty ? ings.first['id'] as int : null;
    }

    if (!mounted) return;
    setState(() {
      _allIngredients = ings;
      _supplierOptions = supplierMap.entries
          .map((e) => {'name': e.key, 'subtitle': e.value})
          .toList();
      if (!supplierMap.containsKey(_selectedSupplier) && _supplierOptions.isNotEmpty) {
        _selectedSupplier = _supplierOptions.first['name']!;
      }
      _presets = presets;
      _purchaseHistory = history;
      _isLoading = false;
    });

    if (targetId != null) {
      await _selectIngredient(targetId, initialQtyOverride: widget.initialQuantity);
    }
  }

  Future<void> _selectIngredient(
    int ingredientId, {
    double? initialQtyOverride,
    String? forceUnitMode,
    double? forceUnitPrice,
    double? forceUnitsPerPack,
  }) async {
    final ing = _allIngredients.firstWhere(
      (i) => i['id'] == ingredientId,
      orElse: () => _allIngredients.first,
    );
    final category = (ing['category'] as String? ?? '').trim();
    final dbUnitsPerPack = (ing['units_per_pack'] as num?)?.toDouble() ?? 1.0;
    final upp = (forceUnitsPerPack != null && forceUnitsPerPack > 0)
        ? forceUnitsPerPack
        : (dbUnitsPerPack > 0 ? dbUnitsPerPack : 1.0);
    final lastCost = await _purchaseService.getLatestConfirmedUnitCost(ingredientId);

    if (!mounted) return;
    final defaultQty = (initialQtyOverride != null && initialQtyOverride > 0)
        ? initialQtyOverride
        : (_activeQtyNotifier.value > 0 ? _activeQtyNotifier.value : 1.0);
    final resolvedMode = forceUnitMode ?? (upp > 1.0 ? 'packs' : 'pcs');

    setState(() {
      _selectedIngredientId = ingredientId;
      _lastConfirmedPerUnitCost = lastCost;
      if (category.isNotEmpty) {
        _selectedCategory = category;
      }
    });

    _unitModeNotifier.value = resolvedMode;
    _unitsPerPackNotifier.value = upp;
    _unitsPerPackController.text = upp % 1 == 0 ? upp.toInt().toString() : upp.toString();

    _setQuantity(defaultQty, triggerHaptic: false);
    if (forceUnitPrice != null && forceUnitPrice > 0) {
      _setUnitPrice(forceUnitPrice);
    } else if (lastCost != null && lastCost > 0) {
      final displayedPrice = resolvedMode == 'packs' ? (lastCost * upp) : lastCost;
      _setUnitPrice(displayedPrice);
    } else {
      _unitPriceController.clear();
      _activeUnitPriceNotifier.value = 0.0;
    }
  }

  void _setUnitMode(String mode) {
    if (_unitModeNotifier.value == mode) return;
    FeedbackService.instance.selectionClick();
    final oldPrice = _activeUnitPriceNotifier.value;
    final upp = _unitsPerPackNotifier.value > 0 ? _unitsPerPackNotifier.value : 1.0;
    _unitModeNotifier.value = mode;
    if (oldPrice > 0 && upp > 1.0) {
      final converted = mode == 'packs' ? (oldPrice * upp) : (oldPrice / upp);
      _setUnitPrice(converted);
    }
  }

  void _setUnitPrice(double price) {
    final text = price > 0
        ? (price % 1 == 0 ? price.toInt().toString() : price.toStringAsFixed(2))
        : '';
    if (_unitPriceController.text != text) {
      _unitPriceController.text = text;
    }
    _activeUnitPriceNotifier.value = price > 0 ? price : 0.0;
  }

  void _setQuantity(double qty, {bool triggerHaptic = true}) {
    final clamped = qty < 0 ? 0.0 : qty;
    final text = clamped % 1 == 0 ? clamped.toInt().toString() : clamped.toString();
    if (_qtyController.text != text) {
      _qtyController.text = text;
      _qtyController.selection = TextSelection.collapsed(offset: text.length);
    }
    _activeQtyNotifier.value = clamped;
    if (triggerHaptic) {
      FeedbackService.instance.selectionClick();
    }
  }

  Map<String, dynamic>? get _selectedIngredient {
    if (_selectedIngredientId == null) return null;
    for (final ing in _allIngredients) {
      if (ing['id'] == _selectedIngredientId) return ing;
    }
    return null;
  }

  String _shortUnit(String unit) {
    final lower = unit.toLowerCase();
    if (lower == 'pieces' || lower == 'pcs') return 'pcs';
    if (lower == 'grams' || lower == 'g') return 'g';
    if (lower == 'litres') return 'L';
    return unit;
  }

  String _singularUnit(String unit) {
    final lower = unit.toLowerCase();
    if (lower == 'pieces' || lower == 'pcs') return 'pc';
    if (lower == 'grams' || lower == 'g') return 'g';
    if (lower == 'litres') return 'L';
    if (lower == 'leaves') return 'leaf';
    if (lower == 'slices') return 'slice';
    return unit;
  }

  IconData _iconForIngredient(String name, String category) {
    final lower = '${name.toLowerCase()} ${category.toLowerCase()}';
    if (lower.contains('bun') || lower.contains('bread') || lower.contains('bakery')) {
      return Icons.bakery_dining_outlined;
    }
    if (lower.contains('sausage') || lower.contains('meat') || lower.contains('roll')) {
      return Icons.lunch_dining_outlined;
    }
    if (lower.contains('egg') || lower.contains('butter') || lower.contains('dairy')) {
      return lower.contains('butter') ? Icons.kitchen_outlined : Icons.egg_outlined;
    }
    if (lower.contains('salad') || lower.contains('tomato') || lower.contains('produce')) {
      return Icons.eco_outlined;
    }
    return Icons.inventory_2_outlined;
  }

  String _containerUnitSingular(Map<String, dynamic>? ing) {
    final name = (ing?['name'] as String? ?? '').toLowerCase();
    if (name.contains('butter')) return 'tub';
    return 'pack';
  }

  String _containerUnitPlural(Map<String, dynamic>? ing) => '${_containerUnitSingular(ing)}s';

  String _capitalized(String value) =>
      value.isEmpty ? value : '${value[0].toUpperCase()}${value.substring(1)}';

  double _effectivePerPieceCost(double enteredPrice, String unitMode, double unitsPerPack) {
    if (enteredPrice <= 0) return 0.0;
    if (unitMode == 'packs' && unitsPerPack > 0) {
      return enteredPrice / unitsPerPack;
    }
    return enteredPrice;
  }

  Map<String, dynamic>? _buildCurrentLineItem() {
    final ing = _selectedIngredient;
    if (ing == null) return null;
    final qty = _activeQtyNotifier.value;
    final enteredPrice = _activeUnitPriceNotifier.value;
    final unitMode = _unitModeNotifier.value;
    final upp = _unitsPerPackNotifier.value > 0 ? _unitsPerPackNotifier.value : 1.0;

    if (qty <= 0 || enteredPrice <= 0) return null;
    if (unitMode == 'packs' && upp <= 0) return null;

    final baseUnit = ing['measurement_unit'] as String? ?? 'pieces';
    final isPack = unitMode == 'packs';
    final containerSingular = _containerUnitSingular(ing);
    final usableQty = isPack ? (qty * upp) : qty;
    final totalCost = qty * enteredPrice;
    final perPiecePrice = usableQty > 0 ? (totalCost / usableQty) : 0.0;

    return {
      'ingredient_id': ing['id'] as int,
      'ingredient_name': ing['name'] as String,
      'package_quantity': qty,
      'package_unit': isPack ? containerSingular : baseUnit,
      'conversion_multiplier': isPack ? upp : 1.0,
      'usable_stock_qty': usableQty,
      'unit_price': perPiecePrice,
      'entered_price': enteredPrice,
      'total_cost': totalCost,
      'category': _selectedCategory,
      'stock_unit': baseUnit,
    };
  }

  void _stageCurrentItem() {
    final lineItem = _buildCurrentLineItem();
    if (lineItem == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a valid quantity and unit price above zero to stage this item.')),
      );
      return;
    }

    final ing = _selectedIngredient!;
    final staged = List<Map<String, dynamic>>.from(_stagedItemsNotifier.value)..add(lineItem);
    _stagedItemsNotifier.value = staged;
    FeedbackService.instance.selectionClick();

    final currentIdx = _allIngredients.indexWhere((i) => i['id'] == ing['id']);
    final nextIng = _allIngredients.length > 1
        ? _allIngredients[(currentIdx + 1) % _allIngredients.length]
        : ing;
    _setQuantity(1, triggerHaptic: false);
    _selectIngredient(nextIng['id'] as int, initialQtyOverride: 1);
  }

  void _removeStagedItem(int index) {
    final staged = List<Map<String, dynamic>>.from(_stagedItemsNotifier.value);
    if (index >= 0 && index < staged.length) {
      staged.removeAt(index);
      _stagedItemsNotifier.value = staged;
      FeedbackService.instance.selectionClick();
    }
  }

  double _computeGrandTotal(List<Map<String, dynamic>> staged, double activeQty, double activePrice) {
    double sum = 0.0;
    for (final it in staged) {
      sum += (it['total_cost'] as num).toDouble();
    }
    if (activeQty > 0 && activePrice > 0) {
      sum += activeQty * activePrice;
    }
    return sum;
  }

  Future<void> _applyPreset(Map<String, dynamic> preset) async {
    await HapticFeedback.lightImpact();
    FeedbackService.instance.selectionClick();
    final supplier = preset['supplier_name'] as String? ?? 'Shantha Bakery';
    final ingId = preset['ingredient_id'] as int;
    final qty = (preset['quantity'] as num).toDouble();
    final price = (preset['unit_price'] as num).toDouble();
    final mode = preset['unit_mode'] as String? ?? 'pcs';
    final cat = preset['category'] as String? ?? _selectedCategory;
    final terms = preset['payment_terms'] as String? ?? AppConstants.paymentTermCod;

    if (!mounted) return;
    setState(() {
      if (!_supplierOptions.any((s) => s['name'] == supplier)) {
        _supplierOptions = [
          {'name': supplier, 'subtitle': 'Saved Supplier'},
          ..._supplierOptions,
        ];
      }
      _selectedSupplier = supplier;
      _selectedCategory = cat;
      _paymentTerms = terms;
    });

    await _selectIngredient(
      ingId,
      initialQtyOverride: qty,
      forceUnitMode: mode,
      forceUnitPrice: price,
    );
  }

  Future<void> _saveCurrentAsPreset() async {
    final ing = _selectedIngredient;
    final qty = _activeQtyNotifier.value;
    final price = _activeUnitPriceNotifier.value;
    final mode = _unitModeNotifier.value;

    if (ing == null || qty <= 0 || price <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Fill in item, quantity, and unit price before saving a preset.')),
      );
      return;
    }

    final shortSupplier = _selectedSupplier.split(' ').first;
    final ingName = ing['name'] as String;
    final qtyStr = Formatters.number(qty);
    final containerUnit = _containerUnitSingular(ing);
    final modeSuffix = mode == 'packs'
        ? (containerUnit == 'pack' ? 'pk' : containerUnit)
        : _shortUnit(ing['measurement_unit'] as String? ?? 'pcs');
    final defaultName = '$shortSupplier: $qtyStr $ingName · ${Formatters.currency(price)}/$modeSuffix';

    final nameCtrl = TextEditingController(text: defaultName);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    final savedName = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Save Restock Preset'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Preset Label',
            hintText: 'e.g. Shantha: 20 Sausage Buns · LKR 35/pc',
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
            onPressed: () => Navigator.pop(dlgCtx, nameCtrl.text.trim()),
            child: const Text('Save Preset', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    nameCtrl.dispose();

    if (savedName == null || savedName.isEmpty) return;

    await _purchaseService.saveInflowPreset(
      name: savedName,
      supplierName: _selectedSupplier,
      ingredientId: ing['id'] as int,
      quantity: qty,
      unitPrice: price,
      unitMode: mode,
      category: _selectedCategory,
      paymentTerms: _paymentTerms,
    );
    FeedbackService.instance.actionSuccess();
    final updatedPresets = await _purchaseService.getInflowPresets();
    if (mounted) {
      setState(() => _presets = updatedPresets);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved preset "$savedName"'), backgroundColor: AppColors.success),
      );
    }
  }

  Future<void> _showAddCustomSupplierDialog() async {
    final ctrl = TextEditingController();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    final customName = await showDialog<String>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: const Text('Add Supplier'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Supplier Name',
            hintText: 'e.g. Shantha Bakery',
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
            onPressed: () => Navigator.pop(dlgCtx, ctrl.text.trim()),
            child: const Text('Use Supplier', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (customName != null && customName.isNotEmpty && mounted) {
      setState(() {
        if (!_supplierOptions.any((s) => s['name']!.toLowerCase() == customName.toLowerCase())) {
          _supplierOptions = [
            {'name': customName, 'subtitle': 'Custom Supplier'},
            ..._supplierOptions,
          ];
        }
        _selectedSupplier = _supplierOptions
            .firstWhere((s) => s['name']!.toLowerCase() == customName.toLowerCase())['name']!;
      });
    }
  }

  Future<void> _commitStockInflow() async {
    final staged = List<Map<String, dynamic>>.from(_stagedItemsNotifier.value);
    final activeItem = _buildCurrentLineItem();
    if (activeItem != null) {
      staged.add(activeItem);
    }

    if (staged.isEmpty) {
      FeedbackService.instance.errorAlert();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter quantity and unit price for at least one item.')),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final date = Formatters.date(_purchaseDate);
      await _purchaseService.createPurchase(
        purchaseDate: date,
        supplierName: _selectedSupplier,
        paymentTerms: _paymentTerms,
        items: staged,
        notes: _notesController.text.trim(),
      );

      await HapticFeedback.lightImpact();
      FeedbackService.instance.stockAdded();

      if (!mounted) return;
      final savedCount = staged.length;
      final totalSaved = staged.fold<double>(0.0, (s, e) => s + (e['total_cost'] as num).toDouble());
      final lastLineForPreset = staged.last;
      _stagedItemsNotifier.value = [];
      _notesController.clear();
      _setQuantity(1, triggerHaptic: false);
      setState(() => _isSaving = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Added $savedCount stock inflow item${savedCount == 1 ? '' : 's'} (${Formatters.currency(totalSaved)})',
          ),
          backgroundColor: AppColors.success,
          action: SnackBarAction(
            label: 'Save Preset',
            textColor: Colors.white,
            onPressed: () async {
              final ingName = lastLineForPreset['ingredient_name'] as String;
              final qty = (lastLineForPreset['package_quantity'] as num).toDouble();
              final enteredPrice = (lastLineForPreset['entered_price'] as num).toDouble();
              final pkgLower = (lastLineForPreset['package_unit'] as String? ?? '').toLowerCase();
              final mode = (pkgLower == 'pack' || pkgLower == 'tub' || pkgLower == 'bundle') ? 'packs' : 'pcs';
              final shortSup = _selectedSupplier.split(' ').first;
              await _purchaseService.saveInflowPreset(
                name: '$shortSup: ${Formatters.number(qty)} $ingName',
                supplierName: _selectedSupplier,
                ingredientId: lastLineForPreset['ingredient_id'] as int,
                quantity: qty,
                unitPrice: enteredPrice,
                unitMode: mode,
                category: lastLineForPreset['category'] as String? ?? _selectedCategory,
                paymentTerms: _paymentTerms,
              );
              final refreshed = await _purchaseService.getInflowPresets();
              if (mounted) setState(() => _presets = refreshed);
            },
          ),
        ),
      );

      await _loadInitialData();
      if (mounted) {
        _tabController.animateTo(1);
      }
    } catch (e) {
      if (mounted) {
        FeedbackService.instance.errorAlert();
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving inflow: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  Future<void> _openReverseModalSheet(Map<String, dynamic> purchase) async {
    final purchaseId = purchase['id'] as int;
    final items = (purchase['items'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];
    final label = items.isNotEmpty
        ? (items.first['ingredient_name'] as String? ?? 'Stock Inflow')
        : 'Stock Inflow';
    final total = (purchase['total_amount'] as num).toDouble();

    final noteCtrl = TextEditingController();
    String selectedReason = AppConstants.reversalReasons.first;

    final confirmedResult = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
        final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
        final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;

        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                14,
                18,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: subColor.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Reverse Stock Inflow',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$label • ${Formatters.currency(total)}',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: accentColor),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Select reversal reason',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: subColor),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: AppConstants.reversalReasons.map((reason) {
                      final active = selectedReason == reason;
                      return ChoiceChip(
                        label: Text(reason),
                        selected: active,
                        onSelected: (_) {
                          FeedbackService.instance.selectionClick();
                          setSheetState(() => selectedReason = reason);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Short Note (Optional)',
                      hintText: 'e.g. Returned torn packs to supplier',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Cancel'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isDark ? AppColors.highlightRed : AppColors.danger,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => Navigator.pop(ctx, {
                              'reason': selectedReason,
                              'note': noteCtrl.text.trim(),
                            }),
                            child: const Text(
                              'Confirm Reverse',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    noteCtrl.dispose();

    if (confirmedResult == null) return;
    try {
      await _purchaseService.reversePurchase(
        purchaseId,
        reason: confirmedResult['reason'] ?? 'Wrong qty',
        note: confirmedResult['note'],
      );
      await HapticFeedback.lightImpact();
      FeedbackService.instance.actionSuccess();
      await _loadInitialData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Reversed "$label" (${confirmedResult['reason']})'),
            backgroundColor: AppColors.success,
          ),
        );
        await LowStockAlertService.instance.notifyIfLowStock(
          context: context,
          requireStockHistory: true,
          forcePopup: true,
        );
      }
    } catch (e) {
      if (mounted) {
        FeedbackService.instance.errorAlert();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Bad state: ', '')),
            backgroundColor: AppColors.danger,
          ),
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
        title: const Text('Purchases & Inventory Inflow'),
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
              labelPadding: const EdgeInsets.symmetric(horizontal: 12),
              labelStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
              unselectedLabelStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
              tabs: const [
                Tab(height: 36, text: 'New Purchase'),
                Tab(height: 36, text: 'Purchase History'),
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
                _buildNewPurchaseTab(),
                _buildPurchaseHistoryTab(),
              ],
            ),
    );
  }

  Widget _buildNewPurchaseTab() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
    final cardBg = isDark ? AppColors.cardDark : AppColors.cardLight;
    final borderColor = isDark ? AppColors.borderDark : AppColors.borderLight;
    final selectedIng = _selectedIngredient;
    final selectedIngName = selectedIng?['name'] as String? ?? 'Select Ingredient';
    final selectedBaseUnit = selectedIng?['measurement_unit'] as String? ?? 'pieces';
    final containerSingular = _containerUnitSingular(selectedIng);
    final containerPlural = _containerUnitPlural(selectedIng);

    final categories = List<String>.from(AppConstants.ingredientCategories);
    if (!categories.contains(_selectedCategory)) {
      categories.insert(0, _selectedCategory);
    }

    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Add Stock Inflow',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: isDark ? AppColors.textDark : AppColors.darkText,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Record inventory intake from suppliers',
                            style: TextStyle(fontSize: 12.5, color: subColor),
                          ),
                        ],
                      ),
                    ),
                    InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _purchaseDate,
                          firstDate: DateTime(2025),
                          lastDate: DateTime.now().add(const Duration(days: 1)),
                        );
                        if (picked != null && mounted) {
                          setState(() => _purchaseDate = picked);
                        }
                      },
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 40),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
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
                                Formatters.displayDate(Formatters.date(_purchaseDate)),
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
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // One-Tap Repeat Restock Presets
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Quick Repeat Presets',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: subColor),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: _saveCurrentAsPreset,
                      icon: Icon(Icons.bookmark_add_outlined, size: 15, color: accentColor),
                      label: Text(
                        'Save Current',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: accentColor),
                      ),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        minimumSize: const Size(0, 34),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                  ],
                ),
                if (_presets.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _presets.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final pr = _presets[idx];
                        return InputChip(
                          label: Text(
                            pr['name'] as String,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark ? AppColors.textDark : AppColors.darkText,
                            ),
                          ),
                          avatar: Icon(Icons.flash_on_rounded, size: 15, color: accentColor),
                          backgroundColor: cardBg,
                          side: BorderSide(color: borderColor),
                          onPressed: () => _applyPreset(pr),
                          onDeleted: () async {
                            await _purchaseService.deleteInflowPreset(pr['id'] as int);
                            final refreshed = await _purchaseService.getInflowPresets();
                            if (mounted) setState(() => _presets = refreshed);
                          },
                          deleteIconColor: subColor,
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 12),

                // Supplier dropdown card
                _buildFieldLabel('Supplier', subColor),
                const SizedBox(height: 6),
                Container(
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.storefront_outlined, color: accentColor, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _selectedSupplier,
                            isExpanded: true,
                            itemHeight: 54,
                            dropdownColor: cardBg,
                            items: [
                              ..._supplierOptions.map((s) {
                                return DropdownMenuItem<String>(
                                  value: s['name']!,
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        s['name']!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                          color: isDark ? AppColors.textDark : AppColors.darkText,
                                        ),
                                      ),
                                      Text(
                                        s['subtitle']!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontSize: 11, color: subColor),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                              DropdownMenuItem<String>(
                                value: '__add_custom__',
                                child: Text(
                                  '+ Add Custom Supplier...',
                                  style: TextStyle(color: accentColor, fontWeight: FontWeight.w700, fontSize: 13.5),
                                ),
                              ),
                            ],
                            onChanged: (val) {
                              if (val == '__add_custom__') {
                                _showAddCustomSupplierDialog();
                              } else if (val != null) {
                                FeedbackService.instance.selectionClick();
                                setState(() => _selectedSupplier = val);
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Select Item dropdown card
                _buildFieldLabel('Select Item', subColor),
                const SizedBox(height: 6),
                Container(
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          _iconForIngredient(selectedIngName, _selectedCategory),
                          color: accentColor,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<int>(
                            value: _selectedIngredientId,
                            isExpanded: true,
                            itemHeight: 54,
                            dropdownColor: cardBg,
                            items: _allIngredients.map((ing) {
                              final cat = (ing['category'] as String? ?? 'Bakery / Savory Buns');
                              return DropdownMenuItem<int>(
                                value: ing['id'] as int,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ing['name'] as String,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                        color: isDark ? AppColors.textDark : AppColors.darkText,
                                      ),
                                    ),
                                    Text(
                                      cat,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 11, color: subColor),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val != null) {
                                FeedbackService.instance.selectionClick();
                                _selectIngredient(val);
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Packet-to-Piece Conversion Toggle + pcs/pack input
                ValueListenableBuilder<String>(
                  valueListenable: _unitModeNotifier,
                  builder: (_, unitMode, __) {
                    final isPackMode = unitMode == 'packs';
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'Entry Unit Mode',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: subColor),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: cardBg,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: borderColor),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _buildUnitModeChip('pcs', _shortUnit(selectedBaseUnit), !isPackMode, isDark),
                                  const SizedBox(width: 4),
                                  _buildUnitModeChip('packs', containerPlural, isPackMode, isDark),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (isPackMode) ...[
                          const SizedBox(height: 10),
                          ValueListenableBuilder<double>(
                            valueListenable: _activeQtyNotifier,
                            builder: (_, qty, __) {
                              return ValueListenableBuilder<double>(
                                valueListenable: _unitsPerPackNotifier,
                                builder: (_, upp, __) {
                                  return ValueListenableBuilder<double>(
                                    valueListenable: _activeUnitPriceNotifier,
                                    builder: (_, packPrice, __) {
                                      final usable = qty * upp;
                                      final perPc = upp > 0 && packPrice > 0 ? (packPrice / upp) : 0.0;
                                      return Row(
                                        children: [
                                          SizedBox(
                                            width: 125,
                                            child: TextField(
                                              controller: _unitsPerPackController,
                                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                              decoration: InputDecoration(
                                                labelText: '${_shortUnit(selectedBaseUnit)} / $containerSingular',
                                                isDense: true,
                                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                              ),
                                              onChanged: (v) {
                                                _unitsPerPackNotifier.value = Formatters.parseDouble(v);
                                              },
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                              decoration: BoxDecoration(
                                                color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(color: borderColor),
                                              ),
                                              child: Text(
                                                '${Formatters.number(usable)} ${_shortUnit(selectedBaseUnit)}'
                                                '${perPc > 0 ? ' • ${Formatters.currency(perPc)}/${_singularUnit(selectedBaseUnit)}' : ''}',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: accentColor,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  );
                                },
                              );
                            },
                          ),
                        ],
                        const SizedBox(height: 12),

                        // Quantity stepper + Unit Price with Price-Drift Alert
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 5,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildFieldLabel(
                                    isPackMode ? 'Quantity ($containerPlural)' : 'Quantity (${_shortUnit(selectedBaseUnit)})',
                                    subColor,
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    height: 52,
                                    decoration: BoxDecoration(
                                      color: cardBg,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: borderColor),
                                    ),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 48,
                                          height: 52,
                                          child: IconButton(
                                            icon: Icon(Icons.remove, size: 18, color: accentColor),
                                            tooltip: 'Decrease quantity',
                                            onPressed: () {
                                              final cur = _activeQtyNotifier.value;
                                              if (cur > 1) {
                                                _setQuantity(cur - 1);
                                              } else if (cur > 0) {
                                                _setQuantity(0);
                                              }
                                            },
                                          ),
                                        ),
                                        Expanded(
                                          child: TextField(
                                            controller: _qtyController,
                                            textAlign: TextAlign.center,
                                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                            style: TextStyle(
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700,
                                              color: isDark ? AppColors.textDark : AppColors.darkText,
                                            ),
                                            decoration: const InputDecoration(
                                              border: InputBorder.none,
                                              enabledBorder: InputBorder.none,
                                              focusedBorder: InputBorder.none,
                                              contentPadding: EdgeInsets.zero,
                                              isDense: true,
                                            ),
                                            onChanged: (v) {
                                              _activeQtyNotifier.value = Formatters.parseDouble(v);
                                            },
                                          ),
                                        ),
                                        SizedBox(
                                          width: 48,
                                          height: 52,
                                          child: IconButton(
                                            icon: Icon(Icons.add, size: 18, color: accentColor),
                                            tooltip: 'Increase quantity',
                                            onPressed: () {
                                              _setQuantity(_activeQtyNotifier.value + 1);
                                            },
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 5,
                              child: ValueListenableBuilder<double>(
                                valueListenable: _activeUnitPriceNotifier,
                                builder: (_, enteredPrice, __) {
                                  return ValueListenableBuilder<double>(
                                    valueListenable: _unitsPerPackNotifier,
                                    builder: (_, upp, __) {
                                      final currentPerPc = _effectivePerPieceCost(enteredPrice, unitMode, upp);
                                      final prev = _lastConfirmedPerUnitCost;
                                      final double driftPerPc =
                                          (prev != null && prev > 0 && currentPerPc > prev + 0.001)
                                              ? (currentPerPc - prev)
                                              : 0.0;
                                      final hasDrift = driftPerPc > 0.0;
                                      final driftColor = isDark ? AppColors.highlightOrange : AppColors.warning;

                                      return Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          _buildFieldLabel(
                                            isPackMode ? 'Price per ${_capitalized(containerSingular)}' : 'Unit Price',
                                            hasDrift ? driftColor : subColor,
                                          ),
                                          const SizedBox(height: 6),
                                          SizedBox(
                                            height: 52,
                                            child: TextField(
                                              controller: _unitPriceController,
                                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700,
                                                color: isDark ? AppColors.textDark : AppColors.darkText,
                                              ),
                                              decoration: InputDecoration(
                                                prefixText: 'LKR ',
                                                prefixStyle: TextStyle(
                                                  color: hasDrift ? driftColor : accentColor,
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13.5,
                                                ),
                                                hintText: '0.00',
                                                contentPadding:
                                                    const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                                                enabledBorder: hasDrift
                                                    ? OutlineInputBorder(
                                                        borderRadius: BorderRadius.circular(12),
                                                        borderSide: BorderSide(color: driftColor, width: 1.6),
                                                      )
                                                    : null,
                                                focusedBorder: hasDrift
                                                    ? OutlineInputBorder(
                                                        borderRadius: BorderRadius.circular(12),
                                                        borderSide: BorderSide(color: driftColor, width: 2.0),
                                                      )
                                                    : null,
                                              ),
                                              onChanged: (v) {
                                                _activeUnitPriceNotifier.value = Formatters.parseDouble(v);
                                              },
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            hasDrift
                                                ? '+${Formatters.currency(driftPerPc)} vs last batch'
                                                : (isPackMode
                                                    ? 'Per $containerSingular'
                                                    : 'Per ${_singularUnit(selectedBaseUnit) == 'pc' ? 'piece' : _singularUnit(selectedBaseUnit)}'),
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: hasDrift ? FontWeight.w700 : FontWeight.w400,
                                              color: hasDrift ? driftColor : subColor,
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),

                // Highlighted Total Amount live preview bar
                ValueListenableBuilder<double>(
                  valueListenable: _activeQtyNotifier,
                  builder: (_, qty, __) {
                    return ValueListenableBuilder<double>(
                      valueListenable: _activeUnitPriceNotifier,
                      builder: (_, unitPrice, __) {
                        final lineTotal = (qty > 0 && unitPrice > 0) ? qty * unitPrice : 0.0;
                        return Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppColors.highlightYellow.withValues(alpha: 0.12)
                                : AppColors.accentGold.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: accentColor.withValues(alpha: 0.55),
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  'Total Amount:',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: isDark ? AppColors.textDark : AppColors.darkText,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                Formatters.currency(lineTotal),
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: accentColor,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
                const SizedBox(height: 12),

                // Category dropdown
                _buildFieldLabel('Category', subColor),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: _selectedCategory,
                  isExpanded: true,
                  dropdownColor: cardBg,
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                  items: categories.map((cat) {
                    return DropdownMenuItem<String>(
                      value: cat,
                      child: Text(cat, overflow: TextOverflow.ellipsis),
                    );
                  }).toList(),
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _selectedCategory = v);
                    }
                  },
                ),
                const SizedBox(height: 12),

                // Payment Terms 3-way segmented toggle
                _buildFieldLabel('Payment Terms', subColor),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor),
                  ),
                  child: Row(
                    children: [
                      _buildTermsSegment(AppConstants.paymentTermCod, 'Cash on Delivery', isDark),
                      _buildTermsSegment(AppConstants.paymentTermCredit14, 'Credit (14 Days)', isDark),
                      _buildTermsSegment(AppConstants.paymentTermPaidAdvance, 'Paid (Advance)', isDark),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Notes (Optional)
                _buildFieldLabel('Notes (Optional)', subColor),
                const SizedBox(height: 6),
                TextField(
                  controller: _notesController,
                  decoration: const InputDecoration(
                    hintText: 'Add delivery notes, driver info, or remarks...',
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  ),
                ),
                const SizedBox(height: 14),

                // Inflow Summary (N Items) staged list
                ValueListenableBuilder<List<Map<String, dynamic>>>(
                  valueListenable: _stagedItemsNotifier,
                  builder: (_, staged, __) {
                    if (staged.isEmpty) return const SizedBox.shrink();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'Inflow Summary (${staged.length} ${staged.length == 1 ? 'Item' : 'Items'})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? AppColors.textDark : AppColors.darkText,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Staged for commit',
                              style: TextStyle(fontSize: 11.5, color: subColor),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ...staged.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final item = entry.value;
                          final usableQty = (item['usable_stock_qty'] as num).toDouble();
                          final stockUnit = item['stock_unit'] as String? ?? 'pieces';
                          final perPiece = (item['unit_price'] as num).toDouble();
                          final total = (item['total_cost'] as num).toDouble();

                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                            decoration: BoxDecoration(
                              color: cardBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: borderColor),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              item['ingredient_name'] as String,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                                color: isDark ? AppColors.textDark : AppColors.darkText,
                                              ),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: isDark
                                                  ? AppColors.darkWarningBackground
                                                  : const Color(0xFFFEF3C7),
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                            child: Text(
                                              'Pending Add',
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w600,
                                                color: isDark ? AppColors.highlightOrange : AppColors.warning,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Row(
                                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            '${Formatters.number(usableQty)} ${_shortUnit(stockUnit)} • ${Formatters.currency(perPiece)} / ${_singularUnit(stockUnit)}',
                                            style: TextStyle(fontSize: 12.5, color: subColor),
                                          ),
                                          Text(
                                            Formatters.currency(total),
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w800,
                                              color: accentColor,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  icon: Icon(Icons.delete_outline, color: AppColors.highlightRed, size: 20),
                                  tooltip: 'Remove item',
                                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                  onPressed: () => _removeStagedItem(idx),
                                ),
                              ],
                            ),
                          );
                        }),
                        const SizedBox(height: 6),
                      ],
                    );
                  },
                ),

                // Outlined full-width button: + Add Another Item to Inflow
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: _stageCurrentItem,
                    icon: Icon(Icons.add, color: accentColor, size: 18),
                    label: Text(
                      '+ Add Another Item to Inflow',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: accentColor,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: accentColor.withValues(alpha: 0.7), width: 1.2),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // Pinned bottom-thumb amber-gold primary CTA
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: isDark ? AppColors.backgroundDark : AppColors.backgroundLight,
              border: Border(top: BorderSide(color: borderColor)),
            ),
            child: ValueListenableBuilder<List<Map<String, dynamic>>>(
              valueListenable: _stagedItemsNotifier,
              builder: (_, staged, __) {
                return ValueListenableBuilder<double>(
                  valueListenable: _activeQtyNotifier,
                  builder: (_, qty, __) {
                    return ValueListenableBuilder<double>(
                      valueListenable: _activeUnitPriceNotifier,
                      builder: (_, unitPrice, __) {
                        final grandTotal = _computeGrandTotal(staged, qty, unitPrice);
                        return SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: ElevatedButton(
                            onPressed: _isSaving ? null : _commitStockInflow,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isDark ? AppColors.highlightYellow : AppColors.accentGold,
                              foregroundColor: AppColors.primaryDark,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              elevation: 2,
                            ),
                            child: _isSaving
                                ? const SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: AppColors.primaryDark,
                                    ),
                                  )
                                : Text(
                                    'Add Stock Inflow · ${Formatters.currency(grandTotal)} →',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                          ),
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUnitModeChip(String mode, String label, bool selected, bool isDark) {
    final selectedBg = isDark ? AppColors.surfaceWarmDark : AppColors.primary;
    final selectedFg = isDark ? AppColors.highlightYellow : Colors.white;
    final unselectedFg = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => _setUnitMode(mode),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? selectedBg : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? selectedFg : unselectedFg,
          ),
        ),
      ),
    );
  }

  Widget _buildFieldLabel(String text, Color color) {
    return Text(
      text,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
    );
  }

  Widget _buildTermsSegment(String value, String label, bool isDark) {
    final selected = _paymentTerms == value;
    final selectedBg = isDark ? AppColors.surfaceWarmDark : AppColors.primary;
    final selectedFg = isDark ? AppColors.highlightYellow : Colors.white;
    final unselectedFg = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () {
          if (_paymentTerms != value) {
            FeedbackService.instance.selectionClick();
            setState(() => _paymentTerms = value);
          }
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 42),
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? selectedBg : Colors.transparent,
              borderRadius: BorderRadius.circular(9),
              border: selected && isDark
                  ? Border.all(color: AppColors.highlightYellow.withValues(alpha: 0.45))
                  : null,
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.2,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? selectedFg : unselectedFg,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPurchaseHistoryTab() {
    if (_purchaseHistory.isEmpty) {
      return const Center(child: Text('No purchase records found.'));
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
    final qtyColor = isDark ? AppColors.textDark.withValues(alpha: 0.88) : AppColors.darkText;
    final amountColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final cardBg = isDark ? AppColors.cardDark : AppColors.cardLight;
    final borderColor = isDark ? AppColors.borderDark : AppColors.borderLight;

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      itemCount: _purchaseHistory.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (ctx, idx) {
        final p = _purchaseHistory[idx];
        final rawSupplier = (p['supplier_name'] as String? ?? '').trim();
        final supplier = rawSupplier.isNotEmpty ? rawSupplier : 'Direct Market';
        final total = (p['total_amount'] as num).toDouble();
        final status = (p['status'] as String? ?? 'confirmed').toLowerCase();
        final isReversed = status == 'reversed' || status == 'cancelled';
        final reversedAt = p['reversed_at'] as String?;
        final reversalReason = (p['reversal_reason'] as String? ?? '').trim();
        final items = (p['items'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];

        final String titleText;
        final String qtyLineText;
        if (items.length == 1) {
          final item = items.first;
          titleText = item['ingredient_name'] as String? ?? 'Stock Inflow';
          final stockQty = (item['stock_quantity'] as num).toDouble();
          final stockUnit = item['stock_unit'] as String? ?? 'pieces';
          final unitCost = (item['unit_cost'] as num).toDouble();
          qtyLineText =
              '${Formatters.number(stockQty)} ${_shortUnit(stockUnit)} • ${Formatters.currency(unitCost)} / ${_singularUnit(stockUnit)}';
        } else if (items.length > 1) {
          final firstName = items.first['ingredient_name'] as String? ?? 'Stock Inflow';
          titleText = '$firstName +${items.length - 1} more';
          qtyLineText = items.map((it) {
            final iName = it['ingredient_name'] as String? ?? 'Item';
            final sQty = (it['stock_quantity'] as num).toDouble();
            final sUnit = _shortUnit(it['stock_unit'] as String? ?? 'pieces');
            final uCost = (it['unit_cost'] as num).toDouble();
            return '$iName: ${Formatters.number(sQty)} $sUnit • ${Formatters.currency(uCost)}/${_singularUnit(sUnit)}';
          }).join('\n');
        } else {
          titleText = 'Stock Inflow';
          qtyLineText = Formatters.displayDate(p['purchase_date'] as String? ?? '');
        }

        final statusBg = isReversed
            ? (isDark ? AppColors.darkDangerBackground : const Color(0xFFFEE2E2))
            : (isDark ? AppColors.darkSuccessBackground : const Color(0xFFDCFCE7));
        final statusFg = isReversed
            ? (isDark ? AppColors.highlightRed : AppColors.danger)
            : (isDark ? AppColors.highlightGreen : const Color(0xFF15803D));
        final statusLabel = isReversed ? 'Reversed' : 'Confirmed';

        return Container(
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor, width: 1.0),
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
                        color: isReversed
                            ? subColor
                            : (isDark ? AppColors.textDark : AppColors.darkText),
                        decoration: isReversed ? TextDecoration.lineThrough : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    Formatters.currency(total),
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: isReversed ? subColor : amountColor,
                      decoration: isReversed ? TextDecoration.lineThrough : null,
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
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 5),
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
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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
                        const SizedBox(width: 6),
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
                  if (!isReversed)
                    InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => _openReverseModalSheet(p),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 36, minWidth: 88),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: borderColor),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.replay, size: 14, color: amountColor),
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
                    )
                  else
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: borderColor),
                        ),
                        child: Text(
                          _formatReversedChip(reversedAt, reversalReason),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: subColor),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  String _formatReversedChip(String? reversedAt, String reason) {
    final datePart = (reversedAt != null && reversedAt.length >= 10)
        ? Formatters.displayDate(reversedAt.substring(0, 10))
        : null;
    if (reason.isNotEmpty && datePart != null) return '$reason • $datePart';
    if (reason.isNotEmpty) return reason;
    if (datePart != null) return 'Reversed $datePart';
    return 'Reversed';
  }
}
