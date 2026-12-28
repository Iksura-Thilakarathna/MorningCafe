import 'dart:math';
import '../../../core/database/database_helper.dart';
import '../../../core/services/audit_service.dart';
import '../../inventory/data/inventory_service.dart';

class FinanceService {
  final DatabaseHelper _dbHelper;
  final InventoryService _inventoryService;

  FinanceService([DatabaseHelper? dbHelper, InventoryService? inventoryService])
      : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _inventoryService = inventoryService ?? InventoryService(dbHelper);

  Future<Map<String, dynamic>> calculateWeeklyNetProfit({required String startDate, required String endDate}) async {
    return await calculate(startDate, endDate);
  }

  Future<Map<String, dynamic>> calculateFinancialStatement({required String startDate, required String endDate}) async {
    return await calculate(startDate, endDate);
  }

  Future<Map<String, dynamic>> calculateCashFlow({required String startDate, required String endDate}) async {
    final res = await calculate(startDate, endDate);
    return {
      'cash_in': res['cash_inflows'],
      'cash_out': res['cash_outflows'],
      'net_cash_flow': res['net_cash_flow'],
    };
  }

  /// Centralized financial calculation engine
  Future<Map<String, dynamic>> calculate(String startDate, String endDate) async {
    final db = await _dbHelper.database;

    // Dispatch all financial sub-queries concurrently to minimize platform-channel latency on Android
    final batchResults = await Future.wait([
      // 0: Sales Revenue, Cash/Bank Split & Days
      db.rawQuery('''
        SELECT 
          COALESCE(SUM(total_revenue), 0.0) as total_revenue,
          COALESCE(SUM(total_cogs), 0.0) as total_cogs,
          COALESCE(SUM(CASE WHEN (cash_amount + bank_qr_amount) > 0.0001 THEN cash_amount ELSE total_revenue END), 0.0) as cash_sales,
          COALESCE(SUM(bank_qr_amount), 0.0) as bank_qr_sales,
          COUNT(id) as sales_days
        FROM daily_sales
        WHERE sale_date >= ? AND sale_date <= ?
      ''', [startDate, endDate]),
      // 1: Units Sold
      db.rawQuery('''
        SELECT 
          COALESCE(SUM(dsi.quantity_sold), 0) as units_sold
        FROM daily_sale_items dsi
        JOIN daily_sales ds ON dsi.daily_sale_id = ds.id
        WHERE ds.sale_date >= ? AND ds.sale_date <= ?
      ''', [startDate, endDate]),
      // 2: Product Breakdown
      db.rawQuery('''
        SELECT 
          p.id,
          p.name,
          COALESCE(SUM(dsi.quantity_sold), 0) as units_sold,
          COALESCE(SUM(dsi.line_total), 0.0) as revenue
        FROM products p
        LEFT JOIN (
          SELECT dsi.product_id, dsi.quantity_sold, dsi.line_total
          FROM daily_sale_items dsi
          JOIN daily_sales ds ON dsi.daily_sale_id = ds.id
          WHERE ds.sale_date >= ? AND ds.sale_date <= ?
        ) dsi ON p.id = dsi.product_id
        GROUP BY p.id
        ORDER BY p.id ASC
      ''', [startDate, endDate]),
      // 3: Additional Income
      db.rawQuery('''
        SELECT 
          COALESCE(SUM(amount), 0.0) as total_income,
          COALESCE(SUM(CASE WHEN payment_status = 'received' THEN amount ELSE 0.0 END), 0.0) as received_income
        FROM additional_income
        WHERE transaction_date >= ? AND transaction_date <= ?
      ''', [startDate, endDate]),
      // 4: Stock Wastage
      db.rawQuery('''
        SELECT 
          COALESCE(SUM(total_cost), 0.0) as total_wastage,
          COALESCE(SUM(quantity), 0.0) as total_qty
        FROM stock_wastage
        WHERE wastage_date >= ? AND wastage_date <= ?
      ''', [startDate, endDate]),
      // 5: Operating Expenses
      db.rawQuery('''
        SELECT 
          COALESCE(SUM(amount), 0.0) as total_expenses,
          COALESCE(SUM(CASE WHEN payment_status = 'paid' THEN amount ELSE 0.0 END), 0.0) as paid_expenses
        FROM additional_expenses
        WHERE expense_date >= ? AND expense_date <= ?
      ''', [startDate, endDate]),
      // 6: Purchases in Period
      db.rawQuery('''
        SELECT 
          COALESCE(SUM(total_amount), 0.0) as total_purchases,
          COALESCE(SUM(CASE WHEN payment_status = 'paid' THEN total_amount ELSE 0.0 END), 0.0) as paid_purchases
        FROM purchases
        WHERE purchase_date >= ? AND purchase_date <= ? AND status = 'confirmed'
      ''', [startDate, endDate]),
      // 7: Opening Movements (only batched asset movements)
      db.rawQuery('''
        SELECT COALESCE(SUM(CASE WHEN quantity > 0 THEN total_cost ELSE -total_cost END), 0.0) as val
        FROM stock_movements
        WHERE movement_date < ? AND batch_id IS NOT NULL
      ''', [startDate]),
      // 8: Period Movements (only batched asset movements)
      db.rawQuery('''
        SELECT COALESCE(SUM(CASE WHEN quantity > 0 THEN total_cost ELSE -total_cost END), 0.0) as val
        FROM stock_movements
        WHERE movement_date >= ? AND movement_date <= ? AND batch_id IS NOT NULL
      ''', [startDate, endDate]),
      // 9: Daily Breakdown
      _calculateDailyBreakdown(startDate, endDate),
      // 10: Ingredient Cost Breakdown (Eggs, Sausages, Buns, etc. consumed in sales)
      db.rawQuery('''
        SELECT
          i.id as ingredient_id,
          i.name as ingredient_name,
          COALESCE(i.measurement_unit, iur.unit) as unit,
          COALESCE(SUM(iur.actual_quantity), 0.0) as quantity_used,
          COALESCE(SUM(iur.total_cost), 0.0) as total_cost
        FROM ingredient_usage_records iur
        JOIN daily_sales ds ON iur.daily_sale_id = ds.id
        JOIN ingredients i ON iur.ingredient_id = i.id
        WHERE ds.sale_date >= ? AND ds.sale_date <= ?
        GROUP BY i.id, i.name, i.measurement_unit
        ORDER BY total_cost DESC, quantity_used DESC, i.name ASC
      ''', [startDate, endDate]),
      // 11: Itemized Additional Income
      db.rawQuery('''
        SELECT id, transaction_date, category, description, amount, payment_status, notes
        FROM additional_income
        WHERE transaction_date >= ? AND transaction_date <= ?
        ORDER BY transaction_date DESC, id DESC
      ''', [startDate, endDate]),
      // 12: Itemized Operating Expenses
      db.rawQuery('''
        SELECT id, expense_date, category, description, amount, payment_status, notes
        FROM additional_expenses
        WHERE expense_date >= ? AND expense_date <= ?
        ORDER BY expense_date DESC, id DESC
      ''', [startDate, endDate]),
      // 13: Itemized Stock Wastage
      db.rawQuery('''
        SELECT sw.id, sw.wastage_date, i.name as ingredient_name, sw.quantity, sw.unit, sw.total_cost, sw.reason
        FROM stock_wastage sw
        JOIN ingredients i ON sw.ingredient_id = i.id
        WHERE sw.wastage_date >= ? AND sw.wastage_date <= ?
        ORDER BY sw.wastage_date DESC, sw.id DESC
      ''', [startDate, endDate]),
      // 14: Itemized Confirmed Purchases
      db.rawQuery('''
        SELECT
          i.id as ingredient_id,
          i.name as ingredient_name,
          i.measurement_unit as unit,
          COALESCE(SUM(pi.stock_quantity), 0.0) as stock_quantity,
          COALESCE(SUM(pi.total_cost), 0.0) as total_cost
        FROM purchase_items pi
        JOIN purchases p ON pi.purchase_id = p.id
        JOIN ingredients i ON pi.ingredient_id = i.id
        WHERE p.purchase_date >= ? AND p.purchase_date <= ? AND p.status = 'confirmed'
        GROUP BY i.id, i.name, i.measurement_unit
        ORDER BY total_cost DESC, i.name ASC
      ''', [startDate, endDate]),
    ]);

    final salesRes = batchResults[0];
    final unitsRes = batchResults[1];
    final productRes = batchResults[2];
    final incomeRes = batchResults[3];
    final wasteRes = batchResults[4];
    final expRes = batchResults[5];
    final purRes = batchResults[6];
    final openMoveRes = batchResults[7];
    final periodMoveRes = batchResults[8];
    final dailyBreakdown = batchResults[9];
    final ingredientCostBreakdown = batchResults[10];
    final incomeBreakdown = batchResults[11];
    final expenseBreakdown = batchResults[12];
    final wastageBreakdown = batchResults[13];
    final purchaseBreakdown = batchResults[14];

    final salesRow = salesRes.first;
    final salesRevenue = (salesRow['total_revenue'] as num).toDouble();
    final cogs = (salesRow['total_cogs'] as num).toDouble();
    final cashSales = (salesRow['cash_sales'] as num?)?.toDouble() ?? salesRevenue;
    final bankQrSales = (salesRow['bank_qr_sales'] as num?)?.toDouble() ?? 0.0;
    final unitsSold = (unitsRes.first['units_sold'] as num).toInt();
    final salesDays = (salesRow['sales_days'] as num).toInt();

    final additionalIncome = (incomeRes.first['total_income'] as num).toDouble();
    final receivedAdditionalIncome = (incomeRes.first['received_income'] as num).toDouble();

    final grossProfit = salesRevenue - cogs;
    final totalBusinessIncome = salesRevenue + additionalIncome;
    final wastageCost = (wasteRes.first['total_wastage'] as num).toDouble();

    final operatingExpenses = (expRes.first['total_expenses'] as num).toDouble();
    final paidOperatingExpenses = (expRes.first['paid_expenses'] as num).toDouble();

    final netProfit = salesRevenue + additionalIncome - cogs - wastageCost - operatingExpenses;
    final profitMargin = totalBusinessIncome > 0.001 ? ((netProfit / totalBusinessIncome) * 100) : 0.0;

    final totalPurchases = (purRes.first['total_purchases'] as num).toDouble();
    final paidPurchases = (purRes.first['paid_purchases'] as num).toDouble();

    final cashInflows = salesRevenue + receivedAdditionalIncome;
    final cashOutflows = paidPurchases + paidOperatingExpenses;
    final netCashFlow = cashInflows - cashOutflows;

    double openingInventoryValue = max(0.0, (openMoveRes.first['val'] as num).toDouble());
    final periodNetChange = (periodMoveRes.first['val'] as num).toDouble();
    double closingInventoryValue = max(0.0, openingInventoryValue + periodNetChange);

    final todayStr = DateTime.now().toIso8601String().substring(0, 10);
    if (endDate.compareTo(todayStr) >= 0) {
      closingInventoryValue = await _inventoryService.getTotalInventoryValuation();
    }

    return {
      'period': {
        'start_date': startDate,
        'end_date': endDate,
      },
      'sales_revenue': salesRevenue,
      'cash_sales': cashSales,
      'bank_qr_sales': bankQrSales,
      'units_sold': unitsSold,
      'sales_days': salesDays,
      'product_breakdown': productRes,
      'additional_income': additionalIncome,
      'received_additional_income': receivedAdditionalIncome,
      'total_business_income': totalBusinessIncome,
      'cogs': cogs,
      'gross_profit': grossProfit,
      'wastage_cost': wastageCost,
      'operating_expenses': operatingExpenses,
      'paid_operating_expenses': paidOperatingExpenses,
      'net_profit': netProfit,
      'profit_margin': profitMargin,
      'total_purchases': totalPurchases,
      'paid_purchases': paidPurchases,
      'opening_inventory_value': openingInventoryValue,
      'closing_inventory_value': closingInventoryValue,
      'cash_inflows': cashInflows,
      'cash_outflows': cashOutflows,
      'net_cash_flow': netCashFlow,
      'daily_breakdown': dailyBreakdown,
      'ingredient_cost_breakdown': ingredientCostBreakdown,
      'income_breakdown': incomeBreakdown,
      'expense_breakdown': expenseBreakdown,
      'wastage_breakdown': wastageBreakdown,
      'purchase_breakdown': purchaseBreakdown,
    };
  }

