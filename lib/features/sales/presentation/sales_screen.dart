import 'package:flutter/material.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/services/low_stock_alert_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../products/data/product_service.dart';
import '../../recipes/data/recipe_service.dart';
import '../data/sales_service.dart';

class SalesScreen extends StatefulWidget {
  final bool isActive;

  const SalesScreen({super.key, this.isActive = true});

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  final SalesService _salesService = SalesService();
  final ProductService _productService = ProductService();
  final RecipeService _recipeService = RecipeService();

  late DateTime _selectedDate;
  List<Map<String, dynamic>> _products = [];
  final Map<int, int> _quantities = {};
  final Map<int, double> _customActualUsage = {};
  final Map<int, List<Map<String, dynamic>>> _productRecipeCache = {};
  List<Map<String, dynamic>> _expectedUsageList = [];

  bool _isLoading = true;
  bool _isSaving = false;
  int _loadSequence = 0;
  int? _editingSaleId;
  bool _isLockedExistingSale = false;
  bool _isCancelledSale = false;
  final TextEditingController _notesController = TextEditingController();
  final TextEditingController _bankQrController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedDate = DateTime.now();
    RecipeService.recipeChanges.addListener(_onCatalogChanged);
    ProductService.productChanges.addListener(_onCatalogChanged);
    _loadProducts(loadSavedForDate: true);
  }

  @override
  void didUpdateWidget(covariant SalesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      final hasUnsavedInput = _quantities.values.any((q) => q > 0) || _notesController.text.isNotEmpty;
      _loadProducts(showLoader: false, loadSavedForDate: !hasUnsavedInput);
    }
  }

  @override
  void dispose() {
    RecipeService.recipeChanges.removeListener(_onCatalogChanged);
    ProductService.productChanges.removeListener(_onCatalogChanged);
    _notesController.dispose();
    _bankQrController.dispose();
    super.dispose();
  }

  void _onCatalogChanged() {
    if (mounted) {
      _loadProducts(showLoader: false, loadSavedForDate: false);
    }
  }

  String _relativeDateTag(String dateStr) {
    final now = DateTime.now();
    if (dateStr == Formatters.date(now)) return 'Today';
    if (dateStr == Formatters.date(now.subtract(const Duration(days: 1)))) return 'Yesterday';
    return Formatters.displayDate(dateStr);
  }

  Future<void> _loadProducts({
    bool showLoader = true,
    bool loadSavedForDate = false,
  }) async {
    final seq = ++_loadSequence;
    if (showLoader || _products.isEmpty) {
      setState(() => _isLoading = true);
    }

    final prods = await _productService.getProducts(activeOnly: true);
    final dateStr = Formatters.date(_selectedDate);

    final freshRecipeCache = <int, List<Map<String, dynamic>>>{};
    for (final p in prods) {
      final pid = p['id'] as int;
      final usage = await _recipeService.calculateTheoreticalUsage(
        productId: pid,
        quantitySold: 1,
        saleDate: dateStr,
      );
      freshRecipeCache[pid] = usage;
    }

    Map<String, dynamic>? existingSale;
    List<Map<String, dynamic>> existingItems = [];
    if (loadSavedForDate) {
      existingSale = await _salesService.getDailySaleByDate(dateStr);
      if (existingSale != null) {
        existingItems = await _salesService.getDailySaleItems(existingSale['id'] as int);
      }
    }

    if (mounted && seq == _loadSequence) {
      setState(() {
        _products = prods;
        _productRecipeCache
          ..clear()
          ..addAll(freshRecipeCache);

        if (loadSavedForDate) {
          _quantities.clear();
          for (final p in prods) {
            _quantities[p['id'] as int] = 0;
          }
          _customActualUsage.clear();

          if (existingSale != null) {
            _editingSaleId = existingSale['id'] as int;
            final notes = (existingSale['notes'] as String?) ?? '';
            _isCancelledSale = notes.startsWith('CANCELLED:');
            _isLockedExistingSale = _isCancelledSale || !SalesService.isEditableSaleDate(dateStr);
            _notesController.text = notes;
            final savedBankQr = (existingSale['bank_qr_amount'] as num?)?.toDouble() ?? 0.0;
            _bankQrController.text = savedBankQr > 0
                ? (savedBankQr % 1 == 0 ? savedBankQr.toInt().toString() : savedBankQr.toStringAsFixed(2))
                : '';
            for (final item in existingItems) {
              _quantities[item['product_id'] as int] = (item['quantity_sold'] as num).toInt();
            }
          } else {
            _editingSaleId = null;
            _isCancelledSale = false;
            _isLockedExistingSale = false;
            _notesController.clear();
            _bankQrController.clear();
          }
        } else {
          for (final p in prods) {
            _quantities.putIfAbsent(p['id'] as int, () => 0);
          }
        }

        _isLoading = false;
        _recomputeExpectedUsageSync();
      });
    }
  }

  void _updateQuantity(int productId, int delta) {
    final current = _quantities[productId] ?? 0;
    final updated = (current + delta).clamp(0, 9999);
    if (updated != current) {
      FeedbackService.instance.selectionClick();
    }
    setState(() {
      _quantities[productId] = updated;
      _recomputeExpectedUsageSync();
    });
  }

  void _recomputeExpectedUsageSync() {
    final aggregated = <int, Map<String, dynamic>>{};
    for (final entry in _quantities.entries) {
      final pid = entry.key;
      final qty = entry.value;
      if (qty <= 0) continue;

      final items = _productRecipeCache[pid] ?? [];
      for (final u in items) {
        final iid = u['ingredient_id'] as int;
        final perUnit = (u['total_quantity'] as num).toDouble();
        final totalQ = perUnit * qty;
        if (aggregated.containsKey(iid)) {
          aggregated[iid]!['quantity'] += totalQ;
        } else {
          aggregated[iid] = {
            'ingredient_id': iid,
            'name': u['ingredient_name'],
            'unit': u['unit'],
            'quantity': totalQ,
          };
        }
      }
    }
    _expectedUsageList = aggregated.values.toList();
  }

  double _computeTotalRevenue() {
    double total = 0.0;
    for (final p in _products) {
      final pid = p['id'] as int;
      final qty = _quantities[pid] ?? 0;
      final price = (p['selling_price'] as num).toDouble();
      total += qty * price;
    }
    return total;
  }

  Future<void> _saveDailySales() async {
    if (_isLockedExistingSale) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Only today and yesterday sales can be edited.')),
      );
      return;
    }

    final hasItems = _quantities.values.any((q) => q > 0);
    if (!hasItems) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter quantity for at least one product sold.')),
      );
      return;
    }

    final isEditing = _editingSaleId != null;
    final dateStr = Formatters.date(_selectedDate);
    final totalRevenue = _computeTotalRevenue();
    final bankQrAmount = Formatters.parseDouble(_bankQrController.text).clamp(0.0, totalRevenue);
    final cashAmount = (totalRevenue - bankQrAmount).clamp(0.0, totalRevenue);

    // Confirm dialog
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          title: Text(isEditing ? 'Confirm Sales Update' : 'Confirm Daily Sales'),
          content: Text(
            isEditing
                ? 'Update recorded sales for $dateStr?\n\nNew Total Revenue: ${Formatters.currency(totalRevenue)}\nPrevious stock deductions will be reversed and re-applied via FIFO.'
                : 'Record daily sales for $dateStr?\n\nTotal Revenue: ${Formatters.currency(totalRevenue)}\nIngredients will be deducted via FIFO.',
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, false),
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
                elevation: isDark ? 2 : 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              child: Text(
                isEditing ? 'Confirm & Update' : 'Confirm & Save',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    setState(() => _isSaving = true);
    try {
      if (isEditing) {
        await _salesService.updateDailySales(
          saleId: _editingSaleId!,
          productQuantities: _quantities,
          customActualUsage: _customActualUsage.isNotEmpty ? _customActualUsage : null,
          cashAmount: cashAmount,
          bankQrAmount: bankQrAmount,
          notes: _notesController.text,
          onlyTodayOrYesterday: true,
        );
      } else {
        await _salesService.recordDailySales(
          saleDate: dateStr,
          productQuantities: _quantities,
          customActualUsage: _customActualUsage.isNotEmpty ? _customActualUsage : null,
          cashAmount: cashAmount,
          bankQrAmount: bankQrAmount,
          notes: _notesController.text,
        );
      }

      if (mounted) {
        FeedbackService.instance.saleSuccess();
        final consumedIngIds = _expectedUsageList.map((e) => e['ingredient_id'] as int).toSet();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isEditing
                  ? 'Daily sales for $dateStr updated successfully!'
                  : 'Daily sales for $dateStr saved successfully!',
            ),
            backgroundColor: AppColors.success,
          ),
        );
        setState(() => _isSaving = false);
        await _loadProducts(showLoader: false, loadSavedForDate: true);
        if (mounted && consumedIngIds.isNotEmpty) {
          await LowStockAlertService.instance.notifyIfLowStock(
            context: context,
            onlyIngredientIds: consumedIngIds,
            forcePopup: true,
          );
        }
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
    final totalRevenue = _computeTotalRevenue();
    final isEditing = _editingSaleId != null && !_isLockedExistingSale;

    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Edit Daily Sales' : 'Record Daily Sales'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Reload Recipes & Saved Sales',
            onPressed: () => _loadProducts(loadSavedForDate: true),
          ),
          IconButton(
            icon: const Icon(Icons.history),
            tooltip: 'Sales History',
            onPressed: () => _showSalesHistory(context),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildDateSelector(),
                  _buildEditStatusBanner(),
                  const SizedBox(height: 16),
                  _buildProductQuantitiesCard(),
                  const SizedBox(height: 16),
                  _buildExpectedUsageCard(),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _notesController,
                    readOnly: _isLockedExistingSale,
                    decoration: const InputDecoration(
                      labelText: 'Daily Notes (Optional)',
                      hintText: 'e.g. Rainy day, special morning discount applied',
                    ),
                  ),
                  const SizedBox(height: 24),
                  _buildSaveButton(totalRevenue),
                  const SizedBox(height: 30),
                ],
              ),
            ),
    );
  }

  Widget _buildDateSelector() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dateStr = Formatters.date(_selectedDate);
    final relTag = _relativeDateTag(dateStr);
    return Card(
      child: ListTile(
        leading: Icon(Icons.calendar_month, color: isDark ? AppColors.highlightYellow : AppColors.primary),
        title: Text('Sale Date', style: TextStyle(fontSize: 12, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText)),
        subtitle: Text(
          relTag == Formatters.displayDate(dateStr) ? relTag : '$relTag (${Formatters.displayDate(dateStr)})',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: isDark ? AppColors.textDark : AppColors.darkText),
        ),
        trailing: OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
            side: BorderSide(color: isDark ? AppColors.highlightYellow : AppColors.primary),
          ),
          child: const Text('Change'),
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: _selectedDate,
              firstDate: DateTime(2025),
              lastDate: DateTime.now().add(const Duration(days: 1)),
            );
            if (picked != null) {
              setState(() => _selectedDate = picked);
              _loadProducts(loadSavedForDate: true);
            }
          },
        ),
      ),
    );
  }

  Widget _buildEditStatusBanner() {
    if (_editingSaleId == null) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dateStr = Formatters.date(_selectedDate);
    final relTag = _relativeDateTag(dateStr);

    if (_isLockedExistingSale) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Card(
          color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
          child: ListTile(
            dense: true,
            leading: Icon(
              _isCancelledSale ? Icons.cancel_outlined : Icons.lock_outline,
              color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
            ),
            title: Text(
              _isCancelledSale ? 'Cancelled Sale Record' : 'Historical Sale (Locked)',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 13,
                color: isDark ? AppColors.textDark : AppColors.darkText,
              ),
            ),
            subtitle: Text(
              _isCancelledSale
                  ? 'This daily sale was cancelled and cannot be edited.'
                  : 'Only today and yesterday sales can be edited.',
              style: TextStyle(
                fontSize: 11,
                color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Card(
        color: isDark ? AppColors.darkWarningBackground : AppColors.warningBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: isDark ? AppColors.highlightYellow : AppColors.warning, width: 1.2),
        ),
        child: ListTile(
          dense: true,
          leading: Icon(Icons.edit_note, color: isDark ? AppColors.highlightYellow : AppColors.warning),
          title: Text(
            'Editing Recorded Sale ($relTag)',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 13,
              color: isDark ? AppColors.highlightYellow : AppColors.darkText,
            ),
          ),
          subtitle: Text(
            'Adjust quantities below and tap Update Daily Sales.',
            style: TextStyle(
              fontSize: 11,
              color: isDark ? AppColors.textDark : AppColors.secondaryText,
            ),
          ),
          trailing: TextButton(
            onPressed: () => _loadProducts(showLoader: false, loadSavedForDate: true),
            child: Text(
              'Reset',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: isDark ? AppColors.highlightYellow : AppColors.primary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProductQuantitiesCard() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Enter Quantities Sold', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: isDark ? AppColors.textDark : AppColors.darkText)),
            const SizedBox(height: 4),
            Text('Tap + or - to record items sold today', style: TextStyle(fontSize: 12, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText)),
            const Divider(height: 24),
            ..._products.map((p) {
              final pid = p['id'] as int;
              final name = p['name'] as String;
              final price = (p['selling_price'] as num).toDouble();
              final qty = _quantities[pid] ?? 0;
              final lineTotal = qty * price;

              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: isDark ? AppColors.textDark : AppColors.darkText)),
                          Text(
                            '${Formatters.currency(price)} each • Total: ${Formatters.currency(lineTotal)}',
                            style: TextStyle(fontSize: 12, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          icon: Icon(Icons.remove_circle_outline, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                          onPressed: _isLockedExistingSale ? null : () => _updateQuantity(pid, -1),
                        ),
                        Container(
                          width: 44,
                          alignment: Alignment.center,
                          child: Text('$qty', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: isDark ? AppColors.textDark : AppColors.darkText)),
                        ),
                        IconButton(
                          icon: Icon(Icons.add_circle, color: isDark ? AppColors.highlightYellow : AppColors.primary),
                          onPressed: _isLockedExistingSale ? null : () => _updateQuantity(pid, 1),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildExpectedUsageCard() {
    if (_expectedUsageList.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Expected Ingredient Consumption', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: isDark ? AppColors.textDark : AppColors.darkText)),
                Text('${_expectedUsageList.length} items', style: TextStyle(fontSize: 11, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText)),
              ],
            ),
            const SizedBox(height: 6),
            Text('Automatically calculated via recipes and deducted via FIFO', style: TextStyle(fontSize: 11, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText)),
            const Divider(height: 18),
            ..._expectedUsageList.map((u) {
              final name = u['name'] as String;
              final unit = u['unit'] as String;
              final qty = (u['quantity'] as num).toDouble();
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(name, style: TextStyle(fontSize: 12, color: isDark ? AppColors.textDark : AppColors.darkText)),
                    Text(
                      Formatters.quantity(qty, unit),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                        color: isDark ? AppColors.highlightYellow : AppColors.primary,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildSaveButton(double totalRevenue) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isEditing = _editingSaleId != null && !_isLockedExistingSale;
    final bankQr = Formatters.parseDouble(_bankQrController.text).clamp(0.0, totalRevenue);
    final cashSplit = (totalRevenue - bankQr).clamp(0.0, totalRevenue);

    return Column(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tender Split (Cash vs Bank / QR)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: isDark ? AppColors.textDark : AppColors.darkText,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Cash Sales',
                            style: TextStyle(
                              fontSize: 11,
                              color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            Formatters.currency(cashSplit),
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: isDark ? AppColors.highlightGreen : AppColors.success,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _bankQrController,
                        enabled: !_isLockedExistingSale,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Bank / QR Transfer',
                          prefixText: 'LKR ',
                          hintText: '0.00',
                          isDense: true,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Daily Sales Revenue:', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: isDark ? AppColors.textDark : AppColors.darkText)),
            Text(
              Formatters.currency(totalRevenue),
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: isDark ? AppColors.highlightGreen : AppColors.success,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton(
            onPressed: (_isSaving || _isLockedExistingSale) ? null : _saveDailySales,
            style: ElevatedButton.styleFrom(
              backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
              foregroundColor: isDark ? const Color(0xFF160E0A) : Colors.white,
            ),
            child: _isSaving
                ? CircularProgressIndicator(color: isDark ? const Color(0xFF160E0A) : Colors.white)
                : Text(
                    _isLockedExistingSale
                        ? 'Editing Locked (Today & Yesterday Only)'
                        : (isEditing ? 'Update Daily Sales' : 'Save Daily Sales'),
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
          ),
        ),
      ],
    );
  }

  void _showSalesHistory(BuildContext context) async {
    final history = await _salesService.getDailySales();
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          minChildSize: 0.4,
          maxChildSize: 0.95,
          expand: false,
          builder: (_, controller) {
            return Column(
              children: [
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2)),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text('Recorded Daily Sales History', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Sales from today and yesterday can be edited',
                    style: TextStyle(fontSize: 11, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
                  ),
                ),
                Expanded(
                  child: history.isEmpty
                      ? const Center(child: Text('No daily sales records found.'))
                      : ListView.separated(
                          controller: controller,
                          itemCount: history.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, idx) {
                            final row = history[idx];
                            final saleDate = row['sale_date'] as String;
                            final notes = (row['notes'] as String?) ?? '';
                            final isCancelled = notes.startsWith('CANCELLED:');
                            final canEdit = !isCancelled && SalesService.isEditableSaleDate(saleDate);
                            final relTag = _relativeDateTag(saleDate);
                            final rev = (row['total_revenue'] as num).toDouble();
                            final cogs = (row['total_cogs'] as num).toDouble();
                            final gross = rev - cogs;

                            return ListTile(
                              title: Row(
                                children: [
                                  Text(
                                    Formatters.displayDate(saleDate),
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  if (relTag != Formatters.displayDate(saleDate)) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: (isDark ? AppColors.highlightYellow : AppColors.primary).withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        relTag,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: isDark ? AppColors.highlightYellow : AppColors.primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                              subtitle: Text(
                                '${Formatters.currency(rev)} • COGS: ${Formatters.currency(cogs)} • Gross: ${Formatters.currency(gross)}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: canEdit
                                  ? OutlinedButton.icon(
                                      icon: const Icon(Icons.edit, size: 14),
                                      label: const Text('Edit', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                                        backgroundColor: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                                        side: BorderSide(
                                          color: isDark
                                              ? AppColors.highlightYellow.withValues(alpha: 0.7)
                                              : AppColors.primary.withValues(alpha: 0.5),
                                        ),
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                      ),
                                      onPressed: () {
                                        Navigator.pop(ctx);
                                        final parsed = DateTime.tryParse(saleDate);
                                        if (parsed != null) {
                                          setState(() => _selectedDate = parsed);
                                          _loadProducts(loadSavedForDate: true);
                                        }
                                      },
                                    )
                                  : Text(
                                      isCancelled ? 'Cancelled' : 'Locked',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                                      ),
                                    ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
