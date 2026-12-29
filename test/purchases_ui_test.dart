import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:morning_cafe/core/database/database_helper.dart';
import 'package:morning_cafe/core/theme/app_theme.dart';
import 'package:morning_cafe/features/ingredients/data/ingredient_service.dart';
import 'package:morning_cafe/features/inventory/presentation/inventory_screen.dart';
import 'package:morning_cafe/features/inventory/presentation/stock_movements_screen.dart';
import 'package:morning_cafe/features/more/presentation/more_screen.dart';
import 'package:morning_cafe/features/purchases/data/purchase_service.dart';
import 'package:morning_cafe/features/purchases/presentation/purchases_screen.dart';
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
}