  Future<List<Map<String, dynamic>>> _calculateDailyBreakdown(String startDate, String endDate) async {
    final start = DateTime.parse(startDate);
    final end = DateTime.parse(endDate);
    final db = await _dbHelper.database;

    // Concurrent batch queries for the entire period to maximize throughput
    final breakdownBatch = await Future.wait([
      db.rawQuery('''
        SELECT sale_date, COALESCE(SUM(total_revenue), 0.0) as rev, COALESCE(SUM(total_cogs), 0.0) as cogs 
        FROM daily_sales WHERE sale_date >= ? AND sale_date <= ? GROUP BY sale_date
      ''', [startDate, endDate]),
      db.rawQuery('''
        SELECT wastage_date, COALESCE(SUM(total_cost), 0.0) as wcost 
        FROM stock_wastage WHERE wastage_date >= ? AND wastage_date <= ? GROUP BY wastage_date
      ''', [startDate, endDate]),
      db.rawQuery('''
        SELECT expense_date, COALESCE(SUM(amount), 0.0) as exp 
        FROM additional_expenses WHERE expense_date >= ? AND expense_date <= ? GROUP BY expense_date
      ''', [startDate, endDate]),
      db.rawQuery('''
        SELECT transaction_date, COALESCE(SUM(amount), 0.0) as inc 
        FROM additional_income WHERE transaction_date >= ? AND transaction_date <= ? GROUP BY transaction_date
      ''', [startDate, endDate]),
      db.rawQuery('''
        SELECT purchase_date, COALESCE(SUM(total_amount), 0.0) as pur 
        FROM purchases WHERE purchase_date >= ? AND purchase_date <= ? AND status = 'confirmed' GROUP BY purchase_date
      ''', [startDate, endDate]),
    ]);

    final salesRes = breakdownBatch[0];
    final wasteRes = breakdownBatch[1];
    final expRes = breakdownBatch[2];
    final incRes = breakdownBatch[3];
    final purRes = breakdownBatch[4];

    final salesMap = {for (final r in salesRes) r['sale_date'] as String: r};
    final wasteMap = {for (final r in wasteRes) r['wastage_date'] as String: (r['wcost'] as num).toDouble()};
    final expMap = {for (final r in expRes) r['expense_date'] as String: (r['exp'] as num).toDouble()};
    final incMap = {for (final r in incRes) r['transaction_date'] as String: (r['inc'] as num).toDouble()};
    final purMap = {for (final r in purRes) r['purchase_date'] as String: (r['pur'] as num).toDouble()};

    final days = <Map<String, dynamic>>[];
    DateTime current = start;

    while (!current.isAfter(end)) {
      final curDateStr = current.toIso8601String().substring(0, 10);
      final s = salesMap[curDateStr];
      final rev = s != null ? (s['rev'] as num).toDouble() : 0.0;
      final cogs = s != null ? (s['cogs'] as num).toDouble() : 0.0;
      final wcost = wasteMap[curDateStr] ?? 0.0;
      final exp = expMap[curDateStr] ?? 0.0;
      final inc = incMap[curDateStr] ?? 0.0;
      final pur = purMap[curDateStr] ?? 0.0;

      final gross = rev - cogs;
      final net = rev + inc - cogs - wcost - exp;

      days.add({
        'date': curDateStr,
        'day_name': _getDayName(current.weekday),
        'sales_revenue': rev,
        'additional_income': inc,
        'cogs': cogs,
        'gross_profit': gross,
        'wastage_cost': wcost,
        'operating_expenses': exp,
        'purchases': pur,
        'net_profit': net,
      });

      current = current.add(const Duration(days: 1));
    }

    return days;
  }

