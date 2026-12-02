import 'package:flutter/material.dart';
import '../../../core/services/export_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../finance/data/finance_service.dart';

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final FinanceService _financeService = FinanceService();

  late DateTime _startDate;
  late DateTime _endDate;
  String _activeFilter = 'This Week';
  Map<String, dynamic>? _data;
  bool _isLoading = true;
  bool _isFinalized = false;

  @override
  void initState() {
    super.initState();
    _applyFilter('This Week');
  }

  void _applyFilter(String filter) {
    _activeFilter = filter;
    final now = DateTime.now();

    switch (filter) {
      case 'Today':
        _startDate = now;
        _endDate = now;
        break;
      case 'Yesterday':
        final y = now.subtract(const Duration(days: 1));
        _startDate = y;
        _endDate = y;
        break;
      case 'Last 7 Days':
        _startDate = now.subtract(const Duration(days: 6));
        _endDate = now;
        break;
      case 'This Week':
        _startDate = now.subtract(Duration(days: now.weekday - 1));
        _endDate = now;
        break;
      case 'Previous Week':
        final lastMon = now.subtract(Duration(days: now.weekday + 6));
        _startDate = lastMon;
        _endDate = lastMon.add(const Duration(days: 6));
        break;
    }

    _loadReport();
  }

  Future<void> _loadReport() async {
    setState(() => _isLoading = true);
    final sStr = Formatters.date(_startDate);
    final eStr = Formatters.date(_endDate);
    final report = await _financeService.calculate(sStr, eStr);
    final fin = await _financeService.getFinalizedPeriod(sStr, eStr);

    if (mounted) {
      setState(() {
        _data = report;
        _isFinalized = fin != null;
        _isLoading = false;
      });
    }
  }

  void _showFinalizeDialog() {
    final notesCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          title: const Text('Finalize Reporting Period'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Period: ${Formatters.date(_startDate)} to ${Formatters.date(_endDate)}',
                style: TextStyle(fontWeight: FontWeight.bold, color: isDark ? AppColors.textDark : AppColors.darkText),
              ),
              const SizedBox(height: 8),
              Text(
                'Finalizing archives the current profit calculation in the permanent audit ledger. Any subsequent edits will be tracked as amendments.',
                style: TextStyle(fontSize: 12, color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(labelText: 'Finalization Notes (Optional)'),
              ),
            ],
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
              child: const Text('Lock & Finalize', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () async {
                await _financeService.finalizeReport(
                  Formatters.date(_startDate),
                  Formatters.date(_endDate),
                  notesCtrl.text.trim(),
                );
                Navigator.pop(ctx);
                _loadReport();
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Period finalized and archived!'), backgroundColor: AppColors.success),
                );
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Weekly Financial Statements'),
        actions: [
          IconButton(
            icon: const Icon(Icons.share),
            tooltip: 'Export CSV / Share',
            onPressed: _data == null
                ? null
                : () async {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Generating CSV export...')));
                    await ExportService.exportCsv(_data!);
                  },
          ),
          IconButton(
            icon: const Icon(Icons.picture_as_pdf),
            tooltip: 'Export PDF / Share',
            onPressed: _data == null
                ? null
                : () async {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Generating PDF statement...')));
                    await ExportService.exportPdf(_data!);
                  },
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
                  _buildDateFilterRow(),
                  const SizedBox(height: 14),
                  if (_isFinalized)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppColors.success.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: const [
                          Icon(Icons.lock, size: 16, color: AppColors.success),
                          SizedBox(width: 8),
                          Text('This reporting period is finalized and archived.', style: TextStyle(color: AppColors.success, fontSize: 12, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                  _buildStatementCard(),
                  const SizedBox(height: 16),
                  _buildInventoryReconciliationCard(),
                  const SizedBox(height: 16),
                  _buildProductBreakdownCard(),
                  const SizedBox(height: 16),
                  _buildDailyBreakdownCard(),
                  const SizedBox(height: 24),
                  if (!_isFinalized)
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.lock_outline),
                        label: const Text('Finalize This Reporting Period'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
                          foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
                          elevation: isDark ? 2 : 0,
                        ),
                        onPressed: _showFinalizeDialog,
                      ),
                    ),
                  const SizedBox(height: 30),
                ],
              ),
            ),
    );
  }

  Widget _buildDateFilterRow() {
    final filters = ['This Week', 'Last 7 Days', 'Previous Week', 'Today'];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ...filters.map((f) {
            final sel = _activeFilter == f;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(f, style: TextStyle(fontSize: 12, fontWeight: sel ? FontWeight.bold : FontWeight.normal)),
                selected: sel,
                selectedColor: (Theme.of(context).brightness == Brightness.dark ? AppColors.highlightYellow : AppColors.primary).withValues(alpha: 0.22),
                onSelected: (v) {
                  if (v) _applyFilter(f);
                },
              ),
            );
          }),
          OutlinedButton.icon(
            icon: const Icon(Icons.calendar_today, size: 14),
            label: const Text('Custom Range', style: TextStyle(fontSize: 12)),
            onPressed: () async {
              final range = await showDateRangePicker(
                context: context,
                firstDate: DateTime(2025),
                lastDate: DateTime.now().add(const Duration(days: 1)),
                initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
              );
              if (range != null) {
                setState(() {
                  _startDate = range.start;
                  _endDate = range.end;
                  _activeFilter = 'Custom';
                });
                _loadReport();
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStatementCard() {
    if (_data == null) return const SizedBox.shrink();
    final d = _data!;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final netProfit = (d['net_profit'] as num).toDouble();

    return Card(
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
              '${Formatters.date(_startDate)} to ${Formatters.date(_endDate)}',
              style: TextStyle(
                fontSize: 11,
                color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
              ),
            ),
            const Divider(height: 20),
            _buildRow('Sales Revenue', Formatters.currency(d['sales_revenue'])),
            _buildRow(
              'Additional Business Income',
              '+ ${Formatters.currency(d['additional_income'])}',
              color: isDark ? AppColors.highlightGreen : AppColors.success,
            ),
            _buildRow('Total Business Income', Formatters.currency(d['total_business_income']), isBold: true),
            const Divider(height: 16),
            _buildRow(
              'Cost of Products Sold (COGS - FIFO)',
              '- ${Formatters.currency(d['cogs'])}',
              color: isDark ? AppColors.highlightRed : AppColors.danger,
            ),
            _buildRow('Gross Profit', Formatters.currency(d['gross_profit']), isBold: true),
            const Divider(height: 16),
            _buildRow(
              'Stock Wastage Cost',
              '- ${Formatters.currency(d['wastage_cost'])}',
              color: isDark ? AppColors.highlightOrange : AppColors.warning,
            ),
            _buildRow(
              'Additional Operating Expenses',
              '- ${Formatters.currency(d['operating_expenses'])}',
              color: isDark ? AppColors.highlightRed : AppColors.danger,
            ),
            const Divider(height: 20, thickness: 1.5),
            _buildRow(
              'OPERATIONAL NET PROFIT',
              Formatters.currency(d['net_profit']),
              isBold: true,
              fontSize: 16,
              color: netProfit >= 0
                  ? (isDark ? AppColors.highlightGreen : AppColors.success)
                  : (isDark ? AppColors.highlightRed : AppColors.danger),
            ),
            const SizedBox(height: 4),
            _buildRow(
              'Profit Margin (% of Sales)',
              '${(d['profit_margin'] as num).toStringAsFixed(2)}%',
              color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInventoryReconciliationCard() {
    if (_data == null) return const SizedBox.shrink();
    final d = _data!;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Inventory Asset Reconciliation (Section 18.7 & 20)',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: isDark ? AppColors.textDark : AppColors.darkText,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Purchases are capitalized as inventory assets and deducted via COGS as consumed.',
              style: TextStyle(
                fontSize: 11,
                color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
              ),
            ),
            const Divider(height: 16),
            _buildRow('Opening Inventory Valuation', Formatters.currency(d['opening_inventory_value'])),
            _buildRow(
              'Total Ingredient Purchases in Period',
              '+ ${Formatters.currency(d['total_purchases'])}',
              color: isDark ? AppColors.highlightYellow : AppColors.info,
            ),
            _buildRow(
              'Cost of Ingredients Consumed (COGS)',
              '- ${Formatters.currency(d['cogs'])}',
              color: isDark ? AppColors.highlightRed : AppColors.danger,
            ),
            _buildRow(
              'Stock Wastage Cost in Period',
              '- ${Formatters.currency(d['wastage_cost'])}',
              color: isDark ? AppColors.highlightOrange : AppColors.warning,
            ),
            const Divider(height: 16),
            _buildRow(
              'Closing Inventory Valuation',
              Formatters.currency(d['closing_inventory_value']),
              isBold: true,
              color: isDark ? AppColors.highlightYellow : AppColors.primary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProductBreakdownCard() {
    if (_data == null) return const SizedBox.shrink();
    final prods = (_data!['product_breakdown'] as List<dynamic>?) ?? [];
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Product Sales Breakdown',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: isDark ? AppColors.textDark : AppColors.darkText,
              ),
            ),
            const Divider(height: 16),
            if (prods.isEmpty)
              Text(
                'No product sales recorded in this period.',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                ),
              )
            else
              ...prods.map((p) {
                final sold = (p['units_sold'] as num).toInt();
                final rev = (p['revenue'] as num).toDouble();
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${p['name']} ($sold units)',
                        style: TextStyle(
                          fontSize: 13,
                          color: isDark ? AppColors.textDark : AppColors.darkText,
                        ),
                      ),
                      Text(
                        Formatters.currency(rev),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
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

  Widget _buildDailyBreakdownCard() {
    if (_data == null) return const SizedBox.shrink();
    final daily = (_data!['daily_breakdown'] as List<dynamic>?) ?? [];
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Daily Breakdown Table',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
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
                  DataColumn(label: Text('Revenue')),
                  DataColumn(label: Text('COGS')),
                  DataColumn(label: Text('Wastage')),
                  DataColumn(label: Text('Expenses')),
                  DataColumn(label: Text('Net Profit')),
                ],
                rows: daily.map((d) {
                  final net = (d['net_profit'] as num).toDouble();
                  return DataRow(cells: [
                    DataCell(Text(d['date'].toString().substring(5))),
                    DataCell(Text(Formatters.currency(d['sales_revenue']))),
                    DataCell(Text(Formatters.currency(d['cogs']))),
                    DataCell(Text(Formatters.currency(d['wastage_cost']))),
                    DataCell(Text(Formatters.currency(d['operating_expenses']))),
                    DataCell(Text(
                      Formatters.currency(net),
                      style: TextStyle(fontWeight: FontWeight.bold, color: net >= 0 ? AppColors.success : AppColors.danger),
                    )),
                  ]);
                }).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRow(String label, String value, {bool isBold = false, double fontSize = 13, Color? color}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
              color: isBold
                  ? (isDark ? AppColors.textDark : AppColors.darkText)
                  : (isDark ? AppColors.secondaryTextDark : AppColors.secondaryText),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
              color: color ?? (isDark ? AppColors.textDark : AppColors.darkText),
            ),
          ),
        ],
      ),
    );
  }
}
