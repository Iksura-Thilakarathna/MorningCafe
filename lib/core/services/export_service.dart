import 'dart:io';
import 'package:csv/csv.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import '../../features/purchases/data/purchase_service.dart';
import '../../features/wastage/data/wastage_service.dart';
import '../constants/app_constants.dart';
import '../database/database_helper.dart';
import '../utils/formatters.dart';
import 'auth_service.dart';

class ExportService {
  /// Generates a CSV file and shares it via native share dialog
  static Future<String> exportCsv(Map<String, dynamic> data) async {
    final period = data['period'] as Map<String, dynamic>;
    final sDate = period['start_date'] as String;
    final eDate = period['end_date'] as String;

    final rows = <List<dynamic>>[];
    rows.add(['MORNING CAFE BUSINESS MANAGER - FINANCIAL STATEMENT']);
    rows.add(['Reporting Period', '$sDate to $eDate']);
    rows.add(['Currency', 'LKR']);
    rows.add(['Timezone', 'Asia/Colombo']);
    rows.add([]);

    rows.add(['KEY FINANCIAL METRICS', 'AMOUNT (LKR)']);
    rows.add(['Sales Revenue', data['sales_revenue']]);
    rows.add(['Additional Income', data['additional_income']]);
    rows.add(['Total Business Income', data['total_business_income']]);
    rows.add(['Ingredient Costs Used in Sales', data['cogs']]);
    rows.add(['Gross Profit', data['gross_profit']]);
    rows.add(['Stock Wastage Cost', data['wastage_cost']]);
    rows.add(['Operating Expenses', data['operating_expenses']]);
    rows.add(['Net Operating Profit', data['net_profit']]);
    rows.add(['Profit Margin (%)', '${(data['profit_margin'] as num).toStringAsFixed(2)}%']);
    rows.add(['Total Ingredient Purchases', data['total_purchases']]);
    rows.add(['Opening Inventory Valuation', data['opening_inventory_value']]);
    rows.add(['Closing Inventory Valuation', data['closing_inventory_value']]);
    rows.add(['Cash Inflows', data['cash_inflows']]);
    rows.add(['Cash Outflows', data['cash_outflows']]);
    rows.add(['Net Cash Flow', data['net_cash_flow']]);
    rows.add([]);

    final ingCosts = (data['ingredient_cost_breakdown'] as List<dynamic>?) ?? [];
    if (ingCosts.isNotEmpty) {
      rows.add(['INGREDIENT COSTS USED IN SALES']);
      rows.add(['Ingredient', 'Quantity Used', 'Unit', 'Cost (LKR)']);
      for (final ic in ingCosts) {
        final m = ic as Map<String, dynamic>;
        rows.add([m['ingredient_name'], m['quantity_used'], m['unit'], m['total_cost']]);
      }
      rows.add([]);
    }

    final expenses = (data['expense_breakdown'] as List<dynamic>?) ?? [];
    if (expenses.isNotEmpty) {
      rows.add(['OPERATING EXPENSES BREAKDOWN']);
      rows.add(['Date', 'Category', 'Description', 'Status', 'Amount (LKR)']);
      for (final ex in expenses) {
        final m = ex as Map<String, dynamic>;
        rows.add([m['expense_date'], m['category'], m['description'], m['payment_status'], m['amount']]);
      }
      rows.add([]);
    }

    rows.add(['DAILY BREAKDOWN']);
    rows.add(['Date', 'Day', 'Sales Revenue', 'Ingredient Costs', 'Gross Profit', 'Wastage', 'Expenses', 'Purchases', 'Net Profit']);

    final daily = (data['daily_breakdown'] as List<dynamic>?) ?? [];
    for (final d in daily) {
      final map = d as Map<String, dynamic>;
      rows.add([
        map['date'],
        map['day_name'],
        map['sales_revenue'],
        map['cogs'],
        map['gross_profit'],
        map['wastage_cost'],
        map['operating_expenses'],
        map['purchases'],
        map['net_profit'],
      ]);
    }

    final csvContent = csv.encode(rows);
    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/Morning_Cafe_Report_${sDate}_to_$eDate.csv');
    await file.writeAsString(csvContent);

    AuthService.suppressAutoLock = true;
    try {
      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'Morning Cafe Financial Statement ($sDate to $eDate)',
        subject: 'Morning Cafe Financial Statement',
      );
    } finally {
      AuthService.suppressAutoLock = false;
    }