  String _getDayName(int weekday) {
    switch (weekday) {
      case 1:
        return 'Monday';
      case 2:
        return 'Tuesday';
      case 3:
        return 'Wednesday';
      case 4:
        return 'Thursday';
      case 5:
        return 'Friday';
      case 6:
        return 'Saturday';
      case 7:
        return 'Sunday';
      default:
        return '';
    }
  }

  Future<int> finalizeReport(String startDate, String endDate, String? notes) async {
    final calc = await calculate(startDate, endDate);
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();

    return await db.transaction((txn) async {
      final id = await txn.insert('reporting_periods', {
        'period_start': startDate,
        'period_end': endDate,
        'sales_revenue': calc['sales_revenue'],
        'cogs': calc['cogs'],
        'gross_profit': calc['gross_profit'],
        'wastage_cost': calc['wastage_cost'],
        'operating_expenses': calc['operating_expenses'],
        'additional_income': calc['additional_income'],
        'net_profit': calc['net_profit'],
        'cash_inflows': calc['cash_inflows'],
        'cash_outflows': calc['cash_outflows'],
        'net_cash_flow': calc['net_cash_flow'],
        'opening_inventory_value': calc['opening_inventory_value'],
        'closing_inventory_value': calc['closing_inventory_value'],
        'status': 'finalized',
        'is_finalized': 1,
        'finalized_at': now,
        'notes': notes?.trim(),
        'created_at': now,
      });

      await AuditService.log(
        actionType: 'finalize',
        tableName: 'reporting_periods',
        recordId: id,
        description: 'Finalized financial report for period $startDate to $endDate (Net Profit: LKR ${calc['net_profit']})',
        txn: txn,
      );

      return id;
    });
  }

  Future<Map<String, dynamic>?> getFinalizedPeriod(String startDate, String endDate) async {
    final db = await _dbHelper.database;
    final res = await db.query(
      'reporting_periods',
      where: 'period_start = ? AND period_end = ? AND is_finalized = 1',
      whereArgs: [startDate, endDate],
      orderBy: 'id DESC',
      limit: 1,
    );
    return res.isNotEmpty ? res.first : null;
  }
}
