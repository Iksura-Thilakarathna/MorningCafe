import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:morning_cafe/core/database/database_helper.dart';
import 'package:morning_cafe/core/theme/app_theme.dart';
import 'package:morning_cafe/core/utils/formatters.dart';
import 'package:morning_cafe/features/dashboard/presentation/dashboard_screen.dart';
import 'package:morning_cafe/features/finance/presentation/finance_screen.dart';
import 'package:morning_cafe/features/income_expense/data/income_expense_service.dart';
import 'package:morning_cafe/features/ingredients/data/ingredient_service.dart';
import 'package:morning_cafe/features/inventory/presentation/inventory_screen.dart';
import 'package:morning_cafe/features/inventory/presentation/stock_movements_screen.dart';
import 'package:morning_cafe/features/more/presentation/more_screen.dart';
import 'package:morning_cafe/features/products/data/product_service.dart';
import 'package:morning_cafe/features/purchases/data/purchase_service.dart';
import 'package:morning_cafe/features/purchases/presentation/purchases_screen.dart';
import 'package:morning_cafe/features/sales/data/sales_service.dart';
import 'package:morning_cafe/features/sales/presentation/sales_screen.dart';
import 'package:morning_cafe/features/wastage/data/wastage_service.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;

  setUp(() async {
    // Use tester.runAsync in testWidgets or initialize FFI DB cleanly
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('PurchasesScreen renders approved New Purchase and Purchase History without forbidden UI text',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      db = await DatabaseHelper.createInMemoryDatabase();
      final ings = await IngredientService().getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;

      await PurchaseService().createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Shantha Bakery',
        paymentTerms: 'cash_on_delivery',
        items: [
          {
            'ingredient_id': bunsId,
            'package_quantity': 20.0,
            'package_unit': 'pieces',
            'total_cost': 700.0,
          },
        ],
      );
    });

    tester.view.physicalSize = const Size(412 * 2.5, 915 * 2.5);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const PurchasesScreen(),
      ),
    );
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('Add Stock Inflow').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);

    // New Purchase tab checks
    expect(find.text('Add Stock Inflow'), findsOneWidget);
    expect(find.text('Record inventory intake from suppliers'), findsOneWidget);
    expect(find.textContaining('Add Stock Inflow ·'), findsOneWidget);
    expect(find.text('+ Add Another Item to Inflow'), findsOneWidget);

    // Switch to Purchase History tab
    await tester.tap(find.text('Purchase History'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('Sausage Buns'), findsOneWidget);
    expect(find.text('LKR 700.00'), findsOneWidget);
    expect(find.text('20 pcs • LKR 35.00 / pc'), findsOneWidget);
    expect(find.text('Supplier: Shantha Bakery'), findsOneWidget);
    expect(find.text('Confirmed'), findsOneWidget);
    expect(find.text('Reverse'), findsOneWidget);

    // Negative constraints check across entire widget tree
    expect(find.textContaining('PUR-'), findsNothing);
    expect(find.textContaining('INV-'), findsNothing);
    expect(find.textContaining('View more'), findsNothing);
    expect(find.textContaining('Expiry'), findsNothing);
    expect(find.textContaining('Coffee'), findsNothing);
    expect(find.textContaining('Colombo Branch'), findsNothing);
  });

  testWidgets('InventoryScreen has Purchase Inflow (not Stock Count) and MoreScreen removes both',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      db = await DatabaseHelper.createInMemoryDatabase();
    });

    tester.view.physicalSize = const Size(412 * 2.5, 915 * 2.5);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const InventoryScreen(),
      ),
    );
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('Purchase Inflow').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);

    expect(find.text('Purchase Inflow'), findsOneWidget);
    expect(find.text('Opening Stock'), findsOneWidget);
    expect(find.text('Prep Check'), findsOneWidget);
    expect(find.text('Stock Count'), findsNothing);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: MoreScreen(
          currentThemeMode: ThemeMode.dark,
          onThemeModeChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('Purchases & Stock Inflow'), findsNothing);
    expect(find.text('Stock Reconciliation'), findsNothing);
    expect(find.text('Pre-Open Prep Checklist'), findsOneWidget);
    expect(find.text('Supplier Balances'), findsOneWidget);
  });

  testWidgets('StockMovementsScreen shows Reverse option and reverses wastage cleanly',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      db = await DatabaseHelper.createInMemoryDatabase();
      final ings = await IngredientService().getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;
      await PurchaseService().createPurchase(
        purchaseDate: '2026-12-29',
        supplierName: 'Shantha Bakery',
        items: [
          {'ingredient_id': bunsId, 'package_quantity': 10.0, 'package_unit': 'pieces', 'total_cost': 350.0},
        ],
      );
      await WastageService().recordWastage(
        ingredientId: bunsId,
        quantity: 2.0,
        reason: 'Damaged',
        wastageDate: '2026-12-29',
      );
    });

    tester.view.physicalSize = const Size(412 * 2.5, 915 * 2.5);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const StockMovementsScreen(),
      ),
    );
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('Reverse').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);

    expect(find.text('Reverse'), findsNWidgets(2));
    await tester.tap(find.text('Reverse').first);
    await tester.pumpAndSettle();
    expect(find.text('Reverse Stock Movement'), findsOneWidget);

    await tester.tap(find.text('Confirm Reverse'));
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('Reversed').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Reversed'), findsOneWidget);
    expect(find.text('Reversal Entry'), findsOneWidget);
  });

  testWidgets('FinanceScreen filters Income and Expenses lists by selected Today / This Week / Last Week period',
      (WidgetTester tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final thisMonday = today.subtract(Duration(days: today.weekday - 1));
    final lastWeekDate = thisMonday.subtract(const Duration(days: 2));
    final todayStr = Formatters.date(today);
    final lastWeekStr = Formatters.date(lastWeekDate);

    await tester.runAsync(() async {
      db = await DatabaseHelper.createInMemoryDatabase();
      final ie = IncomeExpenseService();
      await ie.recordAdditionalIncome(
        transactionDate: todayStr,
        category: 'Other Business Income',
        description: 'Today Income Entry',
        amount: 60.0,
      );
      await ie.recordAdditionalIncome(
        transactionDate: lastWeekStr,
        category: 'Other Business Income',
        description: 'Last Week Income Entry',
        amount: 125.0,
      );
      await ie.recordAdditionalExpense(
        expenseDate: todayStr,
        category: 'Gas / LP Gas',
        description: 'Today Expense Entry',
        amount: 200.0,
      );
      await ie.recordAdditionalExpense(
        expenseDate: lastWeekStr,
        category: 'Gas / LP Gas',
        description: 'Last Week Expense Entry',
        amount: 350.0,
      );
    });

    tester.view.physicalSize = const Size(412 * 2.5, 915 * 2.5);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const FinanceScreen(),
      ),
    );
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('Financial Statement').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();

    // Income tab under This Week -> only Today Income Entry, not Last Week Income Entry
    await tester.tap(find.widgetWithText(Tab, 'Income'));
    await tester.pumpAndSettle();
    expect(find.text('Today Income Entry'), findsOneWidget);
    expect(find.text('Last Week Income Entry'), findsNothing);

    // Switch filter to Last Week -> only Last Week Income Entry
    await tester.ensureVisible(find.text('Last Week'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last Week'));
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('Last Week Income Entry').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Last Week Income Entry'), findsOneWidget);
    expect(find.text('Today Income Entry'), findsNothing);

    // Switch to Expenses tab under Last Week -> only Last Week Expense Entry
    await tester.tap(find.widgetWithText(Tab, 'Expenses'));
    await tester.pumpAndSettle();
    expect(find.text('Last Week Expense Entry'), findsOneWidget);
    expect(find.text('Today Expense Entry'), findsNothing);

    // Switch filter to Today -> only Today Expense Entry
    await tester.ensureVisible(find.text('Today'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Today'));
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('Today Expense Entry').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Today Expense Entry'), findsOneWidget);
    expect(find.text('Last Week Expense Entry'), findsNothing);
  });

  testWidgets('DashboardScreen removes Last 7 Days and shows Mon-Sun Last Week and Custom Range',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      db = await DatabaseHelper.createInMemoryDatabase();
    });

    tester.view.physicalSize = const Size(412 * 2.5, 915 * 2.5);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: DashboardScreen(onNavigateTab: (_) {}),
      ),
    );
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('OPERATIONAL NET PROFIT').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('Last 7 Days'), findsNothing);
    expect(find.text('Previous Week'), findsNothing);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('This Week'), findsOneWidget);
    expect(find.text('Last Week'), findsOneWidget);
    expect(find.text('Custom Range'), findsOneWidget);

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final thisMonday = today.subtract(Duration(days: today.weekday - 1));
    final lastMonday = thisMonday.subtract(const Duration(days: 7));
    final lastSunday = thisMonday.subtract(const Duration(days: 1));
    final expectedLastWeekRange =
        '${Formatters.displayDate(Formatters.date(lastMonday))} - ${Formatters.displayDate(Formatters.date(lastSunday))}';

    await tester.ensureVisible(find.text('Last Week'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Last Week'));
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text(expectedLastWeekRange).evaluate().isNotEmpty &&
          find.text('OPERATIONAL NET PROFIT').evaluate().isNotEmpty) {
        break;
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text(expectedLastWeekRange), findsOneWidget);
  });

  testWidgets('SalesScreen omits Editing Recorded Sale banner and Reset button when editing',
      (WidgetTester tester) async {
    await tester.runAsync(() async {
      db = await DatabaseHelper.createInMemoryDatabase();
      final products = await ProductService().getProducts();
      final firstProductId = products.first['id'] as int;
      await SalesService().recordDailySales(
        saleDate: Formatters.date(DateTime.now()),
        productQuantities: {firstProductId: 2},
      );
    });

    tester.view.physicalSize = const Size(412 * 2.5, 915 * 2.5);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: const SalesScreen(),
      ),
    );
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('Edit Daily Sales').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('Edit Daily Sales'), findsOneWidget);
    expect(find.textContaining('Editing Recorded Sale'), findsNothing);
    expect(find.text('Reset'), findsNothing);
  });

  testWidgets('PurchasesScreen shows tub mode (250 g / tub) and computes LKR 2.00/g for Butter',
      (WidgetTester tester) async {
    int? butterId;
    await tester.runAsync(() async {
      db = await DatabaseHelper.createInMemoryDatabase();
      final ings = await IngredientService().getIngredients();
      butterId = ings.firstWhere((i) => i['name'] == 'Butter')['id'] as int;
    });

    tester.view.physicalSize = const Size(412 * 2.5, 915 * 2.5);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: PurchasesScreen(
          initialIngredientId: butterId,
          initialQuantity: 1,
        ),
      ),
    );
    await tester.pump();
    for (int i = 0; i < 30; i++) {
      if (find.text('Butter').evaluate().isNotEmpty) break;
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('tubs'), findsOneWidget);
    expect(find.text('g / tub'), findsOneWidget);
    expect(find.text('Quantity (tubs)'), findsOneWidget);
    expect(find.text('Price per Tub'), findsOneWidget);
    expect(find.text('250 g'), findsOneWidget);

    final priceField = find.widgetWithText(TextField, '0.00');
    await tester.ensureVisible(priceField);
    await tester.enterText(priceField, '500');
    await tester.pumpAndSettle();

    expect(find.textContaining('250 g • LKR 2.00/g'), findsOneWidget);
    expect(find.text('LKR 500.00'), findsWidgets);
  });
}