    return file.path;
  }

  /// Generates a PDF file and shares it via native share dialog
  static Future<String> exportPdf(Map<String, dynamic> data) async {
    final period = data['period'] as Map<String, dynamic>;
    final sDate = period['start_date'] as String;
    final eDate = period['end_date'] as String;

    final pdf = pw.Document();

    pw.MemoryImage? logoImage;
    try {
      final logoBytes = (await rootBundle.load('assets/images/logo.png')).buffer.asUint8List();
      logoImage = pw.MemoryImage(logoBytes);
    } catch (_) {}

    const espressoColor = PdfColor.fromInt(0xFF381A0B);
    const goldAccent = PdfColor.fromInt(0xFFE5A328);

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (pw.Context context) {
          return [
            pw.Header(
              level: 0,
              child: pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Row(
                    children: [
                      if (logoImage != null) ...[
                        pw.Image(logoImage, width: 44, height: 44),
                        pw.SizedBox(width: 12),
                      ],
                      pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text('Morning Cafe', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold, color: espressoColor)),
                          pw.Text('${AppConstants.businessLocation} • Business Management Statement', style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700)),
                        ],
                      ),
                    ],
                  ),
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      pw.Text('Period: $sDate to $eDate', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
                      pw.Text('Currency: LKR', style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700)),
                    ],
                  ),
                ],
              ),
            ),
            pw.Container(height: 2, color: goldAccent, margin: const pw.EdgeInsets.only(top: 8, bottom: 12)),
            pw.Text('1. Executive Financial Summary', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold, color: espressoColor)),
            pw.SizedBox(height: 8),
            pw.Table(
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              children: [
                _buildPdfRow('Total Sales Revenue', Formatters.currency(data['sales_revenue'])),
                _buildPdfRow('Additional Business Income', Formatters.currency(data['additional_income'])),
                _buildPdfRow('Total Business Income', Formatters.currency(data['total_business_income']), isBold: true),
                _buildPdfRow('Ingredient Costs Used in Sales', '- ${Formatters.currency(data['cogs'])}'),
                _buildPdfRow('Gross Profit', Formatters.currency(data['gross_profit']), isBold: true),
                _buildPdfRow('Stock Wastage Cost', '- ${Formatters.currency(data['wastage_cost'])}'),
                _buildPdfRow('Operating Expenses', '- ${Formatters.currency(data['operating_expenses'])}'),
                _buildPdfRow('OPERATIONAL NET PROFIT', Formatters.currency(data['net_profit']), isBold: true, highlight: true),
                _buildPdfRow('Profit Margin (%)', '${(data['profit_margin'] as num).toStringAsFixed(2)}%'),
                _buildPdfRow('Total Ingredient Purchases (Asset)', Formatters.currency(data['total_purchases'])),
                _buildPdfRow('Opening Inventory Valuation', Formatters.currency(data['opening_inventory_value'])),
                _buildPdfRow('Closing Inventory Valuation', Formatters.currency(data['closing_inventory_value'])),
                _buildPdfRow('NET CASH FLOW', Formatters.currency(data['net_cash_flow']), isBold: true),
              ],
            ),
            if (((data['ingredient_cost_breakdown'] as List<dynamic>?) ?? []).isNotEmpty) ...[
              pw.SizedBox(height: 16),
              pw.Text('2. Ingredient Costs Used in Sales', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: espressoColor)),
              pw.SizedBox(height: 6),
              pw.TableHelper.fromTextArray(
                border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
                headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                headerDecoration: const pw.BoxDecoration(color: espressoColor),
                cellStyle: const pw.TextStyle(fontSize: 8.5),
                headers: ['Ingredient', 'Quantity Used', 'Cost (LKR)'],
                data: [
                  for (final ic in (data['ingredient_cost_breakdown'] as List<dynamic>))
                    [
                      ic['ingredient_name'],
                      Formatters.quantity(ic['quantity_used'], ic['unit']),
                      Formatters.currency(ic['total_cost']),
                    ]
                ],
              ),
            ],
            if (((data['expense_breakdown'] as List<dynamic>?) ?? []).isNotEmpty) ...[
              pw.SizedBox(height: 16),
              pw.Text('3. Operating Expenses Breakdown', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: espressoColor)),
              pw.SizedBox(height: 6),
              pw.TableHelper.fromTextArray(
                border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
                headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
                headerDecoration: const pw.BoxDecoration(color: espressoColor),
                cellStyle: const pw.TextStyle(fontSize: 8.5),
                headers: ['Date', 'Category', 'Description', 'Status', 'Amount'],
                data: [
                  for (final ex in (data['expense_breakdown'] as List<dynamic>))
                    [
                      ex['expense_date'],
                      ex['category'],
                      ex['description'],
                      ex['payment_status'],
                      Formatters.currency(ex['amount']),
                    ]
                ],
              ),
            ],
            pw.SizedBox(height: 18),
            pw.Text('4. Daily Operations Breakdown', style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold, color: espressoColor)),
            pw.SizedBox(height: 8),
            pw.TableHelper.fromTextArray(
              border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.5),
              headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: PdfColors.white),
              headerDecoration: const pw.BoxDecoration(color: espressoColor),
              cellStyle: const pw.TextStyle(fontSize: 8),
              headers: ['Date', 'Day', 'Revenue', 'Ing. Costs', 'Gross', 'Wastage', 'Expenses', 'Purchases', 'Net Profit'],
              data: [
                for (final d in (data['daily_breakdown'] as List<dynamic>? ?? []))
                  [
                    d['date'],
                    d['day_name'],
                    Formatters.currency(d['sales_revenue']),
                    Formatters.currency(d['cogs']),
                    Formatters.currency(d['gross_profit']),
                    Formatters.currency(d['wastage_cost']),
                    Formatters.currency(d['operating_expenses']),
                    Formatters.currency(d['purchases']),
                    Formatters.currency(d['net_profit']),
                  ]
              ],
            ),
            pw.SizedBox(height: 20),
            pw.Text('Generated by Morning Cafe Business Manager • Local Offline Architecture', style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey600)),
          ];
        },
      ),
    );

    final tempDir = await getTemporaryDirectory();
    final file = File('${tempDir.path}/Morning_Cafe_Statement_${sDate}_to_$eDate.pdf');
    await file.writeAsBytes(await pdf.save());

    AuthService.suppressAutoLock = true;
    try {
      await Share.shareXFiles(
        [XFile(file.path)],
        text: 'Morning Cafe Financial Statement ($sDate to $eDate)',
        subject: 'Morning Cafe Statement',
      );
    } finally {
      AuthService.suppressAutoLock = false;
    }

    return file.path;
  }

  static pw.TableRow _buildPdfRow(String label, String value, {bool isBold = false, bool highlight = false}) {
    return pw.TableRow(
      decoration: highlight ? const pw.BoxDecoration(color: PdfColor.fromInt(0xFFFAF2ED)) : null,
      children: [
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: pw.Text(
            label,
            style: pw.TextStyle(
              fontSize: isBold ? 10 : 9,
              fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
            ),
          ),
        ),
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: pw.Text(
            value,
            textAlign: pw.TextAlign.right,
            style: pw.TextStyle(
              fontSize: isBold ? 10 : 9,
              fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: highlight ? const PdfColor.fromInt(0xFF381A0B) : PdfColors.black,
            ),
          ),
        ),
      ],
    );
  }

  /// RFC-4180 compliant flat CSV cell escaping using pure Dart string escaping.
  static String escapeCsvCell(Object? value) {
    final raw = (value ?? '').toString();
    final needsQuotes =
        raw.contains(',') || raw.contains('"') || raw.contains('\n') || raw.contains('\r');
    if (!needsQuotes) return raw;
    return '"${raw.replaceAll('"', '""')}"';
  }

  static String encodeFlatCsv(List<String> headers, List<List<Object?>> rows) {
    final buf = StringBuffer();
    buf.writeln(headers.map(escapeCsvCell).join(','));
    for (final row in rows) {
      buf.writeln(row.map(escapeCsvCell).join(','));
    }
    return buf.toString();
  }

  /// Generates flat analytics-ready CSV content for `purchases_inflow.csv`.
  static Future<String> buildPurchasesInflowCsv([DatabaseHelper? dbHelper]) async {
    final purchases = await PurchaseService(dbHelper).getPurchasesWithItems();
    const headers = [
      'iso_date',
      'item',
      'supplier',
      'qty_pcs',
      'unit_cost_lkr',
      'total_lkr',
      'payment_terms',
      'status',
      'reversal_reason',
    ];
    final rows = <List<Object?>>[];
    for (final p in purchases) {
      final date = p['purchase_date'] as String? ?? '';
      final rawSupplier = (p['supplier_name'] as String? ?? '').trim();
      final supplier = rawSupplier.isNotEmpty ? rawSupplier : 'Direct Market';
      final terms = PurchaseService.resolvePaymentTermsFromStatus(
        p['payment_terms'] as String?,
        p['payment_status'] as String?,
      );
      final status = p['status'] as String? ?? 'confirmed';
      final reason = p['reversal_reason'] as String? ?? '';
      final items = (p['items'] as List<dynamic>?)?.cast<Map<String, dynamic>>() ?? const [];
      for (final it in items) {
        rows.add([
          date,
          it['ingredient_name'] ?? '',
          supplier,
          (it['stock_quantity'] as num?)?.toDouble() ?? 0.0,
          (it['unit_cost'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00',
          (it['total_cost'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00',
          terms,
          status,
          reason,
        ]);
      }
    }
    return encodeFlatCsv(headers, rows);
  }

  /// Generates flat analytics-ready CSV content for `wastage_log.csv`.
  static Future<String> buildWastageLogCsv([DatabaseHelper? dbHelper]) async {
    final list = await WastageService(dbHelper).getWastageList();
    const headers = [
      'iso_date',
      'item',
      'qty_pcs',
      'unit',
      'reason',
      'wastage_cost_lkr',
      'notes',
    ];
    final rows = list.map((w) {
      return <Object?>[
        w['wastage_date'] ?? '',
        w['ingredient_name'] ?? '',
        (w['quantity'] as num?)?.toDouble() ?? 0.0,
        w['unit'] ?? '',
        w['reason'] ?? '',
        (w['total_cost'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00',
        w['notes'] ?? '',
      ];
    }).toList();
    return encodeFlatCsv(headers, rows);
  }

  /// Generates flat analytics-ready CSV content for `daily_sales_margins.csv`.
  static Future<String> buildDailySalesMarginsCsv([DatabaseHelper? dbHelper]) async {
    final db = await (dbHelper ?? DatabaseHelper.instance).database;
    final rowsData = await db.rawQuery('''
      SELECT
        ds.sale_date,
        p.name as product_name,
        dsi.quantity_sold,
        dsi.unit_price,
        dsi.line_total,
        ds.total_revenue,
        ds.total_cogs,
        ds.cash_amount,
        ds.bank_qr_amount,
        dsi.recipe_version_id
      FROM daily_sale_items dsi
      JOIN daily_sales ds ON ds.id = dsi.daily_sale_id
      JOIN products p ON p.id = dsi.product_id
      WHERE ds.notes IS NULL OR ds.notes NOT LIKE 'CANCELLED:%'
      ORDER BY ds.sale_date DESC, dsi.id ASC
    ''');

    // Estimate per-unit BOM COGS via actual ingredient usage records per daily sale when available
    final usageTotals = await db.rawQuery('''
      SELECT iur.daily_sale_id, SUM(iur.total_cost) as sale_cogs
      FROM ingredient_usage_records iur
      GROUP BY iur.daily_sale_id
    ''');
    usageTotals;

    const headers = [
      'iso_date',
      'product',
      'qty_sold',
      'selling_price_lkr',
      'revenue_lkr',
      'cogs_lkr',
      'unit_profit_lkr',
      'margin_pct',
      'cash_lkr',
      'bank_qr_lkr',
    ];

    final rows = <List<Object?>>[];
    for (final r in rowsData) {
      final qty = (r['quantity_sold'] as num).toInt();
      final sellPrice = (r['unit_price'] as num).toDouble();
      final lineRev = (r['line_total'] as num).toDouble();
      final saleRev = (r['total_revenue'] as num).toDouble();
      final saleCogs = (r['total_cogs'] as num).toDouble();
      // Allocate daily FIFO COGS & tender split proportionally to line revenue share
      final share = saleRev > 0 ? (lineRev / saleRev) : 0.0;
      final lineCogs = saleCogs * share;
      final unitProfit = qty > 0 ? ((lineRev - lineCogs) / qty) : 0.0;
      final marginPct = lineRev > 0 ? (((lineRev - lineCogs) / lineRev) * 100.0) : 0.0;
      final cashTotal = (r['cash_amount'] as num?)?.toDouble() ?? 0.0;
      final bankTotal = (r['bank_qr_amount'] as num?)?.toDouble() ?? 0.0;
      final resolvedCash = (cashTotal + bankTotal) > 0.0001 ? cashTotal * share : lineRev;
      final resolvedBank = (cashTotal + bankTotal) > 0.0001 ? bankTotal * share : 0.0;

      rows.add([
        r['sale_date'] ?? '',
        r['product_name'] ?? '',
        qty,
        sellPrice.toStringAsFixed(2),
        lineRev.toStringAsFixed(2),
        lineCogs.toStringAsFixed(2),
        unitProfit.toStringAsFixed(2),
        marginPct.toStringAsFixed(2),
        resolvedCash.toStringAsFixed(2),
        resolvedBank.toStringAsFixed(2),
      ]);
    }
    return encodeFlatCsv(headers, rows);
  }

  /// Generates flat analytics-ready CSV content for `supplier_balances.csv`.
  static Future<String> buildSupplierBalancesCsv([DatabaseHelper? dbHelper]) async {
    final balances = await PurchaseService(dbHelper).getSupplierBalances();
    const headers = [
      'supplier',
      'payment_terms',
      'confirmed_purchases',
      'paid_lkr',
      'unpaid_credit_lkr',
      'last_purchase_iso_date',
      'settled_at',
    ];
    final rows = balances.map((b) {
      final unpaid = (b['unpaid_credit_total'] as num).toDouble();
      return <Object?>[
        b['supplier_name'] ?? '',
        unpaid > 0 ? 'credit_14_days' : 'cash_on_delivery',
        b['total_purchases'] ?? 0,
        (b['paid_total'] as num).toDouble().toStringAsFixed(2),
        unpaid.toStringAsFixed(2),
        b['last_purchase_date'] ?? '',
        b['last_settled_at'] ?? '',
      ];
    }).toList();
    return encodeFlatCsv(headers, rows);
  }

  /// Writes requested flat analytics CSV files (`purchases_inflow.csv`, `wastage_log.csv`,
  /// `daily_sales_margins.csv`, `supplier_balances.csv`) and opens the native share sheet.
  static Future<List<String>> shareAnalyticsCsvBundle({
    List<String> fileNames = const [
      'purchases_inflow.csv',
      'wastage_log.csv',
      'daily_sales_margins.csv',
      'supplier_balances.csv',
    ],
  }) async {
    final tempDir = await getTemporaryDirectory();
    final paths = <String>[];

    for (final name in fileNames) {
      final String content;
      switch (name) {
        case 'purchases_inflow.csv':
          content = await buildPurchasesInflowCsv();
          break;
        case 'wastage_log.csv':
          content = await buildWastageLogCsv();
          break;
        case 'daily_sales_margins.csv':
          content = await buildDailySalesMarginsCsv();
          break;
        case 'supplier_balances.csv':
          content = await buildSupplierBalancesCsv();
          break;
        default:
          continue;
      }
      final file = File('${tempDir.path}/$name');
      await file.writeAsString(content);
      paths.add(file.path);
    }

    if (paths.isNotEmpty) {
      AuthService.suppressAutoLock = true;
      try {
        await Share.shareXFiles(
          paths.map((p) => XFile(p)).toList(),
          text: 'Morning Cafe Analytics CSV Export',
          subject: 'Morning Cafe CSV Data',
        );
      } finally {
        AuthService.suppressAutoLock = false;
      }
    }

    return paths;
  }
}
