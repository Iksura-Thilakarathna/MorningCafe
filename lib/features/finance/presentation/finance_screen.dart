import 'package:flutter/material.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/export_service.dart';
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
  Map<String, dynamic>? _reportData;

  String _activeFilter = 'This Week';
  late DateTime _startDate;
  late DateTime _endDate;
  bool _isFinalized = false;
  bool _isLoading = true;
  int _loadSequence = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _setRangeForFilter('This Week');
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

  void _setRangeForFilter(String filter) {
    _activeFilter = filter;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final thisMonday = today.subtract(Duration(days: today.weekday - 1));

    switch (filter) {
      case 'Today':
        _startDate = today;
        _endDate = today;
        break;
      case 'Last Week':
        // Monday to Sunday of the previous week
        _startDate = thisMonday.subtract(const Duration(days: 7));
        _endDate = thisMonday.subtract(const Duration(days: 1));
        break;
      case 'This Week':
      default:
        // Monday to Sunday of the current week
        _startDate = thisMonday;
        _endDate = thisMonday.add(const Duration(days: 6));
        break;
    }
  }

  Future<void> _loadData({bool showLoader = true}) async {
    final seq = ++_loadSequence;
    if (showLoader || _reportData == null) {
      setState(() => _isLoading = true);
    }
    final sDate = Formatters.date(_startDate);
    final eDate = Formatters.date(_endDate);

    final results = await Future.wait([
      _incomeExpenseService.getIncomeList(startDate: sDate, endDate: eDate),
      _incomeExpenseService.getExpensesList(startDate: sDate, endDate: eDate),
      _financeService.calculate(sDate, eDate),
      _financeService.getFinalizedPeriod(sDate, eDate),
    ]);

    if (mounted && seq == _loadSequence) {
      setState(() {
        _incomeList = results[0] as List<Map<String, dynamic>>;
        _expenseList = results[1] as List<Map<String, dynamic>>;
        _reportData = results[2] as Map<String, dynamic>;
        _isFinalized = results[3] != null;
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

  void _showFinalizeDialog() {
    final notesCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return AlertDialog(
          title: const Text('Finalize Reporting Period'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Period: ${Formatters.displayDate(Formatters.date(_startDate))} to ${Formatters.displayDate(Formatters.date(_endDate))}',
                style: TextStyle(fontWeight: FontWeight.bold, color: isDark ? AppColors.textDark : AppColors.darkText),
              ),
              const SizedBox(height: 8),
              Text(
                'Finalizing archives this financial statement in the audit ledger.',
                style: TextStyle(fontSize: 12, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(labelText: 'Notes (Optional)'),
              ),
            ],
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx),
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
              ),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
              ),
              child: const Text('Lock & Finalize', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () async {
                await _financeService.finalizeReport(
                  Formatters.date(_startDate),
                  Formatters.date(_endDate),
                  notesCtrl.text.trim(),
                );
                FeedbackService.instance.actionSuccess();
                if (ctx.mounted) Navigator.pop(ctx);
                _loadData();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Period finalized and archived!'), backgroundColor: AppColors.success),
                  );
                }
              },
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? AppColors.highlightYellow : AppColors.primary;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Finance & Statements'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _loadData,
          ),
          IconButton(
            icon: const Icon(Icons.share_outlined),
            tooltip: 'Export CSV',
            onPressed: _reportData == null
                ? null
                : () async {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Generating CSV export...')));
                    await ExportService.exportCsv(_reportData!);
                    FeedbackService.instance.actionSuccess();
                  },
          ),
          IconButton(
            icon: const Icon(Icons.picture_as_pdf_outlined),
            tooltip: 'Export PDF Statement',
            onPressed: _reportData == null
                ? null
                : () async {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Generating PDF statement...')));
                    await ExportService.exportPdf(_reportData!);
                    FeedbackService.instance.actionSuccess();
                  },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: accent,
          unselectedLabelColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
          indicatorColor: accent,
          labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
          tabs: const [
            Tab(text: 'Statement'),
            Tab(text: 'Cash Flow'),
            Tab(text: 'Income'),
            Tab(text: 'Expenses'),
          ],
        ),
      ),
      body: Column(
        children: [
          _buildTopControlsBar(isDark),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabController,
                    children: [
                      _buildStatementTab(),
                      _buildCashFlowTab(),
                      _buildIncomeTab(),
                      _buildExpensesTab(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopControlsBar(bool isDark) {
    final accent = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
    final positiveColor = isDark ? AppColors.highlightGreen : AppColors.success;
    final negativeColor = isDark ? AppColors.highlightRed : AppColors.danger;

    final startStr = Formatters.displayDate(Formatters.date(_startDate));
    final endStr = Formatters.displayDate(Formatters.date(_endDate));
    final rangeLabel = _activeFilter == 'Today'
        ? startStr
        : '$startStr - $endStr (${_activeFilter == 'Custom' ? 'Custom' : 'Mon to Sun'})';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1A110C) : AppColors.surfaceWarm,
        border: Border(
          bottom: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ...['Today', 'This Week', 'Last Week'].map((f) {
                  final selected = _activeFilter == f;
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
                          _setRangeForFilter(f);
                          _loadData(showLoader: false);
                        }
                      },
                    ),
                  );
                }),
                OutlinedButton.icon(
                  icon: Icon(Icons.calendar_today_outlined, size: 14, color: _activeFilter == 'Custom' ? accent : subColor),
                  label: Text(
                    'Custom Range',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: _activeFilter == 'Custom' ? FontWeight.bold : FontWeight.normal,
                      color: _activeFilter == 'Custom' ? accent : (isDark ? AppColors.textDark : AppColors.darkText),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: _activeFilter == 'Custom'
                        ? accent.withValues(alpha: 0.14)
                        : (isDark ? AppColors.cardDark : AppColors.cardLight),
                    side: BorderSide(
                      color: _activeFilter == 'Custom'
                          ? accent
                          : (isDark ? AppColors.borderDark : AppColors.borderLight),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                  onPressed: () async {
                    final range = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2025),
                      lastDate: DateTime.now().add(const Duration(days: 7)),
                      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
                    );
                    if (range != null) {
                      FeedbackService.instance.selectionClick();
                      setState(() {
                        _startDate = range.start;
                        _endDate = range.end;
                        _activeFilter = 'Custom';
                      });
                      _loadData(showLoader: false);
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  rangeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: subColor, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: Icon(Icons.add, size: 15, color: positiveColor),
                label: Text(
                  'Income',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: positiveColor),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: positiveColor.withValues(alpha: 0.12),
                  side: BorderSide(color: positiveColor.withValues(alpha: 0.5)),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  FeedbackService.instance.selectionClick();
                  _showAddOrEditIncomeModal();
                },
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                icon: Icon(Icons.remove, size: 15, color: negativeColor),
                label: Text(
                  'Expense',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: negativeColor),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: negativeColor.withValues(alpha: 0.12),
                  side: BorderSide(color: negativeColor.withValues(alpha: 0.5)),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  FeedbackService.instance.selectionClick();
                  _showAddOrEditExpenseModal();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatementTab() {
    if (_reportData == null) return const SizedBox.shrink();
    final d = _reportData!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
    final positiveColor = isDark ? AppColors.highlightGreen : AppColors.success;
    final negativeColor = isDark ? AppColors.highlightRed : AppColors.danger;
    final warnColor = isDark ? AppColors.highlightOrange : AppColors.warning;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;

    final netProfit = (d['net_profit'] as num).toDouble();
    final salesRevenue = (d['sales_revenue'] as num).toDouble();
    final cashSales = (d['cash_sales'] as num?)?.toDouble() ?? salesRevenue;
    final bankQrSales = (d['bank_qr_sales'] as num?)?.toDouble() ?? 0.0;
    final totalPurchases = (d['total_purchases'] as num?)?.toDouble() ?? 0.0;
    final additionalIncome = (d['additional_income'] as num).toDouble();
    final totalIncome = (d['total_business_income'] as num).toDouble();
    final ingredientCostsTotal = (d['cogs'] as num).toDouble();
    final grossProfit = (d['gross_profit'] as num).toDouble();
    final wastageCost = (d['wastage_cost'] as num).toDouble();
    final operatingExpenses = (d['operating_expenses'] as num).toDouble();
    final profitMargin = (d['profit_margin'] as num).toDouble();

    final ingredientCosts = (d['ingredient_cost_breakdown'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];
    final incomeItems = (d['income_breakdown'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];
    final expenseItems = (d['expense_breakdown'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];
    final wastageItems = (d['wastage_breakdown'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];
    final purchaseItems = (d['purchase_breakdown'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];
    final productsSold = (d['product_breakdown'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];
    final dailyRows = (d['daily_breakdown'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_isFinalized)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: positiveColor.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: positiveColor.withValues(alpha: 0.4)),
              ),
              child: Row(
                children: [
                  Icon(Icons.lock, size: 16, color: positiveColor),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'This reporting period is finalized and archived.',
                      style: TextStyle(color: positiveColor, fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),

          // Daily / Period Cash & Net Profit Snapshot
          Card(
            color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'Cash & Net Profit Snapshot',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 14.5,
                            color: isDark ? AppColors.highlightYellow : AppColors.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${Formatters.displayDate(Formatters.date(_startDate))} – ${Formatters.displayDate(Formatters.date(_endDate))}',
                        style: TextStyle(fontSize: 11, color: subColor),
                      ),
                    ],
                  ),
                  const Divider(height: 16),
                  _statementRow('Total Sales (Cash)', Formatters.currency(cashSales), valueColor: positiveColor),
                  _statementRow('Total Sales (Bank / QR Transfer)', Formatters.currency(bankQrSales), valueColor: accentColor),
                  _statementRow('Confirmed Stock Inflows (Purchases)', '- ${Formatters.currency(totalPurchases)}', valueColor: subColor),
                  _statementRow('Ingredient COGS Consumed', '- ${Formatters.currency(ingredientCostsTotal)}', valueColor: negativeColor),
                  _statementRow('End-of-Day Wastage Cost', '- ${Formatters.currency(wastageCost)}', valueColor: warnColor),
                  _statementRow('Extra Daily Expenses', '- ${Formatters.currency(operatingExpenses)}', valueColor: negativeColor),
                  const Divider(height: 14),
                  _statementRow(
                    'Estimated Net Profit',
                    Formatters.currency(netProfit),
                    isBold: true,
                    fontSize: 14.5,
                    valueColor: netProfit >= 0 ? positiveColor : negativeColor,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Main Clean Financial Statement
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Financial Statement',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  Text(
                    '${Formatters.displayDate(Formatters.date(_startDate))} to ${Formatters.displayDate(Formatters.date(_endDate))}',
                    style: TextStyle(fontSize: 11.5, color: subColor),
                  ),
                  const Divider(height: 20),

                  // 1. Income
                  _statementRow('Product Sales Revenue', Formatters.currency(salesRevenue)),
                  _statementRow(
                    'Additional Business Income',
                    '+ ${Formatters.currency(additionalIncome)}',
                    valueColor: positiveColor,
                  ),
                  if (incomeItems.isNotEmpty)
                    ...incomeItems.map((inc) {
                      final amt = (inc['amount'] as num).toDouble();
                      return _subDetailRow(
                        '${inc['description']} (${inc['category']} • ${Formatters.displayDate(inc['transaction_date'] as String)})',
                        '+ ${Formatters.currency(amt)}',
                        valueColor: positiveColor,
                      );
                    }),
                  const SizedBox(height: 2),
                  _statementRow('Total Business Income', Formatters.currency(totalIncome), isBold: true),
                  const Divider(height: 18),

                  // 2. Detailed Ingredient Costs Used in Sales
                  _statementRow(
                    'Ingredient Costs Used in Sales',
                    '- ${Formatters.currency(ingredientCostsTotal)}',
                    isBold: true,
                    valueColor: negativeColor,
                  ),
                  if (ingredientCosts.isEmpty)
                    _subDetailRow('No ingredients consumed from sales in this period', 'LKR 0.00')
                  else
                    ...ingredientCosts.map((ic) {
                      final name = ic['ingredient_name'] as String;
                      final qty = (ic['quantity_used'] as num).toDouble();
                      final unit = ic['unit'] as String? ?? '';
                      final cost = (ic['total_cost'] as num).toDouble();
                      return _subDetailRow(
                        '$name (${Formatters.quantity(qty, unit)})',
                        '- ${Formatters.currency(cost)}',
                        valueColor: negativeColor,
                      );
                    }),
                  const SizedBox(height: 4),
                  _statementRow('Gross Profit (Sales - Ingredient Costs)', Formatters.currency(grossProfit), isBold: true),
                  const Divider(height: 18),

                  // 3. Detailed Stock Wastage
                  _statementRow(
                    'Stock Wastage & Losses',
                    '- ${Formatters.currency(wastageCost)}',
                    isBold: true,
                    valueColor: warnColor,
                  ),
                  if (wastageItems.isNotEmpty)
                    ...wastageItems.map((w) {
                      final cost = (w['total_cost'] as num).toDouble();
                      final qty = (w['quantity'] as num).toDouble();
                      return _subDetailRow(
                        '${w['ingredient_name']} (${Formatters.quantity(qty, w['unit'] as String?)} • ${w['reason']} • ${Formatters.displayDate(w['wastage_date'] as String)})',
                        '- ${Formatters.currency(cost)}',
                        valueColor: warnColor,
                      );
                    }),
                  const SizedBox(height: 4),

                  // 4. Detailed Operating Expenses
                  _statementRow(
                    'Operating Expenses',
                    '- ${Formatters.currency(operatingExpenses)}',
                    isBold: true,
                    valueColor: negativeColor,
                  ),
                  if (expenseItems.isEmpty)
                    _subDetailRow('No operating expenses recorded in this period', 'LKR 0.00')
                  else
                    ...expenseItems.map((ex) {
                      final amt = (ex['amount'] as num).toDouble();
                      final status = (ex['payment_status'] as String? ?? 'paid').toUpperCase();
                      return _subDetailRow(
                        '${ex['description']} (${ex['category']} • ${Formatters.displayDate(ex['expense_date'] as String)} • $status)',
                        '- ${Formatters.currency(amt)}',
                        valueColor: negativeColor,
                      );
                    }),

                  const Divider(height: 22, thickness: 1.5),
                  _statementRow(
                    'OPERATIONAL NET PROFIT',
                    Formatters.currency(netProfit),
                    isBold: true,
                    fontSize: 15.5,
                    valueColor: netProfit >= 0 ? positiveColor : negativeColor,
                  ),
                  const SizedBox(height: 4),
                  _statementRow(
                    'Profit Margin (% of Total Income)',
                    '${profitMargin.toStringAsFixed(2)}%',
                    valueColor: subColor,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Inventory Asset Reconciliation & Stock Purchases
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Stock Purchases & Inventory Valuation',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14.5,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Stock bought is tracked as inventory value and deducted as ingredients are sold or wasted.',
                    style: TextStyle(fontSize: 11, color: subColor),
                  ),
                  const Divider(height: 16),
                  _statementRow('Opening Stock Valuation', Formatters.currency(d['opening_inventory_value'])),
                  _statementRow(
                    'Stock Purchases in Period',
                    '+ ${Formatters.currency(d['total_purchases'])}',
                    valueColor: accentColor,
                  ),
                  if (purchaseItems.isNotEmpty)
                    ...purchaseItems.map((pi) {
                      final qty = (pi['stock_quantity'] as num).toDouble();
                      final cost = (pi['total_cost'] as num).toDouble();
                      return _subDetailRow(
                        '${pi['ingredient_name']} (${Formatters.quantity(qty, pi['unit'] as String?)})',
                        '+ ${Formatters.currency(cost)}',
                        valueColor: accentColor,
                      );
                    }),
                  _statementRow(
                    'Ingredient Costs Used in Sales',
                    '- ${Formatters.currency(ingredientCostsTotal)}',
                    valueColor: negativeColor,
                  ),
                  _statementRow(
                    'Stock Wastage in Period',
                    '- ${Formatters.currency(wastageCost)}',
                    valueColor: warnColor,
                  ),
                  const Divider(height: 16),
                  _statementRow(
                    'Closing Stock Valuation',
                    Formatters.currency(d['closing_inventory_value']),
                    isBold: true,
                    valueColor: accentColor,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Product Sales Breakdown
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Product Sales Breakdown',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14.5,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  const Divider(height: 16),
                  if (productsSold.isEmpty)
                    Text('No product sales recorded in this period.', style: TextStyle(fontSize: 12, color: subColor))
                  else
                    ...productsSold.map((p) {
                      final sold = (p['units_sold'] as num).toInt();
                      final rev = (p['revenue'] as num).toDouble();
                      return _statementRow('${p['name']} ($sold sold)', Formatters.currency(rev), valueColor: accentColor);
                    }),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Daily Breakdown Table
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Daily Breakdown',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14.5,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  const Divider(height: 16),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: DataTable(
                      columnSpacing: 16,
                      headingRowHeight: 36,
                      dataRowMinHeight: 36,
                      dataRowMaxHeight: 40,
                      columns: const [
                        DataColumn(label: Text('Date')),
                        DataColumn(label: Text('Sales')),
                        DataColumn(label: Text('Ing. Cost')),
                        DataColumn(label: Text('Wastage')),
                        DataColumn(label: Text('Expenses')),
                        DataColumn(label: Text('Net Profit')),
                      ],
                      rows: dailyRows.map((row) {
                        final net = (row['net_profit'] as num).toDouble();
                        return DataRow(cells: [
                          DataCell(Text('${row['day_name']} ${row['date'].toString().substring(5)}')),
                          DataCell(Text(Formatters.currency(row['sales_revenue']))),
                          DataCell(Text(Formatters.currency(row['cogs']))),
                          DataCell(Text(Formatters.currency(row['wastage_cost']))),
                          DataCell(Text(Formatters.currency(row['operating_expenses']))),
                          DataCell(Text(
                            Formatters.currency(net),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: net >= 0 ? positiveColor : negativeColor,
                            ),
                          )),
                        ]);
                      }).toList(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          if (!_isFinalized)
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.lock_outline),
                label: const Text('Finalize This Reporting Period', style: TextStyle(fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: accentColor,
                  foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
                ),
                onPressed: _showFinalizeDialog,
              ),
            ),
          const SizedBox(height: 28),
        ],
      ),
    );
  }

  Widget _statementRow(
    String label,
    String value, {
    bool isBold = false,
    double fontSize = 13,
    Color? valueColor,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
                color: isBold
                    ? (isDark ? AppColors.textDark : AppColors.darkText)
                    : (isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
              color: valueColor ?? (isDark ? AppColors.textDark : AppColors.darkText),
            ),
          ),
        ],
      ),
    );
  }

  Widget _subDetailRow(String label, String value, {Color? valueColor}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? const Color(0xFFA89685) : AppColors.secondaryText;
    return Padding(
      padding: const EdgeInsets.only(left: 10, top: 2, bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              '• $label',
              style: TextStyle(fontSize: 11.5, color: muted),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: valueColor ?? muted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCashFlowTab() {
    if (_reportData == null) return const SizedBox.shrink();
    final d = _reportData!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final salesIn = (d['sales_revenue'] as num).toDouble();
    final addlIncIn = (d['received_additional_income'] as num).toDouble();
    final inflows = (d['cash_inflows'] as num).toDouble();
    final purOut = (d['paid_purchases'] as num).toDouble();
    final expOut = (d['paid_operating_expenses'] as num).toDouble();
    final outflows = (d['cash_outflows'] as num).toDouble();
    final netCash = (d['net_cash_flow'] as num).toDouble();
    final netProfit = (d['net_profit'] as num).toDouble();

    final purchaseItems = (d['purchase_breakdown'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];
    final expenseItems = (d['expense_breakdown'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];

    final positiveColor = isDark ? AppColors.highlightGreen : AppColors.success;
    final negativeColor = isDark ? AppColors.highlightRed : AppColors.danger;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$_activeFilter Cash Flow Position',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _statementRow('Daily Sales Revenue:', Formatters.currency(salesIn), valueColor: positiveColor),
                  _statementRow('Additional Income (Received):', Formatters.currency(addlIncIn), valueColor: positiveColor),
                  _statementRow('Total Cash Inflows:', Formatters.currency(inflows), isBold: true, valueColor: positiveColor),
                  const Divider(height: 18),
                  _statementRow('Paid Stock Purchases:', '- ${Formatters.currency(purOut)}', valueColor: negativeColor),
                  if (purchaseItems.isNotEmpty)
                    ...purchaseItems.map((pi) {
                      final qty = (pi['stock_quantity'] as num).toDouble();
                      final cost = (pi['total_cost'] as num).toDouble();
                      return _subDetailRow(
                        '${pi['ingredient_name']} (${Formatters.quantity(qty, pi['unit'] as String?)})',
                        '- ${Formatters.currency(cost)}',
                        valueColor: negativeColor,
                      );
                    }),
                  _statementRow('Paid Operating Expenses:', '- ${Formatters.currency(expOut)}', valueColor: negativeColor),
                  if (expenseItems.where((e) => e['payment_status'] == 'paid').isNotEmpty)
                    ...expenseItems.where((e) => e['payment_status'] == 'paid').map((ex) {
                      final amt = (ex['amount'] as num).toDouble();
                      return _subDetailRow(
                        '${ex['description']} (${ex['category']})',
                        '- ${Formatters.currency(amt)}',
                        valueColor: negativeColor,
                      );
                    }),
                  const SizedBox(height: 4),
                  _statementRow('Total Cash Outflows:', '- ${Formatters.currency(outflows)}', isBold: true, valueColor: negativeColor),
                  const Divider(height: 20),
                  _statementRow(
                    'NET CASH FLOW:',
                    Formatters.currency(netCash),
                    isBold: true,
                    fontSize: 16.5,
                    valueColor: netCash >= 0 ? positiveColor : negativeColor,
                  ),
                  if (netCash < 0 && purOut > 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Note: Negative cash flow happens when upfront stock purchases paid in this period exceed cash collected so far; unsold stock remains counted in Closing Stock Valuation.',
                      style: TextStyle(fontSize: 11, color: subColor),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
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
                    'Operational Net Profit (${Formatters.currency(netProfit)}) represents value generated from sales + income minus consumed ingredients, wastage, and expenses.\nNet Cash Flow (${Formatters.currency(netCash)}) tracks real cash collected minus stock purchases & bills paid.',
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

  Widget _buildIncomeTab() {
    if (_incomeList.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No additional income recorded in this period. Tap + Income above to add.',
            textAlign: TextAlign.center,
          ),
        ),
      );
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
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No operating expenses recorded in this period. Tap - Expense above to add.',
            textAlign: TextAlign.center,
          ),
        ),
      );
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
