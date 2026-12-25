import 'package:flutter/material.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../income_expense/data/income_expense_service.dart';
import '../data/finance_service.dart';

class FinanceScreen extends StatefulWidget {
  final bool isActive;

  const FinanceScreen({super.key, this.isActive = true});

  @override
  State<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends State<FinanceScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final IncomeExpenseService _incomeExpenseService = IncomeExpenseService();
  final FinanceService _financeService = FinanceService();

  List<Map<String, dynamic>> _incomeList = [];
  List<Map<String, dynamic>> _expenseList = [];
  Map<String, dynamic>? _cashFlowData;
  String _cashFlowFilter = 'This Week';
  bool _isLoading = true;
  int _loadSequence = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant FinanceScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      _loadData(showLoader: false);
    }
  }

  (String, String) _getDateRangeForFilter() {
    final now = DateTime.now();
    final today = Formatters.date(now);
    switch (_cashFlowFilter) {
      case 'Today':
        return (today, today);
      case 'Last 7 Days':
        return (Formatters.date(now.subtract(const Duration(days: 6))), today);
      case 'This Week':
      default:
        final startOfWeek = now.subtract(Duration(days: now.weekday - 1));
        return (Formatters.date(startOfWeek), today);
    }
  }

  Future<void> _loadData({bool showLoader = true}) async {
    final seq = ++_loadSequence;
    if (showLoader || _cashFlowData == null) {
      setState(() => _isLoading = true);
    }
    final (sDate, eDate) = _getDateRangeForFilter();

    final results = await Future.wait([
      _incomeExpenseService.getIncomeList(),
      _incomeExpenseService.getExpensesList(),
      _financeService.calculate(sDate, eDate),
    ]);

    if (mounted && seq == _loadSequence) {
      setState(() {
        _incomeList = results[0] as List<Map<String, dynamic>>;
        _expenseList = results[1] as List<Map<String, dynamic>>;
        _cashFlowData = results[2] as Map<String, dynamic>;
        _isLoading = false;
      });
    }
  }

  void _showAddOrEditIncomeModal([Map<String, dynamic>? existing]) {
    final isEdit = existing != null;
    final descCtrl = TextEditingController(text: existing?['description'] as String? ?? '');
    final amtCtrl = TextEditingController(
      text: existing != null ? (existing['amount'] as num).toString() : '',
    );
    final notesCtrl = TextEditingController(text: existing?['notes'] as String? ?? '');

    final categories = List<String>.from(AppConstants.incomeCategories);
    String category = existing?['category'] as String? ?? categories.first;
    if (!categories.contains(category)) {
      categories.insert(0, category);
    }
    String status = existing?['payment_status'] as String? ?? 'received';
    DateTime txDate = existing != null
        ? (DateTime.tryParse(existing['transaction_date'] as String? ?? '') ?? DateTime.now())
        : DateTime.now();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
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
                    Text(
                      isEdit ? 'Edit Additional Income' : 'Add Additional Income',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 14),
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: txDate,
                          firstDate: DateTime(2025),
                          lastDate: DateTime.now().add(const Duration(days: 1)),
                        );
                        if (picked != null) setModalState(() => txDate = picked);
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(labelText: 'Date'),
                        child: Text(
                          Formatters.displayDate(Formatters.date(txDate)),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: category,
                      decoration: const InputDecoration(labelText: 'Income Category'),
                      items: categories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                      onChanged: (v) => setModalState(() => category = v!),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      decoration: const InputDecoration(labelText: 'Description', hintText: 'e.g. Catering 20 snack boxes'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: amtCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Amount (LKR)', prefixText: 'LKR '),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: status,
                      decoration: const InputDecoration(labelText: 'Payment Status'),
                      items: const [
                        DropdownMenuItem(value: 'received', child: Text('Received (Cash Collected)')),
                        DropdownMenuItem(value: 'pending', child: Text('Pending (Receivable)')),
                      ],
                      onChanged: (v) => setModalState(() => status = v!),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(labelText: 'Notes (Optional)'),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.success, foregroundColor: Colors.white),
                        child: Text(isEdit ? 'Update Income' : 'Save Income', style: const TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          final amt = Formatters.parseDouble(amtCtrl.text);
                          final desc = descCtrl.text.trim();
                          if (amt <= 0 || desc.isEmpty) {
                            FeedbackService.instance.errorAlert();
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(content: Text('Please enter a valid description and positive amount.')),
                            );
                            return;
                          }
                          if (isEdit) {
                            await _incomeExpenseService.updateIncome(
                              id: existing['id'] as int,
                              transactionDate: Formatters.date(txDate),
                              category: category,
                              description: desc,
                              amount: amt,
                              paymentStatus: status,
                              notes: notesCtrl.text.trim(),
                            );
                          } else {
                            await _incomeExpenseService.recordAdditionalIncome(
                              transactionDate: Formatters.date(txDate),
                              category: category,
                              description: desc,
                              amount: amt,
                              paymentStatus: status,
                              notes: notesCtrl.text.trim(),
                            );
                          }
                          FeedbackService.instance.actionSuccess();
                          if (ctx.mounted) Navigator.pop(ctx);
                          _loadData();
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

  void _showAddOrEditExpenseModal([Map<String, dynamic>? existing]) {
    final isEdit = existing != null;
    final descCtrl = TextEditingController(text: existing?['description'] as String? ?? '');
    final amtCtrl = TextEditingController(
      text: existing != null ? (existing['amount'] as num).toString() : '',
    );
    final notesCtrl = TextEditingController(text: existing?['notes'] as String? ?? '');

    final categories = List<String>.from(AppConstants.expenseCategories);
    String category = existing?['category'] as String? ?? categories.first;
    if (!categories.contains(category)) {
      categories.insert(0, category);
    }
    String status = existing?['payment_status'] as String? ?? 'paid';
    DateTime expDate = existing != null
        ? (DateTime.tryParse(existing['expense_date'] as String? ?? '') ?? DateTime.now())
        : DateTime.now();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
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
                    Text(
                      isEdit ? 'Edit Operating Expense' : 'Add Operating Expense',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    const SizedBox(height: 14),
                    InkWell(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: expDate,
                          firstDate: DateTime(2025),
                          lastDate: DateTime.now().add(const Duration(days: 1)),
                        );
                        if (picked != null) setModalState(() => expDate = picked);
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(labelText: 'Date'),
                        child: Text(
                          Formatters.displayDate(Formatters.date(expDate)),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: category,
                      decoration: const InputDecoration(labelText: 'Expense Category'),
                      items: categories.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                      onChanged: (v) => setModalState(() => category = v!),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      decoration: const InputDecoration(labelText: 'Description', hintText: 'e.g. Litro Gas Cylinder refill'),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: amtCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'Amount (LKR)', prefixText: 'LKR '),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: status,
                      decoration: const InputDecoration(labelText: 'Payment Status'),
                      items: const [
                        DropdownMenuItem(value: 'paid', child: Text('Paid (Cash Outflow)')),
                        DropdownMenuItem(value: 'pending', child: Text('Pending (Payable)')),
                      ],
                      onChanged: (v) => setModalState(() => status = v!),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(labelText: 'Notes (Optional)'),
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger, foregroundColor: Colors.white),
                        child: Text(isEdit ? 'Update Expense' : 'Save Expense', style: const TextStyle(fontWeight: FontWeight.bold)),
                        onPressed: () async {
                          final amt = Formatters.parseDouble(amtCtrl.text);
                          final desc = descCtrl.text.trim();
                          if (amt <= 0 || desc.isEmpty) {
                            FeedbackService.instance.errorAlert();
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(content: Text('Please enter a valid description and positive amount.')),
                            );
                            return;
                          }
                          if (isEdit) {
                            await _incomeExpenseService.updateExpense(
                              id: existing['id'] as int,
                              expenseDate: Formatters.date(expDate),
                              category: category,
                              description: desc,
                              amount: amt,
                              paymentStatus: status,
                              notes: notesCtrl.text.trim(),
                            );
                          } else {
                            await _incomeExpenseService.recordAdditionalExpense(
                              expenseDate: Formatters.date(expDate),
                              category: category,
                              description: desc,
                              amount: amt,
                              paymentStatus: status,
                              notes: notesCtrl.text.trim(),
                            );
                          }
                          FeedbackService.instance.actionSuccess();
                          if (ctx.mounted) Navigator.pop(ctx);
                          _loadData();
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

  Future<void> _confirmDelete({
    required bool isIncome,
    required Map<String, dynamic> item,
  }) async {
    final label = item['description'] as String? ?? (isIncome ? 'Income' : 'Expense');
    final amt = Formatters.currency((item['amount'] as num).toDouble());
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) {
        final isDark = Theme.of(dlgCtx).brightness == Brightness.dark;
        return AlertDialog(
          title: Text(isIncome ? 'Delete Additional Income?' : 'Delete Operating Expense?'),
          content: Text('Remove "$label" ($amt) from your records? All totals and cash flow will recalculate immediately.'),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(dlgCtx, false),
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
              ),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? AppColors.highlightRed : AppColors.danger,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(dlgCtx, true),
              child: const Text('Delete', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    final id = item['id'] as int;
    if (isIncome) {
      await _incomeExpenseService.deleteIncome(id);
    } else {
      await _incomeExpenseService.deleteExpense(id);
    }
    FeedbackService.instance.actionSuccess();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${isIncome ? 'Income' : 'Expense'} deleted and totals updated.'),
          backgroundColor: AppColors.success,
        ),
      );
      _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Finance & Operations'),
        bottom: TabBar(
          controller: _tabController,
          labelColor: isDark ? AppColors.highlightYellow : AppColors.primary,
          indicatorColor: isDark ? AppColors.highlightYellow : AppColors.primary,
          tabs: const [
            Tab(text: 'Cash Flow'),
            Tab(text: 'Income'),
            Tab(text: 'Expenses'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildCashFlowTab(),
                _buildIncomeTab(),
                _buildExpensesTab(),
              ],
            ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
        onPressed: () {
          if (_tabController.index == 1) {
            _showAddOrEditIncomeModal();
          } else {
            _showAddOrEditExpenseModal();
          }
        },
        child: Icon(Icons.add, color: isDark ? const Color(0xFF160E0A) : Colors.white),
      ),
    );
  }

  Widget _buildCashFlowTab() {
    if (_cashFlowData == null) return const SizedBox.shrink();
    final d = _cashFlowData!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final salesIn = (d['sales_revenue'] as num).toDouble();
    final addlIncIn = (d['received_additional_income'] as num).toDouble();
    final inflows = (d['cash_inflows'] as num).toDouble();
    final purOut = (d['paid_purchases'] as num).toDouble();
    final expOut = (d['paid_operating_expenses'] as num).toDouble();
    final outflows = (d['cash_outflows'] as num).toDouble();
    final netCash = (d['net_cash_flow'] as num).toDouble();
    final netProfit = (d['net_profit'] as num).toDouble();

    final positiveColor = isDark ? AppColors.highlightGreen : AppColors.success;
    final negativeColor = isDark ? AppColors.highlightRed : AppColors.danger;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['Today', 'This Week', 'Last 7 Days'].map((f) {
                final selected = _cashFlowFilter == f;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(
                      f,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                        color: selected
                            ? (isDark ? const Color(0xFF160E0A) : AppColors.darkText)
                            : (isDark ? AppColors.textDark : subColor),
                      ),
                    ),
                    selected: selected,
                    selectedColor: isDark ? AppColors.highlightYellow : AppColors.accentGold.withValues(alpha: 0.22),
                    backgroundColor: isDark ? AppColors.cardDark : AppColors.cardLight,
                    side: BorderSide(
                      color: selected
                          ? (isDark ? AppColors.highlightYellow : AppColors.accentGold)
                          : (isDark ? AppColors.borderDark : AppColors.borderLight),
                    ),
                    onSelected: (val) {
                      if (val) {
                        FeedbackService.instance.selectionClick();
                        setState(() => _cashFlowFilter = f);
                        _loadData(showLoader: false);
                      }
                    },
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$_cashFlowFilter Cash Flow Position',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _cashLine('Daily Sales Revenue:', Formatters.currency(salesIn), positiveColor, subColor),
                  const SizedBox(height: 4),
                  _cashLine('Additional Income (Received):', Formatters.currency(addlIncIn), positiveColor, subColor),
                  const SizedBox(height: 6),
                  _cashLine('Total Cash Inflows:', Formatters.currency(inflows), positiveColor, subColor, boldLabel: true),
                  const Divider(height: 18),
                  _cashLine('Paid Stock Purchases:', '- ${Formatters.currency(purOut)}', negativeColor, subColor),
                  const SizedBox(height: 4),
                  _cashLine('Paid Operating Expenses:', '- ${Formatters.currency(expOut)}', negativeColor, subColor),
                  const SizedBox(height: 6),
                  _cashLine('Total Cash Outflows:', '- ${Formatters.currency(outflows)}', negativeColor, subColor, boldLabel: true),
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'NET CASH FLOW:',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: isDark ? AppColors.textDark : AppColors.darkText,
                        ),
                      ),
                      Text(
                        Formatters.currency(netCash),
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: netCash >= 0 ? positiveColor : negativeColor,
                        ),
                      ),
                    ],
                  ),
                  if (netCash < 0 && purOut > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Note: Negative cash flow happens when upfront stock purchases paid in this period exceed cash collected so far; unsold stock remains counted in Closing Stock Value.',
                      style: TextStyle(fontSize: 11, color: subColor),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          Card(
            color: isDark ? AppColors.darkInfoBackground : AppColors.infoBackground,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Cash Flow vs Net Profit',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: isDark ? AppColors.highlightYellow : AppColors.primaryDark,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Operational Net Profit (${Formatters.currency(netProfit)}) represents business value generated from sales + income minus consumed ingredients, wastage, and expenses.\nNet Cash Flow (${Formatters.currency(netCash)}) tracks real cash collected minus stock purchases & bills paid.',
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? AppColors.textDark : AppColors.primaryDark,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cashLine(String label, String value, Color valColor, Color labelColor, {bool boldLabel = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: boldLabel ? FontWeight.bold : FontWeight.normal,
            color: labelColor,
          ),
        ),
        Text(
          value,
          style: TextStyle(fontWeight: FontWeight.bold, color: valColor),
        ),
      ],
    );
  }

  Widget _buildIncomeTab() {
    if (_incomeList.isEmpty) {
      return const Center(child: Text('No additional income recorded. Tap + to add.'));
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _incomeList.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final item = _incomeList[idx];
        final amt = (item['amount'] as num).toDouble();
        final status = item['payment_status'] as String;
        return Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item['description'],
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: isDark ? AppColors.textDark : AppColors.darkText,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${item['category']} • ${item['transaction_date']} • $status',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      Formatters.currency(amt),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.highlightGreen : AppColors.success,
                        fontSize: 14,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(Icons.edit_outlined, size: 18, color: isDark ? AppColors.highlightYellow : AppColors.primary),
                          tooltip: 'Edit',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _showAddOrEditIncomeModal(item),
                        ),
                        IconButton(
                          icon: Icon(Icons.delete_outline, size: 18, color: isDark ? AppColors.highlightRed : AppColors.danger),
                          tooltip: 'Delete',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _confirmDelete(isIncome: true, item: item),
                        ),
                      ],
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

  Widget _buildExpensesTab() {
    if (_expenseList.isEmpty) {
      return const Center(child: Text('No operating expenses recorded. Tap + to add.'));
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _expenseList.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final item = _expenseList[idx];
        final amt = (item['amount'] as num).toDouble();
        final status = item['payment_status'] as String;
        return Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item['description'],
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                          color: isDark ? AppColors.textDark : AppColors.darkText,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${item['category']} • ${item['expense_date']} • $status',
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                        ),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '- ${Formatters.currency(amt)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: isDark ? AppColors.highlightRed : AppColors.danger,
                        fontSize: 14,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(Icons.edit_outlined, size: 18, color: isDark ? AppColors.highlightYellow : AppColors.primary),
                          tooltip: 'Edit',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _showAddOrEditExpenseModal(item),
                        ),
                        IconButton(
                          icon: Icon(Icons.delete_outline, size: 18, color: isDark ? AppColors.highlightRed : AppColors.danger),
                          tooltip: 'Delete',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _confirmDelete(isIncome: false, item: item),
                        ),
                      ],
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
}
