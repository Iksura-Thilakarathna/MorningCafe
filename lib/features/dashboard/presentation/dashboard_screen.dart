import 'dart:math';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../finance/data/finance_service.dart';
import '../../inventory/data/inventory_service.dart';
import '../../purchases/presentation/purchases_screen.dart';
import '../../sales/presentation/sales_screen.dart';

class DashboardScreen extends StatefulWidget {
  final Function(int) onNavigateTab;
  final bool isActive;

  const DashboardScreen({
    super.key,
    required this.onNavigateTab,
    this.isActive = true,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final FinanceService _financeService = FinanceService();
  final InventoryService _inventoryService = InventoryService();

  String _filter = 'This Week';
  late String _startDate;
  late String _endDate;
  bool _isLoading = true;
  int _loadSequence = 0;
  Map<String, dynamic>? _reportData;
  List<Map<String, dynamic>> _inventoryData = [];

  @override
  void initState() {
    super.initState();
    _applyFilter('This Week');
  }

  @override
  void didUpdateWidget(covariant DashboardScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isActive && widget.isActive) {
      _loadDashboardData(showLoader: false);
    }
  }

  void _applyFilter(String filter) {
    _filter = filter;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayStr = Formatters.date(today);
    final thisMonday = today.subtract(Duration(days: today.weekday - 1));

    switch (filter) {
      case 'Today':
        _startDate = todayStr;
        _endDate = todayStr;
        break;
      case 'Yesterday':
        final yest = today.subtract(const Duration(days: 1));
        _startDate = Formatters.date(yest);
        _endDate = Formatters.date(yest);
        break;
      case 'This Week':
        final thisSunday = thisMonday.add(const Duration(days: 6));
        _startDate = Formatters.date(thisMonday);
        _endDate = Formatters.date(thisSunday);
        break;
      case 'Last Week':
        final lastMonday = thisMonday.subtract(const Duration(days: 7));
        final lastSunday = thisMonday.subtract(const Duration(days: 1));
        _startDate = Formatters.date(lastMonday);
        _endDate = Formatters.date(lastSunday);
        break;
    }

    _loadDashboardData();
  }

  Future<void> _loadDashboardData({bool showLoader = true}) async {
    final seq = ++_loadSequence;
    if (showLoader || _reportData == null) {
      setState(() => _isLoading = true);
    }
    try {
      final results = await Future.wait([
        _financeService.calculate(_startDate, _endDate),
        _inventoryService.getInventoryDashboard(),
      ]);
      if (mounted && seq == _loadSequence) {
        setState(() {
          _reportData = results[0] as Map<String, dynamic>;
          _inventoryData = results[1] as List<Map<String, dynamic>>;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && seq == _loadSequence) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading dashboard: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 4,
                  ),
                ],
              ),
              padding: const EdgeInsets.all(2),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/images/logo.png',
                  width: 34,
                  height: 34,
                  fit: BoxFit.contain,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Morning Cafe',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 18,
                      color: Theme.of(context).brightness == Brightness.dark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  Text(
                    '${Formatters.displayDate(_startDate)} - ${Formatters.displayDate(_endDate)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).brightness == Brightness.dark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(
              Icons.refresh,
              color: Theme.of(context).brightness == Brightness.dark ? AppColors.highlightYellow : AppColors.primary,
            ),
            tooltip: 'Refresh',
            onPressed: _loadDashboardData,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadDashboardData,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildFilterBar(),
                    const SizedBox(height: 14),
                    _buildQuickActionButtons(),
                    const SizedBox(height: 16),
                    _buildSummaryCards(),
                    const SizedBox(height: 20),
                    _buildChartsSection(),
                    const SizedBox(height: 20),
                    _buildWarningsSection(),
                    const SizedBox(height: 30),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildFilterBar() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
    final filters = ['Today', 'Yesterday', 'This Week', 'Last Week'];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ...filters.map((f) {
            final isSelected = _filter == f;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(
                  f,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    color: isSelected
                        ? (isDark ? const Color(0xFF160E0A) : AppColors.darkText)
                        : (isDark ? AppColors.textDark : AppColors.secondaryText),
                  ),
                ),
                selected: isSelected,
                selectedColor: isDark ? AppColors.highlightYellow : AppColors.accentGold.withValues(alpha: 0.22),
                backgroundColor: isDark ? AppColors.cardDark : AppColors.cardLight,
                side: BorderSide(
                  color: isSelected
                      ? (isDark ? AppColors.highlightYellow : AppColors.accentGold)
                      : (isDark ? AppColors.borderDark : AppColors.borderLight),
                ),
                onSelected: (val) {
                  if (val) _applyFilter(f);
                },
              ),
            );
          }),
          OutlinedButton.icon(
            icon: Icon(
              Icons.calendar_today_outlined,
              size: 14,
              color: _filter == 'Custom' ? accent : subColor,
            ),
            label: Text(
              'Custom Range',
              style: TextStyle(
                fontSize: 12,
                fontWeight: _filter == 'Custom' ? FontWeight.bold : FontWeight.normal,
                color: _filter == 'Custom' ? accent : (isDark ? AppColors.textDark : AppColors.darkText),
              ),
            ),
            style: OutlinedButton.styleFrom(
              backgroundColor: _filter == 'Custom'
                  ? accent.withValues(alpha: 0.14)
                  : (isDark ? AppColors.cardDark : AppColors.cardLight),
              side: BorderSide(
                color: _filter == 'Custom'
                    ? accent
                    : (isDark ? AppColors.borderDark : AppColors.borderLight),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            onPressed: () async {
              final startDt = DateTime.tryParse(_startDate) ?? DateTime.now();
              final endDt = DateTime.tryParse(_endDate) ?? DateTime.now();
              final range = await showDateRangePicker(
                context: context,
                firstDate: DateTime(2025),
                lastDate: DateTime.now().add(const Duration(days: 7)),
                initialDateRange: DateTimeRange(start: startDt, end: endDt),
              );
              if (range != null && mounted) {
                setState(() {
                  _filter = 'Custom';
                  _startDate = Formatters.date(range.start);
                  _endDate = Formatters.date(range.end);
                });
                _loadDashboardData();
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionButtons() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        Expanded(
          child: ElevatedButton.icon(
            icon: Icon(
              Icons.point_of_sale,
              size: 18,
              color: isDark ? const Color(0xFF160E0A) : Colors.white,
            ),
            label: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('Record Sales'),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
              foregroundColor: isDark ? const Color(0xFF160E0A) : Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const SalesScreen()));
              _loadDashboardData();
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton.icon(
            icon: Icon(
              Icons.shopping_cart_outlined,
              size: 18,
              color: isDark ? AppColors.highlightYellow : AppColors.primary,
            ),
            label: const FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('New Purchase'),
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: isDark ? AppColors.highlightYellow : AppColors.primary,
              side: BorderSide(
                color: isDark ? AppColors.highlightYellow : AppColors.primary,
                width: 1.5,
              ),
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const PurchasesScreen()));
              _loadDashboardData();
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCards() {
    if (_reportData == null) return const SizedBox.shrink();
    final d = _reportData!;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final netProfit = (d['net_profit'] as num).toDouble();
    final salesRev = (d['sales_revenue'] as num).toDouble();
    final additionalIncome = (d['additional_income'] as num).toDouble();
    final grossProfit = (d['gross_profit'] as num).toDouble();
    final expenses = (d['operating_expenses'] as num).toDouble();
    final wastage = (d['wastage_cost'] as num).toDouble();
    final purchases = (d['total_purchases'] as num).toDouble();
    final closingStock = (d['closing_inventory_value'] as num).toDouble();
    final netCashFlow = (d['net_cash_flow'] as num).toDouble();
    final profitMargin = (d['profit_margin'] as num).toDouble();

    final profitColor = netProfit >= 0
        ? (isDark ? AppColors.highlightGreen : AppColors.success)
        : (isDark ? AppColors.highlightRed : AppColors.danger);

    final heroCardBg = isDark
        ? (netProfit >= 0 ? AppColors.darkSuccessBackground : AppColors.darkDangerBackground)
        : (netProfit >= 0 ? AppColors.successBackground : AppColors.dangerBackground);

    return Column(
      children: [
        // Highlight Card: OPERATIONAL NET PROFIT (Prominent)
        Card(
          color: heroCardBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: profitColor, width: 1.5),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'OPERATIONAL NET PROFIT',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isDark
                              ? (netProfit >= 0 ? const Color(0xFF86EFAC) : const Color(0xFFFCA5A5))
                              : AppColors.secondaryText,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: profitColor.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${profitMargin.toStringAsFixed(1)}% margin',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: profitColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  Formatters.currency(netProfit),
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: profitColor,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Sales Revenue + Additional Income - COGS - Wastage - Operating Expenses',
                  style: TextStyle(
                    fontSize: 10,
                    color: isDark
                        ? (netProfit >= 0 ? const Color(0xFFA7F3D0) : const Color(0xFFFECACA))
                        : AppColors.secondaryText,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),

        // Grid of 8 key indicators
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.7,
          children: [
            _buildMetricTile(
              'Total Sales Revenue',
              Formatters.currency(salesRev),
              isDark ? AppColors.highlightYellow : AppColors.primary,
              Icons.trending_up,
            ),
            _buildMetricTile(
              'Additional Income',
              Formatters.currency(additionalIncome),
              isDark ? AppColors.highlightGreen : AppColors.success,
              Icons.add_card_outlined,
            ),
            _buildMetricTile(
              'Gross Profit',
              Formatters.currency(grossProfit),
              isDark ? AppColors.highlightGreen : AppColors.success,
              Icons.bar_chart,
            ),
            _buildMetricTile(
              'Operating Expenses',
              '- ${Formatters.currency(expenses)}',
              isDark ? AppColors.highlightRed : AppColors.danger,
              Icons.money_off,
            ),
            _buildMetricTile(
              'Stock Wastage',
              '- ${Formatters.currency(wastage)}',
              isDark ? AppColors.highlightOrange : AppColors.warning,
              Icons.delete_outline,
            ),
            _buildMetricTile(
              'Purchases (Asset)',
              Formatters.currency(purchases),
              isDark ? AppColors.highlightYellow : AppColors.info,
              Icons.shopping_bag_outlined,
            ),
            _buildMetricTile(
              'Closing Stock Value',
              Formatters.currency(closingStock),
              isDark ? AppColors.highlightCream : AppColors.primaryDark,
              Icons.inventory_2_outlined,
            ),
            _buildMetricTile(
              'Net Cash Flow',
              Formatters.currency(netCashFlow),
              netCashFlow >= 0
                  ? (isDark ? AppColors.highlightGreen : AppColors.success)
                  : (isDark ? AppColors.highlightRed : AppColors.danger),
              Icons.account_balance_wallet_outlined,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMetricTile(String title, String value, Color color, IconData icon) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: color,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChartsSection() {
    if (_reportData == null) return const SizedBox.shrink();
    final daily = (_reportData!['daily_breakdown'] as List<dynamic>?) ?? [];
    if (daily.isEmpty) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Daily Revenue & Net Profit',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 14,
                color: isDark ? AppColors.textDark : AppColors.darkText,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Gold: Sales Revenue, Green: Net Profit',
              style: TextStyle(
                fontSize: 11,
                color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 180,
              child: BarChart(
                swapAnimationDuration: Duration.zero,
                BarChartData(
                  alignment: BarChartAlignment.spaceAround,
                  maxY: _getMaxY(daily),
                  barTouchData: BarTouchData(enabled: true),
                  titlesData: FlTitlesData(
                    show: true,
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        getTitlesWidget: (val, meta) {
                          final idx = val.toInt();
                          if (idx >= 0 && idx < daily.length) {
                            final dateStr = daily[idx]['date'] as String;
                            return Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                dateStr.substring(5),
                                style: TextStyle(
                                  fontSize: 9,
                                  color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                                ),
                              ),
                            );
                          }
                          return const SizedBox.shrink();
                        },
                      ),
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  barGroups: [
                    for (int i = 0; i < daily.length; i++)
                      BarChartGroupData(
                        x: i,
                        barRods: [
                          BarChartRodData(
                            toY: max(0.0, (daily[i]['sales_revenue'] as num).toDouble()),
                            color: isDark ? AppColors.highlightYellow : AppColors.accentGold,
                            width: 8,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          BarChartRodData(
                            toY: max(0.0, (daily[i]['net_profit'] as num).toDouble()),
                            color: isDark ? AppColors.highlightGreen : AppColors.success,
                            width: 8,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  double _getMaxY(List<dynamic> daily) {
    double maxVal = 1000.0;
    for (final d in daily) {
      final rev = (d['sales_revenue'] as num).toDouble();
      final net = (d['net_profit'] as num).toDouble();
      if (rev > maxVal) maxVal = rev;
      if (net > maxVal) maxVal = net;
    }
    return maxVal * 1.2;
  }

  Widget _buildWarningsSection() {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lowStock = _inventoryData.where((i) {
      final usable = (i['usable_stock'] as num).toDouble();
      final min = (i['min_stock_level'] as num).toDouble();
      return min > 0 && usable <= min;
    }).toList();

    if (lowStock.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.check_circle_outline, color: isDark ? AppColors.highlightGreen : AppColors.success),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'All inventory levels healthy. No urgent alerts.',
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? AppColors.highlightGreen : AppColors.success,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Low Stock Alerts', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: isDark ? AppColors.highlightRed : AppColors.danger)),
        const SizedBox(height: 6),
        ...lowStock.map((item) {
          return Card(
            color: isDark ? AppColors.darkDangerBackground : const Color(0xFFFEF2F2),
            margin: const EdgeInsets.only(bottom: 6),
            child: ListTile(
              dense: true,
              leading: Icon(Icons.warning_amber_rounded, color: isDark ? AppColors.highlightRed : AppColors.danger),
              title: Text(item['name'], style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: isDark ? AppColors.textDark : AppColors.darkText)),
              subtitle: Text('Current: ${Formatters.quantity(item['usable_stock'], item['measurement_unit'])} (Min: ${item['min_stock_level']})', style: TextStyle(color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText)),
              trailing: TextButton(
                child: Text('Restock', style: TextStyle(color: isDark ? AppColors.highlightYellow : AppColors.primary)),
                onPressed: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PurchasesScreen(initialIngredientId: item['id'] as int),
                    ),
                  );
                  _loadDashboardData();
                },
              ),
            ),
          );
        }),
      ],
    );
  }
}
