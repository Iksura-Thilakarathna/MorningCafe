import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:morning_cafe/core/database/database_helper.dart';
import 'package:morning_cafe/core/services/auth_service.dart';
import 'package:morning_cafe/core/services/backup_service.dart';
import 'package:morning_cafe/core/services/export_service.dart';
import 'package:morning_cafe/core/services/feedback_service.dart';
import 'package:morning_cafe/core/services/low_stock_alert_service.dart';
import 'package:morning_cafe/features/finance/data/finance_service.dart';
import 'package:morning_cafe/features/income_expense/data/income_expense_service.dart';
import 'package:morning_cafe/features/ingredients/data/ingredient_service.dart';
import 'package:morning_cafe/features/inventory/data/inventory_service.dart';
import 'package:morning_cafe/features/products/data/product_service.dart';
import 'package:morning_cafe/features/purchases/data/purchase_service.dart';
import 'package:morning_cafe/features/recipes/data/recipe_service.dart';
import 'package:morning_cafe/features/sales/data/sales_service.dart';
import 'package:morning_cafe/features/wastage/data/wastage_service.dart';

void main() {
  // Initialize sqflite ffi for desktop/test execution
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Database db;
  late ProductService productService;
  late IngredientService ingredientService;
  late RecipeService recipeService;
  late InventoryService inventoryService;
  late PurchaseService purchaseService;
  late SalesService salesService;
  late WastageService wastageService;
  late IncomeExpenseService incomeExpenseService;
  late FinanceService financeService;
  late BackupService backupService;

  setUp(() async {
    // Fresh in-memory database for each test
    db = await DatabaseHelper.createInMemoryDatabase();
    productService = ProductService();
    ingredientService = IngredientService();
    recipeService = RecipeService();
    inventoryService = InventoryService();
    purchaseService = PurchaseService();
    salesService = SalesService();
    wastageService = WastageService();
    incomeExpenseService = IncomeExpenseService();
    financeService = FinanceService();
    backupService = BackupService();
  });

  tearDown(() async {
    await db.close();
  });

  group('Morning Cafe Business Logic & Financial Integrity Tests', () {
    // -------------------------------------------------------------
    // Test 1: Daily sales revenue calculation
    // -------------------------------------------------------------
    test('1. Daily sales revenue calculation for multiple products', () async {
      // Products seeded:
      // ID 1: Single Sausage Bun @ 120
      // ID 2: Double Sausage Bun @ 150
      // ID 3: Omelette Burger @ 150
      final saleId = await salesService.recordDailySales(
        saleDate: '2026-03-01',
        productQuantities: {
          1: 10, // 10 * 120 = 1200
          2: 10, // 10 * 150 = 1500
          3: 5,  // 5 * 150 = 750
        },
        notes: 'Sunday morning rush',
      );

      final sale = await salesService.getDailySaleById(saleId);
      expect(sale, isNotNull);
      expect(sale!['total_revenue'], equals(3450.0));

      final items = await salesService.getDailySaleItems(saleId);
      final totalUnits = items.fold<int>(0, (sum, i) => sum + (i['quantity_sold'] as int));
      expect(totalUnits, equals(25));

      final allSales = await salesService.getDailySales(
        startDate: '2026-03-01',
        endDate: '2026-03-01',
      );
      expect(allSales.length, equals(1));
      expect(allSales[0]['total_revenue'], equals(3450.0));

      // Financial statement aggregation must match exact sales revenue without join multiplication
      final finReport = await financeService.calculate('2026-03-01', '2026-03-01');
      expect(finReport['sales_revenue'], equals(3450.0));
      expect(finReport['units_sold'], equals(25));
    });

    // -------------------------------------------------------------
    // Test 2: Double sausage bun recipe consumption (2 sausages/bun)
    // -------------------------------------------------------------
    test('2. Double sausage bun recipe consumes exactly 2 sausages per bun', () async {
      final recipe = await recipeService.getRecipeForProduct(2); // Double Sausage Bun
      expect(recipe, isNotNull);
      final version = await recipeService.getActiveRecipeVersion(recipe!['id'] as int);
      final items = await recipeService.getRecipeItems(version!['id'] as int);

      // Find sausage ingredient requirement
      final sausageItem = items.firstWhere(
        (i) => (i['ingredient_name'] as String).toLowerCase().contains('sausage') &&
               !(i['ingredient_name'] as String).toLowerCase().contains('bun'),
      );
      expect(sausageItem['quantity'], equals(2.0));

      // Preview consumption for 15 Double Sausage Buns
      final preview = await salesService.previewRecipeRequirements({2: 15});

      final sausageReq = preview.firstWhere(
        (p) => (p['ingredient_name'] as String).toLowerCase().contains('sausage') &&
               !(p['ingredient_name'] as String).toLowerCase().contains('bun'),
      );
      expect(sausageReq['total_quantity'], equals(30.0)); // 15 buns * 2 = 30 sausages
    });

    // -------------------------------------------------------------
    // Test 2b: Omelette burger recipe consumption (20 grams tomatoes/burger)
    // -------------------------------------------------------------
    test('2b. Omelette burger recipe consumes 20 grams of tomatoes per burger', () async {
      final recipe = await recipeService.getRecipeForProduct(3); // Omelette Burger
      expect(recipe, isNotNull);
      final version = await recipeService.getActiveRecipeVersion(recipe!['id'] as int);
      final items = await recipeService.getRecipeItems(version!['id'] as int);

      final tomatoItem = items.firstWhere(
        (i) => (i['ingredient_name'] as String).toLowerCase().contains('tomato') &&
               !(i['ingredient_name'] as String).toLowerCase().contains('sauce'),
      );
      expect(tomatoItem['quantity'], equals(20.0));
      expect(tomatoItem['unit'], equals('grams'));

      // Preview consumption for 10 Omelette Burgers
      final preview = await salesService.previewRecipeRequirements({3: 10});
      final tomatoReq = preview.firstWhere(
        (p) => (p['ingredient_name'] as String).toLowerCase().contains('tomato') &&
               !(p['ingredient_name'] as String).toLowerCase().contains('sauce'),
      );
      expect(tomatoReq['total_quantity'], equals(200.0)); // 10 burgers * 20g = 200 grams
    });

    // -------------------------------------------------------------
    // Test 2c: Tomato purchase with unit conversion into grams
    // -------------------------------------------------------------
    test('2c. Tomato purchase in kg converts to grams in stock batches accurately', () async {
      // Find Tomatoes ingredient (excluding tomato sauce)
      final ingredients = await ingredientService.getIngredients();
      final tomato = ingredients.firstWhere(
        (i) => (i['name'] as String).toLowerCase().contains('tomato') &&
               !(i['name'] as String).toLowerCase().contains('sauce'),
      );
      final tomatoId = tomato['id'] as int;
      final today = DateTime.now().toIso8601String().substring(0, 10);

      // Purchase 2 kg of tomatoes for LKR 400 (conversion multiplier: 1000 grams / kg)
      final purchaseId = await purchaseService.createPurchase(
        referenceNo: 'TEST-PUR-TOMATO-1',
        purchaseDate: today,
        items: [
          {
            'ingredient_id': tomatoId,
            'package_quantity': 2.0,
            'package_unit': 'kg',
            'total_cost': 400.0,
            'usable_duration_days': 3,
          }
        ],
      );
      expect(purchaseId, isPositive);

      // Usable stock should be 2 kg * 1000 grams = 2000 grams
      final usable = await inventoryService.getUsableStock(tomatoId, today);
      expect(usable, equals(2000.0));

      // Batch valuation should be LKR 400.00 (unit cost LKR 0.20 per gram)
      final batches = await inventoryService.getStockBatches(ingredientId: tomatoId);
      expect(batches.length, equals(1));
      expect(batches.first['remaining_quantity'], equals(2000.0));
      expect((batches.first['unit_cost'] as num).toDouble(), closeTo(0.20, 0.01));
    });

    // -------------------------------------------------------------
    // Test 2d: Per-quantity price purchase calculation for buns & eggs
    // -------------------------------------------------------------
    test('2d. Per-quantity price purchase calculation for sausage buns, eggs, and burger buns', () async {
      final ingredients = await ingredientService.getIngredients();
      final sausageBun = ingredients.firstWhere((i) => (i['name'] as String).toLowerCase().contains('sausage bun'));
      final burgerBun = ingredients.firstWhere((i) => (i['name'] as String).toLowerCase().contains('burger bun'));
      final egg = ingredients.firstWhere((i) => (i['name'] as String).toLowerCase() == 'eggs');

      final today = DateTime.now().toIso8601String().substring(0, 10);

      // 50 sausage buns @ 25 = 1,250
      // 40 eggs @ 38 = 1,520
      // 30 burger buns @ 30 = 900
      // Total = 3,670
      final purchaseId = await purchaseService.createPurchase(
        referenceNo: 'TEST-PUR-BUNS-EGGS',
        purchaseDate: today,
        items: [
          {
            'ingredient_id': sausageBun['id'],
            'package_quantity': 50.0,
            'package_unit': 'pieces',
            'total_cost': 50.0 * 25.0, // calculated via per-unit price
            'usable_duration_days': 3,
          },
          {
            'ingredient_id': egg['id'],
            'package_quantity': 40.0,
            'package_unit': 'pieces',
            'total_cost': 40.0 * 38.0, // calculated via per-unit price
            'usable_duration_days': 7,
          },
          {
            'ingredient_id': burgerBun['id'],
            'package_quantity': 30.0,
            'package_unit': 'pieces',
            'total_cost': 30.0 * 30.0, // calculated via per-unit price
            'usable_duration_days': 3,
          },
        ],
      );

      final purchase = await purchaseService.getPurchaseById(purchaseId);
      expect(purchase!['total_amount'], equals(3670.0));

      final sausageBatches = await inventoryService.getStockBatches(ingredientId: sausageBun['id'] as int);
      expect(sausageBatches.first['unit_cost'], equals(25.0));

      final eggBatches = await inventoryService.getStockBatches(ingredientId: egg['id'] as int);
      expect(eggBatches.first['unit_cost'], equals(38.0));

      final burgerBatches = await inventoryService.getStockBatches(ingredientId: burgerBun['id'] as int);
      expect(burgerBatches.first['unit_cost'], equals(30.0));
    });

    // -------------------------------------------------------------
    // Test 2e: Paper serviettes bundle conversion (100 pcs bundle)
    // -------------------------------------------------------------
    test('2e. Paper serviettes bundle conversion: 1 bundle converts to 100 pieces in inventory', () async {
      final ingredients = await ingredientService.getIngredients();
      final serviet = ingredients.firstWhere((i) => (i['name'] as String).toLowerCase().contains('serviet'));
      final servietId = serviet['id'] as int;
      final today = DateTime.now().toIso8601String().substring(0, 10);

      // Purchase 2 bundles of paper serviettes for LKR 500 (conversion multiplier: 100 pieces / bundle)
      final purchaseId = await purchaseService.createPurchase(
        referenceNo: 'TEST-PUR-SERVIET-1',
        purchaseDate: today,
        items: [
          {
            'ingredient_id': servietId,
            'package_quantity': 2.0,
            'package_unit': 'bundle',
            'total_cost': 500.0,
            'usable_duration_days': null,
          }
        ],
      );
      expect(purchaseId, isPositive);

      // Usable stock should be 2 bundles * 100 pieces = 200 pieces
      final usable = await inventoryService.getUsableStock(servietId, today);
      expect(usable, equals(200.0));

      // Batch valuation should be LKR 500.00 (unit cost LKR 2.50 per piece)
      final batches = await inventoryService.getStockBatches(ingredientId: servietId);
      expect(batches.length, equals(1));
      expect(batches.first['remaining_quantity'], equals(200.0));
      expect((batches.first['unit_cost'] as num).toDouble(), closeTo(2.50, 0.01));
    });

    // -------------------------------------------------------------
    // Test 2f: Salad leaves in grams (Omelette Burger only; sausage buns excluded)
    // -------------------------------------------------------------
    test('2f. Salad leaves in grams: excluded from sausage buns, 10 grams per Omelette Burger, and 1 kg converts to 1000 grams', () async {
      // Single Sausage Bun & Double Sausage Bun must NOT include Salad Leaves
      for (final pid in [1, 2]) {
        final r = await recipeService.getRecipeForProduct(pid);
        final v = await recipeService.getActiveRecipeVersion(r!['id'] as int);
        final items = await recipeService.getRecipeItems(v!['id'] as int);
        expect(
          items.any((i) => (i['ingredient_name'] as String).toLowerCase().contains('salad')),
          isFalse,
        );
      }

      // Omelette Burger includes 10 grams of Salad Leaves
      final recipe = await recipeService.getRecipeForProduct(3);
      expect(recipe, isNotNull);
      final version = await recipeService.getActiveRecipeVersion(recipe!['id'] as int);
      final items = await recipeService.getRecipeItems(version!['id'] as int);

      final saladItem = items.firstWhere(
        (i) => (i['ingredient_name'] as String).toLowerCase().contains('salad'),
      );
      expect(saladItem['quantity'], equals(10.0));
      expect(saladItem['unit'], equals('grams'));

      // Test kg conversion in purchases
      final ingredients = await ingredientService.getIngredients();
      final salad = ingredients.firstWhere((i) => (i['name'] as String).toLowerCase().contains('salad'));
      final saladId = salad['id'] as int;
      final today = DateTime.now().toIso8601String().substring(0, 10);

      // Purchase 1.5 kg of salad leaves for LKR 600 (conversion multiplier: 1000 grams / kg)
      final purchaseId = await purchaseService.createPurchase(
        referenceNo: 'TEST-PUR-SALAD-1',
        purchaseDate: today,
        items: [
          {
            'ingredient_id': saladId,
            'package_quantity': 1.5,
            'package_unit': 'kg',
            'total_cost': 600.0,
            'usable_duration_days': 2,
          }
        ],
      );
      expect(purchaseId, isPositive);

      // Usable stock should be 1.5 kg * 1000 grams = 1500 grams
      final usable = await inventoryService.getUsableStock(saladId, today);
      expect(usable, equals(1500.0));

      final batches = await inventoryService.getStockBatches(ingredientId: saladId);
      expect(batches.length, equals(1));
      expect(batches.first['remaining_quantity'], equals(1500.0));
      expect((batches.first['unit_cost'] as num).toDouble(), closeTo(0.40, 0.01));
    });

    // -------------------------------------------------------------
    // Test 3: FIFO inventory costing (50@20, 30@22; consume 60 -> 1220)
    // -------------------------------------------------------------
    test('3. FIFO inventory costing: 50 @ 20, 30 @ 22; consume 60 -> cost 1,220, rem qty 20, rem val 440', () async {
      // Create ingredient
      final ingId = await ingredientService.createIngredient(
        name: 'FIFO Test Sausage',
        measurementUnit: 'pcs',
        minStockLevel: 10,
      );

      // Batch 1: 50 pcs @ LKR 20.00
      await inventoryService.recordOpeningStock(
        ingredientId: ingId,
        quantity: 50,
        unitCost: 20.00,
        date: '2026-03-01',
      );

      // Batch 2: 30 pcs @ LKR 22.00
      await inventoryService.recordOpeningStock(
        ingredientId: ingId,
        quantity: 30,
        unitCost: 22.00,
        date: '2026-03-02',
      );

      // Consume 60 pcs
      final cost = await inventoryService.consumeStockFIFO(
        ingredientId: ingId,
        requiredQuantity: 60,
        transactionType: 'production_sales',
        referenceId: 999,
        transactionDate: '2026-03-03',
      );

      // Expected cost: (50 * 20) + (10 * 22) = 1,000 + 220 = 1,220.00
      expect(cost, equals(1220.00));

      // Remaining stock: 20 pcs in Batch 2 @ 22.00 = 440.00
      final usableQty = await inventoryService.getUsableStock(ingId);
      expect(usableQty, equals(20.0));

      final batches = await inventoryService.getBatchDetails(ingId);
      expect(batches.length, equals(2));
      expect(batches[0]['remaining_quantity'], equals(0.0));
      expect(batches[1]['remaining_quantity'], equals(20.0));

      final remVal = (batches[1]['remaining_quantity'] as num).toDouble() * (batches[1]['unit_cost'] as num).toDouble();
      expect(remVal, equals(440.00));
    });

    // -------------------------------------------------------------
    // Test 4: Weekly net profit formula (21900 + 500 - 8000 - 400 - 1500 = 12500)
    // -------------------------------------------------------------
    test('4. Weekly net profit formula: Sales 21,900, Addl Income 500, COGS 8,000, Wastage 400, Exp 1,500 -> 12,500', () async {
      const sDate = '2026-03-01';
      const eDate = '2026-03-07';

      // 1. Sales: 21,900
      await db.insert('daily_sales', {
        'sale_date': sDate,
        'total_revenue': 21900.0,
        'total_cogs': 8000.0,
        'notes': 'Test sales',
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      });

      // 2. Additional Income: 500
      await incomeExpenseService.recordIncome(
        category: 'Catering / Bulk Order',
        amount: 500.0,
        incomeDate: '2026-03-02',
        paymentMethod: 'cash',
        isReceived: true,
      );

      // 3. Wastage: 400
      final ingId = await ingredientService.createIngredient(
        name: 'Profit Test Ingredient',
        measurementUnit: 'pcs',
      );
      await inventoryService.recordOpeningStock(
        ingredientId: ingId,
        quantity: 50,
        unitCost: 20.0,
        date: sDate,
      );
      await wastageService.recordWastage(
        ingredientId: ingId,
        quantity: 20.0,
        reason: 'expired',
        wastageDate: '2026-03-04',
      );

      // 4. Additional Expenses: 1,500
      await incomeExpenseService.recordExpense(
        category: 'Gas / Fuel',
        amount: 1500.0,
        expenseDate: '2026-03-05',
        paymentMethod: 'cash',
        isPaid: true,
      );

      final profitData = await financeService.calculateWeeklyNetProfit(
        startDate: sDate,
        endDate: eDate,
      );

      expect(profitData['sales_revenue'], equals(21900.0));
      expect(profitData['additional_income'], equals(500.0));
      expect(profitData['cogs'], equals(8000.0));
      expect(profitData['wastage_cost'], equals(400.0));
      expect(profitData['operating_expenses'], equals(1500.0));
      expect(profitData['net_profit'], equals(12500.0));
    });

    // -------------------------------------------------------------
    // Test 5: Remaining stock calculation
    // -------------------------------------------------------------
    test('5. Remaining stock calculation (Opening 100 + Purchase 50 - Usage 40 - Wastage 10 = 100)', () async {
      final ingId = await ingredientService.createIngredient(
        name: 'Remaining Stock Bread',
        measurementUnit: 'pcs',
      );

      // Opening stock: 100 pcs
      await inventoryService.recordOpeningStock(
        ingredientId: ingId,
        quantity: 100,
        unitCost: 10.0,
        date: '2026-03-01',
      );

      // Purchase: 50 pcs
      await purchaseService.recordPurchase(
        supplierName: 'Baker Supplier',
        invoiceNumber: 'INV-100',
        purchaseDate: '2026-03-02',
        paymentStatus: 'paid',
        items: [
          {'ingredient_id': ingId, 'quantity': 50.0, 'unit_price': 12.0, 'unit': 'pcs'},
        ],
      );

      // Usage: 40 pcs
      await inventoryService.consumeStockFIFO(
        ingredientId: ingId,
        requiredQuantity: 40.0,
        transactionType: 'production_sales',
        referenceId: 1,
        transactionDate: '2026-03-03',
      );

      // Wastage: 10 pcs
      await wastageService.recordWastage(
        ingredientId: ingId,
        quantity: 10.0,
        reason: 'spoiled',
        wastageDate: '2026-03-04',
      );

      final currentStock = await inventoryService.getUsableStock(ingId);
      // 100 + 50 - 40 - 10 = 100
      expect(currentStock, equals(100.0));
    });

    // -------------------------------------------------------------
    // Test 6: Stock wastage deduction without double counting
    // -------------------------------------------------------------
    test('6. Stock wastage deduction without double counting', () async {
      final ingId = await ingredientService.createIngredient(
        name: 'Wastage Test Patty',
        measurementUnit: 'pcs',
      );

      await inventoryService.recordOpeningStock(
        ingredientId: ingId,
        quantity: 20,
        unitCost: 50.0,
        date: '2026-03-01',
      );

      // Record wastage of 5 units = LKR 250
      await wastageService.recordWastage(
        ingredientId: ingId,
        quantity: 5,
        reason: 'dropped',
        wastageDate: '2026-03-02',
      );

      // Remaining stock should now be 15
      final usable = await inventoryService.getUsableStock(ingId);
      expect(usable, equals(15.0));

      // Financial statement check: wastage is 250, COGS is 0
      final stmt = await financeService.calculateFinancialStatement(
        startDate: '2026-03-01',
        endDate: '2026-03-07',
      );
      expect(stmt['cogs'], equals(0.0));
      expect(stmt['wastage_cost'], equals(250.0));
      expect(stmt['net_profit'], equals(-250.0));
    });

    // -------------------------------------------------------------
    // Test 7: Opening stock capitalization without expense distortion
    // -------------------------------------------------------------
    test('7. Opening stock capitalization without expense distortion', () async {
      final ingId = await ingredientService.createIngredient(
        name: 'Capitalization Oil',
        measurementUnit: 'l',
      );

      // Record 10 Liters @ 800 = 8,000 LKR asset
      await inventoryService.recordOpeningStock(
        ingredientId: ingId,
        quantity: 10,
        unitCost: 800.0,
        date: '2026-03-01',
      );

      final stmt = await financeService.calculateFinancialStatement(
        startDate: '2026-03-01',
        endDate: '2026-03-07',
      );

      // Opening stock should NOT be recorded as purchases or operating expenses
      expect(stmt['total_purchases'], equals(0.0));
      expect(stmt['operating_expenses'], equals(0.0));
      expect(stmt['cogs'], equals(0.0));
      expect(stmt['net_profit'], equals(0.0));

      // Valuation should be 8,000
      final val = await inventoryService.getTotalInventoryValuation();
      expect(val, equals(8000.0));
    });

    // -------------------------------------------------------------
    // Test 8: Historical selling price preservation across price updates
    // -------------------------------------------------------------
    test('8. Historical selling price preservation across price updates', () async {
      // 1. Initial price of Single Sausage Bun is 120. Record sale.
      await salesService.recordDailySales(
        saleDate: '2026-03-01',
        productQuantities: {
          1: 10, // 10 * 120 = 1200
        },
      );

      // 2. Change product price from 120 to 140
      await productService.updateProduct(
        id: 1,
        name: 'Single Sausage Bun',
        description: 'New price',
        newPrice: 140.0,
      );

      // 3. Verify price history has been recorded
      final history = await productService.getPriceHistory(1);
      expect(history.length, equals(2));
      expect(history[0]['old_price'], equals(120.0));
      expect(history[0]['new_price'], equals(140.0));

      // 4. Verify past sale was NOT modified
      final sales = await salesService.getDailySales(startDate: '2026-03-01', endDate: '2026-03-01');
      expect(sales.length, equals(1));
      expect(sales[0]['total_revenue'], equals(1200.0));
    });

    // -------------------------------------------------------------
    // Test 9: Historical recipe version preservation across updates
    // -------------------------------------------------------------
    test('9. Historical recipe version preservation across recipe updates', () async {
      // Product 1 initial recipe
      final recipe = await recipeService.getRecipeForProduct(1);
      expect(recipe, isNotNull);
      final recipeId = recipe!['id'] as int;

      final v1Version = await recipeService.getActiveRecipeVersion(recipeId, '2026-03-01');
      expect(v1Version!['version_number'], equals(1));

      // Create Version 2 effective 2026-03-05
      final v1Items = await recipeService.getRecipeItems(v1Version['id'] as int);
      final v2Items = v1Items.map((it) {
        return {
          'ingredient_id': it['ingredient_id'],
          'quantity': (it['quantity'] as num).toDouble() * 2,
          'unit': it['unit'],
        };
      }).toList();

      final v2VersionId = await recipeService.createNewRecipeVersion(
        recipeId: recipeId,
        effectiveFrom: '2026-03-05',
        notes: 'Double portions version',
        items: v2Items,
      );
      expect(v2VersionId, isPositive);

      // Verify effective date routing:
      // On 2026-03-02: returns V1
      final v1Check = await recipeService.getActiveRecipeVersion(recipeId, '2026-03-02');
      expect(v1Check!['version_number'], equals(1));

      // On 2026-03-06: returns V2
      final v2Check = await recipeService.getActiveRecipeVersion(recipeId, '2026-03-06');
      expect(v2Check!['version_number'], equals(2));
    });

    // -------------------------------------------------------------
    // Test 10: Late expense entry captured on transaction date
    // -------------------------------------------------------------
    test('10. Late expense entry captured on transaction date, not entry date', () async {
      // Incurred on 2026-03-02 (Week 1), recorded with expenseDate: '2026-03-02'
      await incomeExpenseService.recordExpense(
        category: 'Maintenance & Repairs',
        amount: 2500.0,
        expenseDate: '2026-03-02',
        notes: 'Recorded late',
      );

      // Report for Week 1 (2026-03-01 to 2026-03-07)
      final week1 = await financeService.calculateWeeklyNetProfit(
        startDate: '2026-03-01',
        endDate: '2026-03-07',
      );
      expect(week1['operating_expenses'], equals(2500.0));

      // Report for Week 2 (2026-03-08 to 2026-03-14)
      final week2 = await financeService.calculateWeeklyNetProfit(
        startDate: '2026-03-08',
        endDate: '2026-03-14',
      );
      expect(week2['operating_expenses'], equals(0.0));
    });

    // -------------------------------------------------------------
    // Test 11: Duplicate daily sales prevention
    // -------------------------------------------------------------
    test('11. Duplicate daily sales prevention and safe editing', () async {
      // Record initial sale for 2026-03-01
      final saleId = await salesService.recordDailySales(
        saleDate: '2026-03-01',
        productQuantities: {1: 10},
      );

      // Attempting to record duplicate sale on same date throws StateError
      expect(
        () async => await salesService.recordDailySales(
          saleDate: '2026-03-01',
          productQuantities: {1: 15},
        ),
        throwsA(isA<StateError>()),
      );

      // Safe editing updates cleanly
      await salesService.editDailySales(
        saleId: saleId,
        productQuantities: {1: 15},
      );

      final sale = await salesService.getDailySaleById(saleId);
      expect(sale!['total_revenue'], equals(15 * 120.0));
    });

    // -------------------------------------------------------------
    // Test 12: Zero sales report without division-by-zero
    // -------------------------------------------------------------
    test('12. Zero sales report without division-by-zero or crash', () async {
      final stmt = await financeService.calculateFinancialStatement(
        startDate: '2026-03-01',
        endDate: '2026-03-07',
      );

      expect(stmt['sales_revenue'], equals(0.0));
      expect(stmt['gross_profit'], equals(0.0));
      expect(stmt['net_profit'], equals(0.0));
      expect(stmt['profit_margin'], equals(0.0));
      expect(stmt['cogs'], equals(0.0));
      expect(stmt['wastage_cost'], equals(0.0));
    });

    // -------------------------------------------------------------
    // Test 13: Inventory asset valuation reconciliation
    // -------------------------------------------------------------
    test('13. Inventory asset valuation reconciliation (Opening + Purchases - COGS - Wastage = Closing)', () async {
      final ingId = await ingredientService.createIngredient(
        name: 'Reconciliation Sauce',
        measurementUnit: 'ml',
      );

      // Opening: 1000 ml @ 0.50 = 500
      await inventoryService.recordOpeningStock(
        ingredientId: ingId,
        quantity: 1000,
        unitCost: 0.50,
        date: '2026-03-01',
      );

      // Purchase: 2000 ml @ 0.60 = 1200
      await purchaseService.recordPurchase(
        supplierName: 'Sauce Co',
        invoiceNumber: 'INV-S1',
        purchaseDate: '2026-03-02',
        paymentStatus: 'paid',
        items: [
          {'ingredient_id': ingId, 'quantity': 2000.0, 'unit_price': 0.60, 'unit': 'ml'},
        ],
      );

      // COGS (consume 1200 ml): 1000 @ 0.50 + 200 @ 0.60 = 500 + 120 = 620
      final cogs = await inventoryService.consumeStockFIFO(
        ingredientId: ingId,
        requiredQuantity: 1200,
        transactionType: 'production_sales',
        referenceId: 10,
        transactionDate: '2026-03-03',
      );
      expect(cogs, equals(620.0));

      // Wastage (waste 100 ml from second batch): 100 @ 0.60 = 60
      await wastageService.recordWastage(
        ingredientId: ingId,
        quantity: 100,
        reason: 'spill',
        wastageDate: '2026-03-04',
      );

      // Remaining stock should be: 3000 - 1200 - 100 = 1700 ml @ 0.60 = 1020
      final usable = await inventoryService.getUsableStock(ingId);
      expect(usable, equals(1700.0));

      final batches = await inventoryService.getBatchDetails(ingId);
      final itemVal = batches.fold<double>(0.0, (sum, b) => sum + (b['remaining_quantity'] as num).toDouble() * (b['unit_cost'] as num).toDouble());
      expect(itemVal, equals(1020.0));

      // Mathematical balance:
      // Opening (500) + Purchases (1200) - COGS (620) - Wastage (60) = 1020.0
      const opening = 500.0;
      const purchases = 1200.0;
      const wastage = 60.0;
      final expectedClosing = opening + purchases - cogs - wastage;
      expect(itemVal, equals(expectedClosing));
    });

    // -------------------------------------------------------------
    // Test 14: Expired stock exclusion from production allocation
    // -------------------------------------------------------------
    test('14. Expired stock exclusion from production allocation', () async {
      final ingId = await ingredientService.createIngredient(
        name: 'Perishable Leaf',
        measurementUnit: 'g',
        defaultUsableDays: 1,
      );

      // Batch 1: Expired yesterday
      await inventoryService.recordOpeningStock(
        ingredientId: ingId,
        quantity: 100,
        unitCost: 1.0,
        date: '2026-03-01',
        usableDurationDays: 1,
      );

      // Mark batch 1 expired
      await db.update(
        'stock_batches',
        {'status': 'expired', 'usable_end_date': '2026-03-02'},
        where: 'ingredient_id = ?',
        whereArgs: [ingId],
      );

      // Batch 2: Fresh today (100 units @ 1.50)
      await db.insert('stock_batches', {
        'batch_code': 'FRESH-1',
        'ingredient_id': ingId,
        'source_type': 'purchase',
        'purchase_date': '2026-03-06',
        'initial_quantity': 100.0,
        'remaining_quantity': 100.0,
        'unit_cost': 1.50,
        'usable_end_date': '2026-03-10',
        'status': 'active',
        'created_at': '2026-03-06',
        'updated_at': '2026-03-06',
      });

      // Usable stock should be 100, excluding the 100 expired units
      final usable = await inventoryService.getUsableStock(ingId, '2026-03-06');
      expect(usable, equals(100.0));

      // Consume 20 units - MUST allocate from fresh batch @ 1.50 = 30.0
      final consumedCost = await inventoryService.consumeStockFIFO(
        ingredientId: ingId,
        requiredQuantity: 20,
        transactionType: 'production_sales',
        referenceId: 5,
        transactionDate: '2026-03-06',
      );
      expect(consumedCost, equals(30.0));
    });

    // -------------------------------------------------------------
    // Test 15: Purchase cancellation/reversal
    // -------------------------------------------------------------
    test('15. Purchase cancellation/reversal restores inventory accurately', () async {
      final ingId = await ingredientService.createIngredient(
        name: 'Cancel Test Egg',
        measurementUnit: 'pcs',
      );

      // Purchase 50 eggs
      final purchaseId = await purchaseService.recordPurchase(
        supplierName: 'Poultry Farm',
        invoiceNumber: 'INV-PF1',
        purchaseDate: '2026-03-01',
        paymentStatus: 'paid',
        items: [
          {'ingredient_id': ingId, 'quantity': 50.0, 'unit_price': 35.0, 'unit': 'pcs'},
        ],
      );

      expect(await inventoryService.getUsableStock(ingId), equals(50.0));

      // Cancel the purchase
      await purchaseService.cancelPurchase(purchaseId, 'Wrong delivery item');

      // Usable stock must now be 0
      expect(await inventoryService.getUsableStock(ingId), equals(0.0));

      // Check purchase status is cancelled
      final p = await purchaseService.getPurchaseById(purchaseId);
      expect(p!['status'], equals('cancelled'));
    });

    // -------------------------------------------------------------
    // Test 16: Sales edit/correction reconciliation
    // -------------------------------------------------------------
    test('16. Sales cancellation restores consumed inventory', () async {
      // Initial stock of Single Sausage Bun ingredient (sausage)
      final bunIng = await ingredientService.getIngredients();
      final sausageIng = bunIng.firstWhere((i) => i['name'] == 'Sausages');
      final sausageId = sausageIng['id'] as int;

      await inventoryService.recordOpeningStock(
        ingredientId: sausageId,
        quantity: 50,
        unitCost: 25.0,
        date: '2026-03-01',
      );

      // Record sale of 10 Single Sausage Buns (consumes 10 sausages)
      final saleId = await salesService.recordDailySales(
        saleDate: '2026-03-01',
        productQuantities: {1: 10},
      );

      expect(await inventoryService.getUsableStock(sausageId), equals(40.0));

      // Cancel the sale
      await salesService.cancelSale(saleId, 'Customer order returned');

      // Sausages must be restored back to 50
      expect(await inventoryService.getUsableStock(sausageId), equals(50.0));
    });

    // -------------------------------------------------------------
    // Test 17: Physical stock reconciliation (shortage vs surplus)
    // -------------------------------------------------------------
    test('17. Physical stock reconciliation: shortage logs adjustment, surplus adds batch', () async {
      final ingId = await ingredientService.createIngredient(
        name: 'Reconciliation Mayo',
        measurementUnit: 'g',
      );

      await inventoryService.recordOpeningStock(
        ingredientId: ingId,
        quantity: 500,
        unitCost: 1.0,
        date: '2026-03-01',
      );

      // Case A: Shortage (System: 500, Physical: 480 -> -20)
      await inventoryService.performStockReconciliation(
        countDate: '2026-03-02',
        counts: [
          {'ingredient_id': ingId, 'physical_quantity': 480.0},
        ],
        notes: 'End of week count',
      );

      expect(await inventoryService.getUsableStock(ingId), equals(480.0));

      // Case B: Surplus (System: 480, Physical: 520 -> +40)
      await inventoryService.performStockReconciliation(
        countDate: '2026-03-03',
        counts: [
          {'ingredient_id': ingId, 'physical_quantity': 520.0},
        ],
        notes: 'Found extra pack',
      );

      expect(await inventoryService.getUsableStock(ingId), equals(520.0));
    });

    // -------------------------------------------------------------
    // Test 18: Additional income aggregation
    // -------------------------------------------------------------
    test('18. Additional income aggregation by date range without duplication', () async {
      await incomeExpenseService.recordIncome(
        category: 'Event Stall Advance',
        amount: 3000.0,
        incomeDate: '2026-03-01',
        paymentMethod: 'bank_transfer',
        isReceived: true,
      );

      await incomeExpenseService.recordIncome(
        category: 'Scrap Packaging Sale',
        amount: 500.0,
        incomeDate: '2026-03-05',
        paymentMethod: 'cash',
        isReceived: true,
      );

      // Different period income
      await incomeExpenseService.recordIncome(
        category: 'April Booking',
        amount: 2000.0,
        incomeDate: '2026-04-01',
        paymentMethod: 'cash',
        isReceived: true,
      );

      final list = await incomeExpenseService.getIncomeList(
        startDate: '2026-03-01',
        endDate: '2026-03-07',
      );

      expect(list.length, equals(2));
      final total = list.fold<double>(0.0, (sum, i) => sum + (i['amount'] as num).toDouble());
      expect(total, equals(3500.0));
    });

    // -------------------------------------------------------------
    // Test 19: Cash Flow vs Net Profit distinction
    // -------------------------------------------------------------
    test('19. Cash Flow vs Net Profit distinction (Cash Out vs Inventory Accrual)', () async {
      const sDate = '2026-03-01';
      const eDate = '2026-03-07';

      final ingId = await ingredientService.createIngredient(
        name: 'Cash Flow Ingredient',
        measurementUnit: 'pcs',
      );

      // 1. Purchase 10,000 LKR of stock with CASH
      await purchaseService.recordPurchase(
        supplierName: 'Wholesaler',
        invoiceNumber: 'INV-CF1',
        purchaseDate: sDate,
        paymentStatus: 'paid',
        paymentMethod: 'cash',
        items: [
          {'ingredient_id': ingId, 'quantity': 100.0, 'unit_price': 100.0, 'unit': 'pcs'},
        ],
      );

      // 2. Sales of 3,000 LKR (cash)
      await db.insert('daily_sales', {
        'sale_date': sDate,
        'total_revenue': 3000.0,
        'total_cogs': 1000.0,
        'created_at': DateTime.now().toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
      });

      // Net Profit (Accrual): Sales (3,000) - COGS (1,000) = +2,000
      final profit = await financeService.calculateWeeklyNetProfit(
        startDate: sDate,
        endDate: eDate,
      );
      expect(profit['net_profit'], equals(2000.0));

      // Cash Flow: Cash in (3,000) - Cash out (10,000 purchase) = -7,000
      final cashFlow = await financeService.calculateCashFlow(
        startDate: sDate,
        endDate: eDate,
      );
      expect(cashFlow['cash_in'], equals(3000.0));
      expect(cashFlow['cash_out'], equals(10000.0));
      expect(cashFlow['net_cash_flow'], equals(-7000.0));
    });

    // -------------------------------------------------------------
    // Test 20: Full database backup and restore validation
    // -------------------------------------------------------------
    test('20. Full database backup and restore validation', () async {
      // 1. Create a custom product and ingredient
      final pid = await productService.createProduct(
        name: 'Custom Gourmet Bun',
        sellingPrice: 250.0,
        description: 'Special bun',
      );
      final iid = await ingredientService.createIngredient(
        name: 'Gourmet Cheese',
        measurementUnit: 'g',
      );

      // 2. Generate backup JSON
      final backupJson = await backupService.createBackupJson();
      expect(backupJson, isNotEmpty);

      final Map<String, dynamic> data = jsonDecode(backupJson);
      expect(data.containsKey('tables'), isTrue);
      expect(data['app'], equals('Morning Cafe Business Manager'));

      final tables = data['tables'] as Map<String, dynamic>;
      final productsList = tables['products'] as List<dynamic>;
      expect(productsList.any((p) => p['id'] == pid), isTrue);

      // 3. Restore backup into database
      final restoreSuccess = await backupService.restoreBackupFromJson(backupJson);
      expect(restoreSuccess, isTrue);

      // 4. Verify data survived restoration
      final restoredProduct = await productService.getProductById(pid);
      expect(restoredProduct, isNotNull);
      expect(restoredProduct!['name'], equals('Custom Gourmet Bun'));

      final restoredIngredient = await ingredientService.getIngredientById(iid);
      expect(restoredIngredient, isNotNull);
      expect(restoredIngredient!['name'], equals('Gourmet Cheese'));
    });

    // -------------------------------------------------------------
    // Test 21: Editing recipe notifies listeners and updates daily sales consumption
    // -------------------------------------------------------------
    test('21. Editing recipe immediately updates sales calculations and notifies mounted views', () async {
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final ingredients = await ingredientService.getIngredients();
      final salad = ingredients.firstWhere((i) => (i['name'] as String).toLowerCase().contains('salad'));
      final saladId = salad['id'] as int;

      // Stock up salad leaves and other ingredients via purchase
      await purchaseService.createPurchase(
        referenceNo: 'PUR-RECIPE-SYNC-1',
        purchaseDate: today,
        items: [
          for (final ing in ingredients)
            {
              'ingredient_id': ing['id'],
              'package_quantity': 1000.0,
              'package_unit': ing['measurement_unit'],
              'total_cost': 1000.0,
              'usable_duration_days': 7,
            }
        ],
      );

      // Edit Single Sausage Bun (product id 1): remove Salad Leaves completely
      final singleRecipe = await recipeService.getRecipeForProduct(1);
      final singleVer1 = await recipeService.getActiveRecipeVersion(singleRecipe!['id'] as int, today);
      final singleItemsV1 = await recipeService.getRecipeItems(singleVer1!['id'] as int);
      final singleItemsV2 = singleItemsV1
          .where((it) => it['ingredient_id'] != saladId)
          .map((it) => {
                'ingredient_id': it['ingredient_id'],
                'quantity': it['quantity'],
                'unit': it['unit'],
              })
          .toList();

      final initialRev = RecipeService.recipeChanges.value;
      await recipeService.createNewRecipeVersion(
        recipeId: singleRecipe['id'] as int,
        items: singleItemsV2,
        effectiveFrom: today,
        notes: 'Removed salad leaves from Single Sausage Bun',
      );
      expect(RecipeService.recipeChanges.value, equals(initialRev + 1));

      // Edit Omelette Burger (product id 3): change Salad Leaves from 10g to 5g
      final burgerRecipe = await recipeService.getRecipeForProduct(3);
      final burgerVer1 = await recipeService.getActiveRecipeVersion(burgerRecipe!['id'] as int, today);
      final burgerItemsV1 = await recipeService.getRecipeItems(burgerVer1!['id'] as int);
      final burgerItemsV2 = burgerItemsV1.map((it) {
        final isSalad = it['ingredient_id'] == saladId;
        return {
          'ingredient_id': it['ingredient_id'],
          'quantity': isSalad ? 5.0 : it['quantity'],
          'unit': it['unit'],
        };
      }).toList();

      await recipeService.createNewRecipeVersion(
        recipeId: burgerRecipe['id'] as int,
        items: burgerItemsV2,
        effectiveFrom: today,
        notes: 'Halved salad leaves on Omelette Burger',
      );
      expect(RecipeService.recipeChanges.value, equals(initialRev + 2));

      // Verify calculateTheoreticalUsage reflects edited recipes immediately
      final singleUsage = await recipeService.calculateTheoreticalUsage(
        productId: 1,
        quantitySold: 10,
        saleDate: today,
      );
      expect(singleUsage.any((u) => u['ingredient_id'] == saladId), isFalse);

      final burgerUsage = await recipeService.calculateTheoreticalUsage(
        productId: 3,
        quantitySold: 6,
        saleDate: today,
      );
      final burgerSalad = burgerUsage.firstWhere((u) => u['ingredient_id'] == saladId);
      expect(burgerSalad['total_quantity'], equals(30.0)); // 6 * 5g = 30g

      // Record daily sale: 10 Single Sausage Buns + 6 Omelette Burgers -> only 30g salad consumed (not 160g!)
      final saleId = await salesService.recordDailySales(
        saleDate: today,
        productQuantities: {1: 10, 3: 6},
      );
      final usageRows = await salesService.getIngredientUsageForSale(saleId);
      final recordedSalad = usageRows.firstWhere((u) => u['ingredient_id'] == saladId);
      expect(recordedSalad['theoretical_quantity'], equals(30.0));
      expect(recordedSalad['actual_quantity'], equals(30.0));
    });

    // -------------------------------------------------------------
    // Test 22: User scenario - 10 sausage buns + 6 omelette buns with 50 sausages, 25 eggs, 4 salad (0.5/omelette bun)
    // -------------------------------------------------------------
    test('22. Real scenario verification: 50 sausages, 25 eggs, 4 salad -> sell 10 sausage buns + 6 omelette buns (0.5 salad/omelette)', () async {
      final today = DateTime.now().toIso8601String().substring(0, 10);
      final ingredients = await ingredientService.getIngredients();

      final sausageId = ingredients.firstWhere((i) => i['name'] == 'Sausages')['id'] as int;
      final eggId = ingredients.firstWhere((i) => i['name'] == 'Eggs')['id'] as int;
      final saladId = ingredients.firstWhere((i) => (i['name'] as String).toLowerCase().contains('salad'))['id'] as int;

      // 1. Opening stock before today's sale (sauces deliberately unstocked / ignored)
      // Sausages: 50 @ LKR 25 = 1,250; Eggs: 25 @ LKR 38 = 950; Salad: 4 @ LKR 10 = 40 -> Total = LKR 2,240
      await inventoryService.recordOpeningStock(ingredientId: sausageId, quantity: 50.0, unitCost: 25.0, date: today);
      await inventoryService.recordOpeningStock(ingredientId: eggId, quantity: 25.0, unitCost: 38.0, date: today);
      await inventoryService.recordOpeningStock(ingredientId: saladId, quantity: 4.0, unitCost: 10.0, date: today);

      // 2. Configure recipes:
      // Single Sausage Bun (1): NO salad leaves
      final singleRecipe = await recipeService.getRecipeForProduct(1);
      final singleV1 = await recipeService.getActiveRecipeVersion(singleRecipe!['id'] as int, today);
      final singleItemsV1 = await recipeService.getRecipeItems(singleV1!['id'] as int);
      await recipeService.createNewRecipeVersion(
        recipeId: singleRecipe['id'] as int,
        effectiveFrom: today,
        notes: 'No salad leaves in sausage bun',
        items: singleItemsV1
            .where((it) => it['ingredient_id'] != saladId)
            .map((it) => {'ingredient_id': it['ingredient_id'], 'quantity': it['quantity'], 'unit': it['unit']})
            .toList(),
      );

      // Omelette Burger (3): 0.5 salad leaves per bun
      final burgerRecipe = await recipeService.getRecipeForProduct(3);
      final burgerV1 = await recipeService.getActiveRecipeVersion(burgerRecipe!['id'] as int, today);
      final burgerItemsV1 = await recipeService.getRecipeItems(burgerV1!['id'] as int);
      await recipeService.createNewRecipeVersion(
        recipeId: burgerRecipe['id'] as int,
        effectiveFrom: today,
        notes: '0.5 salad leaves per omelette burger',
        items: burgerItemsV1
            .map((it) => {
                  'ingredient_id': it['ingredient_id'],
                  'quantity': it['ingredient_id'] == saladId ? 0.5 : it['quantity'],
                  'unit': it['unit'],
                })
            .toList(),
      );

      // 3. Record today's sale: 10 Single Sausage Buns + 6 Omelette Burgers
      final saleId = await salesService.recordDailySales(
        saleDate: today,
        productQuantities: {1: 10, 3: 6},
      );
      expect(saleId, isPositive);

      // 4. Verify remaining usable stock:
      // Sausages: 50 - 10 = 40
      // Eggs: 25 - 6 = 19
      // Salad: 4 - (6 * 0.5) = 1.0
      expect(await inventoryService.getUsableStock(sausageId, today), equals(40.0));
      expect(await inventoryService.getUsableStock(eggId, today), equals(19.0));
      expect(await inventoryService.getUsableStock(saladId, today), equals(1.0));

      // 5. Verify financial summary for today
      final summary = await financeService.calculate(today, today);
      // Revenue: 10*120 + 6*150 = 1,200 + 900 = 2,100
      expect(summary['sales_revenue'], equals(2100.0));
      // COGS: 10*25 (sausages) + 6*38 (eggs) + 3*10 (salad) = 250 + 228 + 30 = 508
      expect(summary['cogs'], equals(508.0));
      expect(summary['gross_profit'], equals(1592.0));
      expect(summary['net_profit'], equals(1592.0));
      // Closing stock value: 40*25 + 19*38 + 1*10 = 1,000 + 722 + 10 = 1,732
      expect(summary['closing_inventory_value'], equals(1732.0));
      expect(await inventoryService.getTotalInventoryValuation(), equals(1732.0));
    });

    // -------------------------------------------------------------
    // Test 23: Repeated edits on today & yesterday sales + lock on older dates
    // -------------------------------------------------------------
    test('23. Today & yesterday sales can be edited multiple times without stock drift; older dates are blocked', () async {
      final now = DateTime.now();
      final today = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final yestDt = now.subtract(const Duration(days: 1));
      final yesterday = '${yestDt.year.toString().padLeft(4, '0')}-${yestDt.month.toString().padLeft(2, '0')}-${yestDt.day.toString().padLeft(2, '0')}';
      final twoDaysDt = now.subtract(const Duration(days: 2));
      final twoDaysAgo = '${twoDaysDt.year.toString().padLeft(4, '0')}-${twoDaysDt.month.toString().padLeft(2, '0')}-${twoDaysDt.day.toString().padLeft(2, '0')}';

      expect(SalesService.isEditableSaleDate(today, referenceDate: now), isTrue);
      expect(SalesService.isEditableSaleDate(yesterday, referenceDate: now), isTrue);
      expect(SalesService.isEditableSaleDate(twoDaysAgo, referenceDate: now), isFalse);

      final ingredients = await ingredientService.getIngredients();
      final sausageId = ingredients.firstWhere((i) => i['name'] == 'Sausages')['id'] as int;
      await inventoryService.recordOpeningStock(
        ingredientId: sausageId,
        quantity: 100.0,
        unitCost: 25.0,
        date: twoDaysAgo,
      );

      // Record sale for today (10 single sausage buns -> 10 sausages consumed -> 90 remaining)
      final todaySaleId = await salesService.recordDailySales(
        saleDate: today,
        productQuantities: {1: 10},
      );
      expect(await inventoryService.getUsableStock(sausageId, today), equals(90.0));

      // Edit 1: change to 15 -> 85 sausages remaining
      await salesService.updateDailySales(
        saleId: todaySaleId,
        productQuantities: {1: 15},
        onlyTodayOrYesterday: true,
      );
      expect(await inventoryService.getUsableStock(sausageId, today), equals(85.0));

      // Edit 2 (repeated edit!): change to 12 -> 88 sausages remaining (must NOT double-restore prior edits)
      await salesService.updateDailySales(
        saleId: todaySaleId,
        productQuantities: {1: 12},
        onlyTodayOrYesterday: true,
      );
      expect(await inventoryService.getUsableStock(sausageId, today), equals(88.0));
      final updatedToday = await salesService.getDailySaleByDate(today);
      expect(updatedToday!['total_revenue'], equals(12 * 120.0));

      // Record & edit yesterday's sale -> 88 - 8 = 80 remaining
      final yestSaleId = await salesService.recordDailySales(
        saleDate: yesterday,
        productQuantities: {1: 5},
      );
      await salesService.updateDailySales(
        saleId: yestSaleId,
        productQuantities: {1: 8},
        onlyTodayOrYesterday: true,
      );
      expect(await inventoryService.getUsableStock(sausageId, today), equals(80.0));

      // Older sale (2 days ago) must be blocked when onlyTodayOrYesterday is true
      final oldSaleId = await salesService.recordDailySales(
        saleDate: twoDaysAgo,
        productQuantities: {1: 2},
      );
      expect(
        () async => await salesService.updateDailySales(
          saleId: oldSaleId,
          productQuantities: {1: 4},
          onlyTodayOrYesterday: true,
        ),
        throwsA(isA<StateError>()),
      );
    });

    // -------------------------------------------------------------
    // Test 24: PIN & Fingerprint authentication configuration & verification
    // -------------------------------------------------------------
    test('24. App PIN hashing, verification, removal, and biometric toggle persistence', () async {
      final authService = AuthService();

      // Initially unlocked
      var status = await authService.getAuthStatus();
      expect(status.isLockEnabled, isFalse);
      expect(status.hasPin, isFalse);
      expect(status.biometricEnabled, isFalse);

      // Invalid PIN format rejected
      expect(() => authService.setPin('12'), throwsArgumentError);
      expect(() => authService.setPin('abcd'), throwsArgumentError);

      // Set 4-digit PIN
      await authService.setPin('2580');
      status = await authService.getAuthStatus();
      expect(status.hasPin, isTrue);
      expect(status.isLockEnabled, isTrue);

      // Verify stored hash is not plaintext
      final hashRow = await db.query('app_settings', where: 'key = ?', whereArgs: [AuthService.keyPinHash]);
      expect(hashRow.first['value'], isNot(equals('2580')));

      expect(await authService.verifyPin('2580'), isTrue);
      expect(await authService.verifyPin('0000'), isFalse);

      // Enable biometric lock and disable auto-lock on background
      await authService.setBiometricEnabled(true);
      await authService.setAutoLockOnBackground(false);
      status = await authService.getAuthStatus();
      expect(status.biometricEnabled, isTrue);
      expect(status.autoLockOnBackground, isFalse);

      // Remove PIN cleanly
      await authService.removePin();
      status = await authService.getAuthStatus();
      expect(status.hasPin, isFalse);
      expect(await authService.verifyPin('2580'), isFalse);
      expect(status.isLockEnabled, isTrue); // Biometric still active
    });

    // -------------------------------------------------------------
    // Test 25: Chinese Rolls ready-to-fry stock & 1-to-1 daily sales deduction
    // -------------------------------------------------------------
    test('25. Chinese Rolls catering stock purchase, 1-to-1 daily sales deduction, COGS, and closing stock', () async {
      final products = await productService.getProducts();
      final rollsProd = products.firstWhere((p) => p['name'] == 'Chinese Rolls');
      final rollsProdId = rollsProd['id'] as int;
      expect((rollsProd['selling_price'] as num).toDouble(), equals(120.0));

      final ingredients = await ingredientService.getIngredients();
      final rollsIng = ingredients.firstWhere((i) => i['name'] == 'Chinese Rolls');
      final rollsIngId = rollsIng['id'] as int;
      expect(rollsIng['measurement_unit'], equals('pieces'));

      // Recipe has only 1 ingredient: 1 piece of Chinese Rolls
      final recipe = await recipeService.getRecipeForProduct(rollsProdId);
      expect(recipe, isNotNull);
      final version = await recipeService.getActiveRecipeVersion(recipe!['id'] as int);
      final items = await recipeService.getRecipeItems(version!['id'] as int);
      expect(items.length, equals(1));
      expect(items.first['ingredient_id'], equals(rollsIngId));
      expect((items.first['quantity'] as num).toDouble(), equals(1.0));
      expect(items.first['unit'], equals('pieces'));

      // Purchase 20 catering rolls at LKR 60 each (LKR 1,200 total)
      await purchaseService.recordPurchase(
        supplierName: 'Catering Supplier',
        invoiceNumber: 'INV-ROLL-1',
        purchaseDate: '2026-12-16',
        paymentStatus: 'paid',
        items: [
          {
            'ingredient_id': rollsIngId,
            'quantity': 20.0,
            'unit': 'pieces',
            'unit_price': 60.0,
            'total_cost': 1200.0,
            'usable_duration_days': 3,
          },
        ],
      );
      expect(await inventoryService.getUsableStock(rollsIngId, '2026-12-16'), equals(20.0));

      // Sell 12 Chinese Rolls -> deducts exactly 12 rolls -> 8 left
      await salesService.recordDailySales(
        saleDate: '2026-12-16',
        productQuantities: {rollsProdId: 12},
      );
      expect(await inventoryService.getUsableStock(rollsIngId, '2026-12-16'), equals(8.0));

      // Verify financial calculations (12 * 120 = 1440 revenue, 12 * 60 = 720 COGS, 720 profit, 480 closing stock)
      final summary = await financeService.calculate('2026-12-16', '2026-12-16');
      expect(summary['sales_revenue'], equals(1440.0));
      expect(summary['cogs'], equals(720.0));
      expect(summary['net_profit'], equals(720.0));
      expect(summary['closing_inventory_value'], equals(480.0));
    });

    // -------------------------------------------------------------
    // Test 26: Full end-to-end "all data" financial, FIFO, multi-unit, wastage, reconciliation, period lock & backup audit
    // -------------------------------------------------------------
    test('26. Complete end-to-end calculation audit across all 4 products and all 12 ingredients', () async {
      final prods = await productService.getProducts();
      final ings = await ingredientService.getIngredients();
      int prodId(String name) => prods.firstWhere((p) => p['name'] == name)['id'] as int;
      int ingId(String name) => ings.firstWhere((i) => i['name'] == name)['id'] as int;

      expect(prods.length, greaterThanOrEqualTo(4));
      expect(ings.length, greaterThanOrEqualTo(12));

      final sausageBunsId = ingId('Sausage Buns');
      final burgerBunsId = ingId('Omelette Burger Buns');
      final sausagesId = ingId('Sausages');
      final eggsId = ingId('Eggs');
      final mayoId = ingId('Mayonnaise');
      final sauceId = ingId('Tomato Sauce');
      final saladId = ingId('Salad Leaves');
      final oilId = ingId('Cooking Oil');
      final bagsId = ingId('Packaging Bags');
      final tomatoesId = ingId('Tomatoes');
      final serviettesId = ingId('Paper Serviettes');
      final rollsIngId = ingId('Chinese Rolls');

      // 1. Opening Stock before period (2026-12-10) -> Total = 3,000.00 LKR
      await inventoryService.recordOpeningStock(ingredientId: sausagesId, quantity: 10, unitCost: 20.0, date: '2026-12-10'); // 200
      await inventoryService.recordOpeningStock(ingredientId: mayoId, quantity: 500, unitCost: 1.5, date: '2026-12-10');     // 750
      await inventoryService.recordOpeningStock(ingredientId: sauceId, quantity: 500, unitCost: 1.2, date: '2026-12-10');    // 600
      await inventoryService.recordOpeningStock(ingredientId: oilId, quantity: 1000, unitCost: 1.0, date: '2026-12-10');     // 1000
      await inventoryService.recordOpeningStock(ingredientId: bagsId, quantity: 50, unitCost: 5.0, date: '2026-12-10');      // 250
      await inventoryService.recordOpeningStock(ingredientId: serviettesId, quantity: 100, unitCost: 2.0, date: '2026-12-10'); // 200

      // 2. Paid multi-item purchase (2026-12-11) using pieces, packs, kg, pack->grams -> Total = 5,300.00
      await purchaseService.recordPurchase(
        supplierName: 'Central Wholesale Market',
        invoiceNumber: 'INV-ALL-1',
        purchaseDate: '2026-12-11',
        paymentStatus: 'paid',
        items: [
          {'ingredient_id': sausageBunsId, 'quantity': 30.0, 'unit': 'pieces', 'total_cost': 900.0, 'usable_duration_days': 7},
          {'ingredient_id': burgerBunsId, 'quantity': 20.0, 'unit': 'pieces', 'total_cost': 800.0, 'usable_duration_days': 7},
          {'ingredient_id': sausagesId, 'quantity': 3.0, 'unit': 'pack', 'total_cost': 750.0, 'usable_duration_days': 7}, // 3*10 = 30 pcs @ 25
          {'ingredient_id': eggsId, 'quantity': 20.0, 'unit': 'pieces', 'total_cost': 900.0, 'usable_duration_days': 7},
          {'ingredient_id': saladId, 'quantity': 0.5, 'unit': 'kg', 'total_cost': 200.0, 'usable_duration_days': 7}, // 500g @ 0.40
          {'ingredient_id': tomatoesId, 'quantity': 1.0, 'unit': 'pack', 'total_cost': 250.0, 'usable_duration_days': 7}, // 500g @ 0.50
          {'ingredient_id': rollsIngId, 'quantity': 25.0, 'unit': 'pieces', 'total_cost': 1500.0, 'usable_duration_days': 7}, // 25 pcs @ 60
        ],
      );

      // 3. Pending credit purchase (2026-12-12) using 100-pc bundle + second roll batch -> Total = 900.00
      await purchaseService.recordPurchase(
        supplierName: 'Packaging & Roll Depot',
        invoiceNumber: 'INV-ALL-2',
        purchaseDate: '2026-12-12',
        paymentStatus: 'pending',
        items: [
          {'ingredient_id': serviettesId, 'quantity': 1.0, 'unit': 'bundle', 'total_cost': 250.0}, // 100 pcs @ 2.50
          {'ingredient_id': rollsIngId, 'quantity': 10.0, 'unit': 'pieces', 'total_cost': 650.0, 'usable_duration_days': 7}, // 10 pcs @ 65
        ],
      );

      // 4. Daily Sale across all 4 products (2026-12-12) -> Revenue = 3,750.00, COGS = 2,361.00
      await salesService.recordDailySales(
        saleDate: '2026-12-12',
        productQuantities: {
          prodId('Single Sausage Bun'): 10, // 1,200
          prodId('Double Sausage Bun'): 5,  // 750
          prodId('Omelette Burger'): 4,     // 600
          prodId('Chinese Rolls'): 10,      // 1,200
        },
      );

      // 5. Multi-batch Wastage (2026-12-13): 20 rolls (15 @ 60 + 5 @ 65 = 1,225) + 2 eggs @ 45 (90) = 1,315.00
      await wastageService.recordWastage(
        ingredientId: rollsIngId,
        quantity: 20.0,
        reason: 'Spoiled after fryer batch',
        wastageDate: '2026-12-13',
      );
      await wastageService.recordWastage(
        ingredientId: eggsId,
        quantity: 2.0,
        reason: 'Broken shell',
        wastageDate: '2026-12-13',
      );

      // 6. Physical Stock Count Reconciliation on Packaging Bags (2026-12-14): 50 system vs 46 actual = -4 @ 5 = -20.00
      await inventoryService.performStockReconciliation(
        countDate: '2026-12-14',
        counts: [
          {'ingredient_id': bagsId, 'physical_quantity': 46.0},
        ],
      );

      // 7. Operating Expenses & Additional Income (paid vs pending split, 2026-12-15)
      await incomeExpenseService.recordExpense(category: 'Gas / Fuel', amount: 500.0, expenseDate: '2026-12-15', paymentStatus: 'paid');
      await incomeExpenseService.recordExpense(category: 'Transport', amount: 200.0, expenseDate: '2026-12-15', paymentStatus: 'pending');
      await incomeExpenseService.recordIncome(category: 'Snack Box Order', amount: 1000.0, transactionDate: '2026-12-15', paymentStatus: 'received');
      await incomeExpenseService.recordIncome(category: 'Catering Event', amount: 400.0, transactionDate: '2026-12-15', paymentStatus: 'pending');

      // 8. Verify Stock Balances Across All 12 Ingredients on 2026-12-16
      expect(await inventoryService.getUsableStock(sausageBunsId, '2026-12-16'), closeTo(15.0, 0.001));
      expect(await inventoryService.getUsableStock(burgerBunsId, '2026-12-16'), closeTo(16.0, 0.001));
      expect(await inventoryService.getUsableStock(sausagesId, '2026-12-16'), closeTo(20.0, 0.001));
      expect(await inventoryService.getUsableStock(eggsId, '2026-12-16'), closeTo(14.0, 0.001));
      expect(await inventoryService.getUsableStock(mayoId, '2026-12-16'), closeTo(310.0, 0.001));
      expect(await inventoryService.getUsableStock(sauceId, '2026-12-16'), closeTo(350.0, 0.001));
      expect(await inventoryService.getUsableStock(saladId, '2026-12-16'), closeTo(460.0, 0.001));
      expect(await inventoryService.getUsableStock(oilId, '2026-12-16'), closeTo(1000.0, 0.001));
      expect(await inventoryService.getUsableStock(bagsId, '2026-12-16'), closeTo(46.0, 0.001));
      expect(await inventoryService.getUsableStock(tomatoesId, '2026-12-16'), closeTo(420.0, 0.001));
      expect(await inventoryService.getUsableStock(serviettesId, '2026-12-16'), closeTo(200.0, 0.001));
      expect(await inventoryService.getUsableStock(rollsIngId, '2026-12-16'), closeTo(5.0, 0.001));

      // 9. Verify Full Financial Statement & Cash Flow Reconciliation
      final stmt = await financeService.calculate('2026-12-11', '2026-12-16');
      expect(stmt['sales_revenue'], closeTo(3750.0, 0.001));
      expect(stmt['units_sold'], equals(29));
      expect(stmt['cogs'], closeTo(2361.0, 0.001));
      expect(stmt['gross_profit'], closeTo(1389.0, 0.001));
      expect(stmt['additional_income'], closeTo(1400.0, 0.001));
      expect(stmt['received_additional_income'], closeTo(1000.0, 0.001));
      expect(stmt['wastage_cost'], closeTo(1315.0, 0.001));
      expect(stmt['operating_expenses'], closeTo(700.0, 0.001));
      expect(stmt['paid_operating_expenses'], closeTo(500.0, 0.001));
      expect(stmt['net_profit'], closeTo(774.0, 0.001));

      expect(stmt['total_purchases'], closeTo(6200.0, 0.001));
      expect(stmt['paid_purchases'], closeTo(5300.0, 0.001));
      expect(stmt['cash_inflows'], closeTo(4750.0, 0.001));
      expect(stmt['cash_outflows'], closeTo(5800.0, 0.001));
      expect(stmt['net_cash_flow'], closeTo(-1050.0, 0.001));

      // Opening (3,000) + Purchases (6,200) - COGS (2,361) - Wastage (1,315) - Reconcil (-20) = 5,504.00
      expect(stmt['opening_inventory_value'], closeTo(3000.0, 0.001));
      expect(stmt['closing_inventory_value'], closeTo(5504.0, 0.001));
      expect(await inventoryService.getTotalInventoryValuation(), closeTo(5504.0, 0.001));

      // 10. Period Finalization & Full 23-Table JSON Backup/Restore Verification
      final periodId = await financeService.finalizeReport('2026-12-11', '2026-12-16', 'Full audit pass');
      expect(periodId, isPositive);

      final auth = AuthService();
      await auth.setPin('4829');
      final backupJson = await backupService.createBackupJson();
      await productService.updateProduct(
        id: prodId('Chinese Rolls'),
        name: 'Chinese Rolls',
        newPrice: 999.0,
      );
      await backupService.restoreFromBackup(backupJson);

      final restoredProd = await productService.getProductById(prodId('Chinese Rolls'));
      expect((restoredProd!['selling_price'] as num).toDouble(), equals(120.0));

      final restoredStmt = await financeService.calculate('2026-12-11', '2026-12-16');
      expect(restoredStmt['net_profit'], closeTo(774.0, 0.001));
      expect(await inventoryService.getTotalInventoryValuation(), closeTo(5504.0, 0.001));
      expect(await auth.verifyPin('4829'), isTrue);
    });

    // -------------------------------------------------------------
    // Test 27: Multi-batch wastage spans batches cleanly without stock/movement mismatch
    // -------------------------------------------------------------
    test('27. Multi-batch wastage depletes oldest batch then overflows cleanly to next batch', () async {
      final ings = await ingredientService.getIngredients();
      final rollsId = ings.firstWhere((i) => i['name'] == 'Chinese Rolls')['id'] as int;

      await purchaseService.recordPurchase(
        supplierName: 'Batch 1 Co',
        invoiceNumber: 'B1',
        purchaseDate: '2026-12-01',
        items: [{'ingredient_id': rollsId, 'quantity': 4.0, 'unit': 'pieces', 'total_cost': 200.0}], // @ 50
      );
      await purchaseService.recordPurchase(
        supplierName: 'Batch 2 Co',
        invoiceNumber: 'B2',
        purchaseDate: '2026-12-02',
        items: [{'ingredient_id': rollsId, 'quantity': 6.0, 'unit': 'pieces', 'total_cost': 360.0}], // @ 60
      );

      // Waste 6 rolls -> 4 @ 50 (200) + 2 @ 60 (120) = 320 cost, 4 left @ 60 = 240
      await wastageService.recordWastage(
        ingredientId: rollsId,
        quantity: 6.0,
        reason: 'Damaged',
        wastageDate: '2026-12-03',
      );

      expect(await inventoryService.getUsableStock(rollsId, '2026-12-03'), closeTo(4.0, 0.001));
      expect(await inventoryService.getTotalInventoryValuation(), closeTo(240.0, 0.001));

      final fin = await financeService.calculate('2026-12-01', '2026-12-05');
      expect(fin['wastage_cost'], closeTo(320.0, 0.001));
      expect(fin['closing_inventory_value'], closeTo(240.0, 0.001));
    });

    // -------------------------------------------------------------
    // Test 28: Variable pack sizes for Sausages & Chinese Rolls
    // -------------------------------------------------------------
    test('28. Variable pack size (packs count, price per pack, pieces per pack) works for Sausages and Rolls', () async {
      final ings = await ingredientService.getIngredients();
      final sausagesId = ings.firstWhere((i) => i['name'] == 'Sausages')['id'] as int;
      final rollsId = ings.firstWhere((i) => i['name'] == 'Chinese Rolls')['id'] as int;

      // Chinese Rolls should now have 'pack' unit conversion registered by default
      final rollConvs = await ingredientService.getConversions(rollsId);
      expect(rollConvs.any((c) => c['purchase_unit'] == 'pack'), isTrue);

      // 3 packs of Goldi sausages, 12 pieces per pack @ LKR 389/pack = LKR 1,167 total (36 pieces @ 32.4167 each)
      // + 2 packs of catering Chinese rolls, 15 pieces per pack @ LKR 900/pack = LKR 1,800 total (30 pieces @ 60 each)
      await purchaseService.recordPurchase(
        supplierName: 'Goldi & Catering Depot',
        invoiceNumber: 'INV-PACK-28',
        purchaseDate: '2026-12-17',
        paymentStatus: 'paid',
        items: [
          {
            'ingredient_id': sausagesId,
            'quantity': 3.0,
            'unit': 'pack',
            'pieces_per_pack': 12.0,
            'unit_price': 389.0,
            'usable_duration_days': 7,
          },
          {
            'ingredient_id': rollsId,
            'quantity': 2.0,
            'unit': 'pack',
            'pieces_per_pack': 15.0,
            'unit_price': 900.0,
            'usable_duration_days': 3,
          },
        ],
      );

      expect(await inventoryService.getUsableStock(sausagesId, '2026-12-17'), closeTo(36.0, 0.001));
      expect(await inventoryService.getUsableStock(rollsId, '2026-12-17'), closeTo(30.0, 0.001));

      final sausageBatches = await inventoryService.getBatchDetails(sausagesId);
      expect((sausageBatches.first['unit_cost'] as num).toDouble(), closeTo(1167.0 / 36.0, 0.0001));

      final rollBatches = await inventoryService.getBatchDetails(rollsId);
      expect((rollBatches.first['unit_cost'] as num).toDouble(), closeTo(60.0, 0.0001));

      // Sell 12 Single Sausage Buns (12 sausages = 1 pack = LKR 389.00 COGS) + 10 Chinese Rolls (LKR 600.00 COGS)
      final prods = await productService.getProducts();
      final ssbId = prods.firstWhere((p) => p['name'] == 'Single Sausage Bun')['id'] as int;
      final rollProdId = prods.firstWhere((p) => p['name'] == 'Chinese Rolls')['id'] as int;

      await salesService.recordDailySales(
        saleDate: '2026-12-17',
        productQuantities: {ssbId: 12, rollProdId: 10},
      );

      expect(await inventoryService.getUsableStock(sausagesId, '2026-12-17'), closeTo(24.0, 0.001));
      expect(await inventoryService.getUsableStock(rollsId, '2026-12-17'), closeTo(20.0, 0.001));

      final fin = await financeService.calculate('2026-12-17', '2026-12-17');
      expect(fin['sales_revenue'], closeTo(12 * 120.0 + 10 * 120.0, 0.001)); // 2,640
      expect(fin['cogs'], closeTo(389.0 + 600.0, 0.001)); // 989.00 exact!
    });

    // -------------------------------------------------------------
    // Test 29: Low stock notification & popup detection logic
    // -------------------------------------------------------------
    test('29. Low stock alert service detects ingredients lower than min_stock_level and respects settings toggle', () async {
      final alertService = LowStockAlertService();
      expect(await alertService.isAlertsEnabled(), isTrue);

      final ings = await ingredientService.getIngredients();
      final sausagesId = ings.firstWhere((i) => i['name'] == 'Sausages')['id'] as int; // min_stock_level = 30
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int; // min_stock_level = 20

      // Before any stock batches exist, requireStockHistory filters empty catalog items out
      expect(await alertService.getLowStockIngredients(requireStockHistory: true), isEmpty);

      // Stock 25 sausages (lower than min 30) and 20 buns (equal to min 20 -> NOT lower)
      final today = DateTime.now().toIso8601String().substring(0, 10);
      await purchaseService.recordPurchase(
        supplierName: 'Test Depot',
        invoiceNumber: 'INV-ALERT-1',
        purchaseDate: today,
        items: [
          {'ingredient_id': sausagesId, 'quantity': 25.0, 'unit': 'pieces', 'total_cost': 500.0, 'usable_duration_days': 5},
          {'ingredient_id': bunsId, 'quantity': 20.0, 'unit': 'pieces', 'total_cost': 700.0, 'usable_duration_days': 3},
        ],
      );

      final lowOnStartup = await alertService.getLowStockIngredients(requireStockHistory: true);
      expect(lowOnStartup.length, equals(1));
      expect(lowOnStartup.first['id'], equals(sausagesId));

      // Sell 1 Single Sausage Bun -> buns drop from 20 to 19 (lower than min 20)
      final prods = await productService.getProducts();
      final ssbId = prods.firstWhere((p) => p['name'] == 'Single Sausage Bun')['id'] as int;
      await salesService.recordDailySales(
        saleDate: today,
        productQuantities: {ssbId: 1},
      );

      final lowAfterSale = await alertService.notifyIfLowStock(
        onlyIngredientIds: {sausagesId, bunsId},
        forcePopup: true,
      );
      expect(lowAfterSale.map((e) => e['id']).toSet(), equals({sausagesId, bunsId}));

      // Disabling alerts stops automatic notifications unless bypassed manually
      await alertService.setAlertsEnabled(false);
      expect(await alertService.isAlertsEnabled(), isFalse);
      expect(await alertService.notifyIfLowStock(onlyIngredientIds: {sausagesId}), isEmpty);
    });

    test('30. FeedbackService persists sound and haptic settings and triggers safely', () async {
      final feedbackService = FeedbackService();
      await feedbackService.init();

      expect(await feedbackService.isSoundEnabled(), isTrue);
      expect(await feedbackService.isHapticEnabled(), isTrue);

      await feedbackService.saleSuccess();
      await feedbackService.loginSuccess();
      await feedbackService.stockAdded();
      await feedbackService.actionSuccess();
      await feedbackService.warningAlert();
      await feedbackService.keyTap(withSound: true);
      await feedbackService.selectionClick();

      await feedbackService.setSoundEnabled(false);
      await feedbackService.setHapticEnabled(false);
      expect(await feedbackService.isSoundEnabled(), isFalse);
      expect(await feedbackService.isHapticEnabled(), isFalse);

      // Re-reading from a fresh FeedbackService instance reads persisted SQLite settings
      final reloaded = FeedbackService();
      await reloaded.init();
      expect(reloaded.soundEnabledSync, isFalse);
      expect(reloaded.hapticEnabledSync, isFalse);

      await reloaded.setSoundEnabled(true);
      await reloaded.setHapticEnabled(true);
      expect(await reloaded.isSoundEnabled(), isTrue);
      expect(await reloaded.isHapticEnabled(), isTrue);
    });

    test('31. Income & expense edit/delete updates net profit, margin denominator, and net cash flow', () async {
      const dateStr = '2026-12-22';

      // Sale: 10 Chinese Rolls @ 100 = 1000 rev; stock 15 rolls @ 50 = 750 purchase (10 sold -> 500 COGS)
      final ings = await ingredientService.getIngredients();
      final rollsIngId = ings.firstWhere((i) => i['name'] == 'Chinese Rolls')['id'] as int;
      final prods = await productService.getProducts();
      final rollsProdId = prods.firstWhere((p) => p['name'] == 'Chinese Rolls')['id'] as int;

      await purchaseService.recordPurchase(
        supplierName: 'Caterer',
        invoiceNumber: 'INV-FIN-1',
        purchaseDate: dateStr,
        items: [
          {'ingredient_id': rollsIngId, 'quantity': 15.0, 'unit': 'pieces', 'total_cost': 750.0, 'usable_duration_days': 3},
        ],
      );
      await salesService.recordDailySales(
        saleDate: dateStr,
        productQuantities: {rollsProdId: 10},
      );

      // Mistakenly add stock purchase as expense (750) and offset as additional income (750)
      final expId = await incomeExpenseService.recordAdditionalExpense(
        expenseDate: dateStr,
        category: 'Miscellaneous',
        description: 'Accidental Rolls Stock',
        amount: 750.0,
      );
      final incId = await incomeExpenseService.recordAdditionalIncome(
        transactionDate: dateStr,
        category: 'Other Business Income',
        description: 'Offset Rolls',
        amount: 750.0,
      );

      var fin = await financeService.calculate(dateStr, dateStr);
      // Seeded Chinese Rolls price = 120 -> 10 * 120 = 1200 rev; COGS = 500; Net profit = 1200 + 750 - 500 - 750 = 700
      // Total business income = 1200 + 750 = 1950 -> margin = 700 / 1950 * 100
      expect(fin['net_profit'], closeTo(700.0, 0.001));
      expect(fin['total_business_income'], closeTo(1950.0, 0.001));
      expect(fin['profit_margin'], closeTo((700.0 / 1950.0) * 100.0, 0.001));
      // Cash In = 1950, Cash Out = 750 (purchase) + 750 (exp) = 1500 -> Net Cash = +450
      expect(fin['net_cash_flow'], closeTo(450.0, 0.001));

      // Edit income to 1000 then delete both mistaken entries
      await incomeExpenseService.updateIncome(
        id: incId,
        transactionDate: dateStr,
        category: 'Other Business Income',
        description: 'Updated Offset',
        amount: 1000.0,
        paymentStatus: 'received',
      );
      await incomeExpenseService.updateExpense(
        id: expId,
        expenseDate: dateStr,
        category: 'Miscellaneous',
        description: 'Updated Expense',
        amount: 500.0,
        paymentStatus: 'paid',
      );
      var editedFin = await financeService.calculate(dateStr, dateStr);
      expect(editedFin['additional_income'], closeTo(1000.0, 0.001));
      expect(editedFin['operating_expenses'], closeTo(500.0, 0.001));

      await incomeExpenseService.deleteIncome(incId);
      await incomeExpenseService.deleteExpense(expId);

      fin = await financeService.calculate(dateStr, dateStr);
      // Clean Net Profit = 1200 - 500 = 700, Margin = 700 / 1200 = 58.333%
      // Clean Net Cash Flow = 1200 - 750 (purchase) = +450
      expect(fin['additional_income'], equals(0.0));
      expect(fin['operating_expenses'], equals(0.0));
      expect(fin['net_profit'], closeTo(700.0, 0.001));
      expect(fin['profit_margin'], closeTo((700.0 / 1200.0) * 100.0, 0.001));
      expect(fin['net_cash_flow'], closeTo(450.0, 0.001));
    });

    test('32. Unbatched shortage deficits do not understate batched closing inventory valuation', () async {
      const date1 = '2026-12-20';
      const date2 = '2026-12-21';
      final ings = await ingredientService.getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;
      final rollsIngId = ings.firstWhere((i) => i['name'] == 'Chinese Rolls')['id'] as int;
      final prods = await productService.getProducts();
      final ssbId = prods.firstWhere((p) => p['name'] == 'Single Sausage Bun')['id'] as int;

      // Record purchase for buns on date1 (cost 35/pc, qty 5 -> 175)
      await purchaseService.recordPurchase(
        supplierName: 'Bakery',
        invoiceNumber: 'INV-DEF-1',
        purchaseDate: date1,
        items: [
          {'ingredient_id': bunsId, 'quantity': 5.0, 'unit': 'pieces', 'total_cost': 175.0, 'usable_duration_days': 3},
        ],
      );
      // Sell 8 buns -> 5 from batch (175) + 3 unbatched DEF- deficit (unit_cost=35, total=105)
      await salesService.recordDailySales(
        saleDate: date1,
        productQuantities: {ssbId: 8},
      );
      // Later buy 10 Chinese Rolls on date2 @ 50 = 500
      await purchaseService.recordPurchase(
        supplierName: 'Caterer',
        invoiceNumber: 'INV-DEF-2',
        purchaseDate: date2,
        items: [
          {'ingredient_id': rollsIngId, 'quantity': 10.0, 'unit': 'pieces', 'total_cost': 500.0, 'usable_duration_days': 3},
        ],
      );

      final fin = await financeService.calculate(date1, date2);
      final batchVal = await inventoryService.getTotalInventoryValuation();
      // Actual remaining stock in batches is only the 10 Chinese Rolls = 500.00 (NOT 500 - 105 = 395!)
      expect(batchVal, closeTo(500.0, 0.001));
      expect(fin['closing_inventory_value'], closeTo(500.0, 0.001));
    });

    test('33. BackupService validates, summarizes, and rejects invalid JSON backups cleanly', () async {
      final jsonStr = await backupService.createBackupJson();
      final summary = backupService.validateAndSummarizeBackup(jsonStr);

      expect(summary['products'], greaterThanOrEqualTo(4));
      expect(summary['ingredients'], greaterThanOrEqualTo(12));
      expect(summary['sales'], equals(0));

      expect(
        () => backupService.validateAndSummarizeBackup('{"app":"Other App","tables":{}}'),
        throwsFormatException,
      );
      expect(
        () => backupService.validateAndSummarizeBackup('not valid json'),
        throwsFormatException,
      );
    });

    test('34. PurchaseService.getPurchasesWithItems attaches ingredient names, stock quantities, and unit costs', () async {
      final ings = await ingredientService.getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;
      final rollsId = ings.firstWhere((i) => i['name'] == 'Chinese Rolls')['id'] as int;

      final pId = await purchaseService.createPurchase(
        referenceNo: 'PUR-HIST-1',
        purchaseDate: '2026-12-27',
        supplierName: 'Shantha Bakery',
        paymentStatus: 'paid',
        items: [
          {
            'ingredient_id': bunsId,
            'package_quantity': 20.0,
            'package_unit': 'pieces',
            'conversion_multiplier': 1.0,
            'total_cost': 700.0,
            'usable_duration_days': 3,
          },
          {
            'ingredient_id': rollsId,
            'package_quantity': 1.0,
            'package_unit': 'pack',
            'conversion_multiplier': 25.0,
            'total_cost': 1250.0,
            'usable_duration_days': 3,
          },
        ],
      );

      final history = await purchaseService.getPurchasesWithItems();
      final record = history.firstWhere((p) => p['id'] == pId);
      final items = record['items'] as List<Map<String, dynamic>>;

      expect(record['supplier_name'], equals('Shantha Bakery'));
      expect(items.length, equals(2));
      expect(items[0]['ingredient_name'], equals('Sausage Buns'));
      expect((items[0]['stock_quantity'] as num).toDouble(), equals(20.0));
      expect((items[0]['unit_cost'] as num).toDouble(), equals(35.0));
      expect(items[1]['ingredient_name'], equals('Chinese Rolls'));
      expect((items[1]['stock_quantity'] as num).toDouble(), equals(25.0));
      expect((items[1]['unit_cost'] as num).toDouble(), equals(50.0));
    });

    test('35. PurchaseService auto-generates reference_no when omitted', () async {
      final ings = await ingredientService.getIngredients();
      final sausagesId = ings.firstWhere((i) => i['name'] == 'Sausages')['id'] as int;

      final pId = await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Keells Super',
        items: [
          {
            'ingredient_id': sausagesId,
            'package_quantity': 3.0,
            'package_unit': 'pack',
            'conversion_multiplier': 25.0,
            'total_cost': 1350.0,
            'usable_duration_days': 7,
          },
        ],
      );

      final created = await purchaseService.getPurchaseById(pId);
      expect(created, isNotNull);
      expect((created!['reference_no'] as String), startsWith('INFLOW-'));
      expect((created['total_amount'] as num).toDouble(), closeTo(1350.0, 0.001));
    });

    test('36. FinanceService returns itemized ingredient costs, expenses, income, wastage, and purchases', () async {
      // Monday to Sunday range
      const mon = '2026-12-21';
      const sun = '2026-12-27';

      final ings = await ingredientService.getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;
      final sausagesId = ings.firstWhere((i) => i['name'] == 'Sausages')['id'] as int;
      final eggsId = ings.firstWhere((i) => i['name'] == 'Eggs')['id'] as int;
      final obunsId = ings.firstWhere((i) => i['name'] == 'Omelette Burger Buns')['id'] as int;
      final prods = await productService.getProducts();
      final ssbId = prods.firstWhere((p) => p['name'] == 'Single Sausage Bun')['id'] as int;
      final omId = prods.firstWhere((p) => p['name'] == 'Omelette Burger')['id'] as int;

      await purchaseService.createPurchase(
        purchaseDate: mon,
        supplierName: 'Market',
        items: [
          {'ingredient_id': bunsId, 'package_quantity': 10.0, 'package_unit': 'pieces', 'total_cost': 350.0, 'usable_duration_days': 3},
          {'ingredient_id': sausagesId, 'package_quantity': 10.0, 'package_unit': 'pieces', 'total_cost': 200.0, 'usable_duration_days': 7},
          {'ingredient_id': eggsId, 'package_quantity': 4.0, 'package_unit': 'pieces', 'total_cost': 160.0, 'usable_duration_days': 7},
          {'ingredient_id': obunsId, 'package_quantity': 4.0, 'package_unit': 'pieces', 'total_cost': 140.0, 'usable_duration_days': 3},
        ],
      );

      await salesService.recordDailySales(
        saleDate: '2026-12-22',
        productQuantities: {ssbId: 4, omId: 2},
      );
      await incomeExpenseService.recordAdditionalIncome(
        transactionDate: '2026-12-22',
        category: 'Other Business Income',
        description: 'Appa 15',
        amount: 75.0,
      );
      await incomeExpenseService.recordAdditionalExpense(
        expenseDate: '2026-12-22',
        category: 'Gas / LP Gas',
        description: 'Pepper powder',
        amount: 140.0,
      );

      final fin = await financeService.calculate(mon, sun);
      final ingCosts = (fin['ingredient_cost_breakdown'] as List<dynamic>).cast<Map<String, dynamic>>();
      final expItems = (fin['expense_breakdown'] as List<dynamic>).cast<Map<String, dynamic>>();
      final incItems = (fin['income_breakdown'] as List<dynamic>).cast<Map<String, dynamic>>();
      final purItems = (fin['purchase_breakdown'] as List<dynamic>).cast<Map<String, dynamic>>();

      // Seeded recipes: Sausages 4*20=80, Sausage Buns 4*35=140, Eggs 2*40=80, Omelette Buns 2*35=70 -> Sum=370
      expect(ingCosts.any((e) => e['ingredient_name'] == 'Sausage Buns' && (e['total_cost'] as num).toDouble() == 140.0), isTrue);
      expect(ingCosts.any((e) => e['ingredient_name'] == 'Sausages' && (e['total_cost'] as num).toDouble() == 80.0), isTrue);
      expect(ingCosts.any((e) => e['ingredient_name'] == 'Eggs' && (e['total_cost'] as num).toDouble() == 80.0), isTrue);
      expect(ingCosts.any((e) => e['ingredient_name'] == 'Omelette Burger Buns' && (e['total_cost'] as num).toDouble() == 70.0), isTrue);

      final sumIngCosts = ingCosts.fold<double>(0.0, (s, e) => s + (e['total_cost'] as num).toDouble());
      expect(sumIngCosts, closeTo((fin['cogs'] as num).toDouble(), 0.001));

      expect(expItems.length, equals(1));
      expect(expItems.first['description'], equals('Pepper powder'));
      expect(incItems.length, equals(1));
      expect(incItems.first['description'], equals('Appa 15'));
      expect(purItems.length, equals(4));
    });

    test('37. Phase 1-2: Multi-item inflow, pack conversion, last_unit_cost, and presets', () async {
      final ings = await ingredientService.getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;
      final sausagesId = ings.firstWhere((i) => i['name'] == 'Sausages')['id'] as int;

      final pId = await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Shantha Bakery',
        paymentTerms: 'credit_14_days',
        items: [
          {
            'ingredient_id': bunsId,
            'package_quantity': 20.0,
            'package_unit': 'pieces',
            'total_cost': 700.0,
          },
          {
            'ingredient_id': sausagesId,
            'package_quantity': 2.0,
            'package_unit': 'pack',
            'conversion_multiplier': 10.0,
            'total_cost': 778.0,
          },
        ],
      );

      final purchase = await purchaseService.getPurchaseById(pId);
      expect(purchase!['payment_status'], equals('pending'));
      expect((purchase['total_amount'] as num).toDouble(), closeTo(1478.0, 0.001));

      expect(await purchaseService.getLatestConfirmedUnitCost(bunsId), closeTo(35.0, 0.001));
      expect(await purchaseService.getLatestConfirmedUnitCost(sausagesId), closeTo(38.9, 0.001));

      await purchaseService.saveInflowPreset(
        name: 'Shantha: 20 Sausage Buns',
        supplierName: 'Shantha Bakery',
        ingredientId: bunsId,
        quantity: 20.0,
        unitPrice: 35.0,
        unitMode: 'pcs',
        category: 'Bakery / Savory Buns',
        paymentTerms: 'cash_on_delivery',
      );
      final presets = await purchaseService.getInflowPresets();
      expect(presets.length, equals(1));
      expect(presets.first['name'], equals('Shantha: 20 Sausage Buns'));
    });

    test('38. Phase 2: Price-drift detection returns positive delta above previous confirmed cost', () {
      expect(PurchaseService.computePriceDrift(35.0, null), isNull);
      expect(PurchaseService.computePriceDrift(35.0, 35.0), isNull);
      expect(PurchaseService.computePriceDrift(32.0, 35.0), isNull);
      expect(PurchaseService.computePriceDrift(40.0, 35.0), closeTo(5.0, 0.001));
    });

    test('39. Phase 2: Audited reversePurchase updates status/reason, reverses credit, and prevents negative stock', () async {
      final ings = await ingredientService.getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;
      final sausagesId = ings.firstWhere((i) => i['name'] == 'Sausages')['id'] as int;
      final prods = await productService.getProducts();
      final ssbId = prods.firstWhere((p) => p['name'] == 'Single Sausage Bun')['id'] as int;

      // Credit purchase of 20 buns from Shantha Bakery -> can reverse cleanly
      final revId = await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Shantha Bakery',
        paymentTerms: 'credit_14_days',
        items: [
          {
            'ingredient_id': bunsId,
            'package_quantity': 20.0,
            'package_unit': 'pieces',
            'total_cost': 700.0,
          },
        ],
      );
      var balances = await purchaseService.getSupplierBalances();
      expect(
        (balances.firstWhere((b) => b['supplier_name'] == 'Shantha Bakery')['unpaid_credit_total'] as num).toDouble(),
        closeTo(700.0, 0.001),
      );

      await purchaseService.reversePurchase(revId, reason: 'Wrong qty', note: 'Delivered 10 instead');
      final revRow = await purchaseService.getPurchaseById(revId);
      expect(revRow!['status'], equals('reversed'));
      expect(revRow['reversed_at'], isNotNull);
      expect(revRow['reversal_reason'], equals('Wrong qty: Delivered 10 instead'));

      balances = await purchaseService.getSupplierBalances();
      expect(balances.where((b) => b['supplier_name'] == 'Shantha Bakery'), isEmpty);

      // New batch + partial consumption via sale -> reversal must fail cleanly without negative stock
      final partialId = await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Shantha Bakery',
        paymentTerms: 'cash_on_delivery',
        items: [
          {
            'ingredient_id': bunsId,
            'package_quantity': 10.0,
            'package_unit': 'pieces',
            'total_cost': 350.0,
          },
          {
            'ingredient_id': sausagesId,
            'package_quantity': 10.0,
            'package_unit': 'pieces',
            'total_cost': 350.0,
          },
        ],
      );

      await salesService.recordDailySales(
        saleDate: '2026-12-27',
        productQuantities: {ssbId: 2},
      );

      expect(
        () => purchaseService.reversePurchase(partialId, reason: 'Damaged'),
        throwsA(isA<StateError>()),
      );
    });

    test('40. Phase 3: BOM Single vs Double Sausage Bun deduction and live margin recalculation', () async {
      final ings = await ingredientService.getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;
      final sausagesId = ings.firstWhere((i) => i['name'] == 'Sausages')['id'] as int;
      final mayoId = ings.firstWhere((i) => i['name'] == 'Mayonnaise')['id'] as int;
      final sauceId = ings.firstWhere((i) => i['name'] == 'Tomato Sauce')['id'] as int;
      final prods = await productService.getProducts();
      final ssbId = prods.firstWhere((p) => p['name'] == 'Single Sausage Bun')['id'] as int;
      final dsbId = prods.firstWhere((p) => p['name'] == 'Double Sausage Bun')['id'] as int;

      // Batch 1: Buns 35/pc, Sausages 30/pc, Mayo 1/ml, Sauce 1/ml
      await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Shantha Bakery',
        items: [
          {'ingredient_id': bunsId, 'package_quantity': 20.0, 'package_unit': 'pieces', 'total_cost': 700.0},
          {'ingredient_id': sausagesId, 'package_quantity': 20.0, 'package_unit': 'pieces', 'total_cost': 600.0},
          {'ingredient_id': mayoId, 'package_quantity': 200.0, 'package_unit': 'ml', 'total_cost': 200.0},
          {'ingredient_id': sauceId, 'package_quantity': 200.0, 'package_unit': 'ml', 'total_cost': 200.0},
        ],
      );

      var margins = await recipeService.getLiveProductMargins();
      var ssbMargin = margins.firstWhere((m) => m['product_id'] == ssbId);
      var dsbMargin = margins.firstWhere((m) => m['product_id'] == dsbId);

      // Single: 35 + 30 + 10 + 10 = 85 -> profit 35 on 120 (29.17% < 30% default threshold)
      expect((ssbMargin['production_cost'] as num).toDouble(), closeTo(85.0, 0.001));
      expect((ssbMargin['unit_profit'] as num).toDouble(), closeTo(35.0, 0.001));
      expect(ssbMargin['is_low_margin'], isTrue);

      // Double: 35 + 60 + 10 + 10 = 115 -> profit 35 on 150
      expect((dsbMargin['production_cost'] as num).toDouble(), closeTo(115.0, 0.001));

      // Higher sausage purchase (50/pc) immediately increases live BOM production cost
      await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Goldi',
        items: [
          {'ingredient_id': sausagesId, 'package_quantity': 10.0, 'package_unit': 'pieces', 'total_cost': 500.0},
        ],
      );

      await recipeService.setMinMarginThreshold(20.0);
      margins = await recipeService.getLiveProductMargins();
      ssbMargin = margins.firstWhere((m) => m['product_id'] == ssbId);
      dsbMargin = margins.firstWhere((m) => m['product_id'] == dsbId);

      // Single now 35 + 50 + 10 + 10 = 105 -> profit 15 (12.5% < 20% threshold)
      // Double now 35 + 2*50 + 10 + 10 = 155
      expect((ssbMargin['production_cost'] as num).toDouble(), closeTo(105.0, 0.001));
      expect((dsbMargin['production_cost'] as num).toDouble(), closeTo(155.0, 0.001));
      expect(ssbMargin['is_low_margin'], isTrue);

      // Verify BOM deduction on sale: 1 Single + 1 Double deducts 3 sausages total
      await salesService.recordDailySales(
        saleDate: '2026-12-27',
        productQuantities: {ssbId: 1, dsbId: 1},
      );
      final usage = await db.query(
        'ingredient_usage_records',
        where: 'ingredient_id = ?',
        whereArgs: [sausagesId],
      );
      expect((usage.first['theoretical_quantity'] as num).toDouble(), closeTo(3.0, 0.001));
    });

    test('41. Phase 3: Batch wastage deducts stock and keeps wastage cost separate from sales COGS', () async {
      final ings = await ingredientService.getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;
      final rollsId = ings.firstWhere((i) => i['name'] == 'Chinese Rolls')['id'] as int;

      await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Shantha Bakery',
        items: [
          {'ingredient_id': bunsId, 'package_quantity': 10.0, 'package_unit': 'pieces', 'total_cost': 350.0},
          {'ingredient_id': rollsId, 'package_quantity': 10.0, 'package_unit': 'pieces', 'total_cost': 450.0},
        ],
      );

      final wasteCost = await wastageService.recordBatchWastage(
        [
          {'ingredient_id': bunsId, 'quantity': 2.0, 'unit': 'pieces'},
          {'ingredient_id': rollsId, 'quantity': 1.0, 'unit': 'pieces'},
        ],
        reason: 'Leftover',
        wastageDate: '2026-12-27',
      );
      expect(wasteCost, closeTo(115.0, 0.001));

      final fin = await financeService.calculate('2026-12-27', '2026-12-27');
      expect((fin['cogs'] as num).toDouble(), closeTo(0.0, 0.001));
      expect((fin['wastage_cost'] as num).toDouble(), closeTo(115.0, 0.001));
    });

    test('42. Phase 4: Prep checklist targets & supplier credit settlement workflow', () async {
      final ings = await ingredientService.getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;

      await inventoryService.setPrepTargetQuantity(bunsId, 40.0);
      await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Shantha Bakery',
        paymentTerms: 'credit_14_days',
        items: [
          {'ingredient_id': bunsId, 'package_quantity': 15.0, 'package_unit': 'pieces', 'total_cost': 525.0},
        ],
      );

      final dash = await inventoryService.getInventoryDashboard('2026-12-27');
      final bunRow = dash.firstWhere((d) => d['id'] == bunsId);
      expect((bunRow['prep_target_quantity'] as num).toDouble(), closeTo(40.0, 0.001));
      expect((bunRow['usable_stock'] as num).toDouble(), closeTo(15.0, 0.001));

      var balances = await purchaseService.getSupplierBalances();
      final shantha = balances.firstWhere((b) => b['supplier_name'] == 'Shantha Bakery');
      expect((shantha['unpaid_credit_total'] as num).toDouble(), closeTo(525.0, 0.001));
      expect((shantha['paid_total'] as num).toDouble(), closeTo(0.0, 0.001));

      await purchaseService.markSupplierCreditSettled('Shantha Bakery');
      balances = await purchaseService.getSupplierBalances();
      final settled = balances.firstWhere((b) => b['supplier_name'] == 'Shantha Bakery');
      expect((settled['unpaid_credit_total'] as num).toDouble(), closeTo(0.0, 0.001));
      expect((settled['paid_total'] as num).toDouble(), closeTo(525.0, 0.001));
      expect(settled['last_settled_at'], isNotNull);
    });

    test('43. Phase 4: Daily Cash vs Bank/QR tender split persists and rolls into FinanceService snapshot', () async {
      final ings = await ingredientService.getIngredients();
      final rollsId = ings.firstWhere((i) => i['name'] == 'Chinese Rolls')['id'] as int;
      final prods = await productService.getProducts();
      final rollsProdId = prods.firstWhere((p) => p['name'] == 'Chinese Rolls')['id'] as int;

      await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Direct Market',
        items: [
          {'ingredient_id': rollsId, 'package_quantity': 10.0, 'package_unit': 'pieces', 'total_cost': 500.0},
        ],
      );

      // 5 rolls * 120 = 600 revenue -> 400 cash, 200 Bank/QR
      await salesService.recordDailySales(
        saleDate: '2026-12-27',
        productQuantities: {rollsProdId: 5},
        cashAmount: 400.0,
        bankQrAmount: 200.0,
      );

      final fin = await financeService.calculate('2026-12-27', '2026-12-27');
      expect((fin['sales_revenue'] as num).toDouble(), closeTo(600.0, 0.001));
      expect((fin['cash_sales'] as num).toDouble(), closeTo(400.0, 0.001));
      expect((fin['bank_qr_sales'] as num).toDouble(), closeTo(200.0, 0.001));
      expect((fin['net_profit'] as num).toDouble(), closeTo(350.0, 0.001));
    });

    test('44. Phase 5: Analytics CSV escaping & flat column integrity across all 4 CSV builders', () async {
      expect(ExportService.escapeCsvCell('plain'), equals('plain'));
      expect(ExportService.escapeCsvCell('Shantha, Bakery'), equals('"Shantha, Bakery"'));
      expect(ExportService.escapeCsvCell('Note "quoted"'), equals('"Note ""quoted"""'));

      final ings = await ingredientService.getIngredients();
      final rollsId = ings.firstWhere((i) => i['name'] == 'Chinese Rolls')['id'] as int;
      final prods = await productService.getProducts();
      final rollsProdId = prods.firstWhere((p) => p['name'] == 'Chinese Rolls')['id'] as int;

      final pId = await purchaseService.createPurchase(
        purchaseDate: '2026-12-27',
        supplierName: 'Shantha, Bakery',
        paymentTerms: 'credit_14_days',
        items: [
          {'ingredient_id': rollsId, 'package_quantity': 20.0, 'package_unit': 'pieces', 'total_cost': 900.0},
        ],
      );
      await salesService.recordDailySales(
        saleDate: '2026-12-27',
        productQuantities: {rollsProdId: 4},
        cashAmount: 300.0,
        bankQrAmount: 180.0,
      );
      await wastageService.recordWastage(
        ingredientId: rollsId,
        quantity: 2.0,
        reason: 'Leftover',
        wastageDate: '2026-12-27',
        notes: 'End of day "extra"',
      );

      final purchasesCsv = await ExportService.buildPurchasesInflowCsv();
      expect(purchasesCsv, contains('iso_date,item,supplier,qty_pcs,unit_cost_lkr,total_lkr,payment_terms,status,reversal_reason'));
      expect(purchasesCsv, contains('2026-12-27,Chinese Rolls,"Shantha, Bakery",20.0,45.00,900.00,credit_14_days,confirmed,'));

      final wastageCsv = await ExportService.buildWastageLogCsv();
      expect(wastageCsv, contains('iso_date,item,qty_pcs,unit,reason,wastage_cost_lkr,notes'));
      expect(wastageCsv, contains('2026-12-27,Chinese Rolls,2.0,pieces,Leftover,90.00,"End of day ""extra"""'));

      final salesCsv = await ExportService.buildDailySalesMarginsCsv();
      expect(salesCsv, contains('iso_date,product,qty_sold,selling_price_lkr,revenue_lkr,cogs_lkr,unit_profit_lkr,margin_pct,cash_lkr,bank_qr_lkr'));
      expect(salesCsv, contains('2026-12-27,Chinese Rolls,4,120.00,480.00,180.00,75.00,62.50,300.00,180.00'));

      final suppliersCsv = await ExportService.buildSupplierBalancesCsv();
      expect(suppliersCsv, contains('supplier,payment_terms,confirmed_purchases,paid_lkr,unpaid_credit_lkr,last_purchase_iso_date,settled_at'));
      expect(suppliersCsv, contains('"Shantha, Bakery",credit_14_days,1,0.00,900.00,2026-12-27,'));

      expect(pId, greaterThan(0));
    });

    test('45. Chinese Rolls: 15 in stock, 12 sold yesterday + 3 wastage removes all 15 regardless of order', () async {
      final ings = await ingredientService.getIngredients();
      final rollsId = ings.firstWhere((i) => i['name'] == 'Chinese Rolls')['id'] as int;
      final prods = await productService.getProducts();
      final rollsProdId = prods.firstWhere((p) => p['name'] == 'Chinese Rolls')['id'] as int;

      final yesterday = DateTime.now().subtract(const Duration(days: 1)).toIso8601String().substring(0, 10);
      final today = DateTime.now().toIso8601String().substring(0, 10);

      // 15 rolls in stock -> 12 sold yesterday -> 3 added to wastage today => 0 left
      await purchaseService.createPurchase(
        purchaseDate: yesterday,
        supplierName: 'Direct Market',
        items: [
          {'ingredient_id': rollsId, 'package_quantity': 15.0, 'package_unit': 'pieces', 'total_cost': 750.0},
        ],
      );
      await salesService.recordDailySales(
        saleDate: yesterday,
        productQuantities: {rollsProdId: 12},
      );
      expect(await inventoryService.getUsableStock(rollsId, today), closeTo(3.0, 0.001));

      await wastageService.recordWastage(
        ingredientId: rollsId,
        quantity: 3.0,
        reason: 'Leftover',
        wastageDate: today,
      );
      expect(await inventoryService.getUsableStock(rollsId, today), closeTo(0.0, 0.001));
    });

    test('46. Stock Movement Ledger: reverseWastage, reverseOpeningStock, and reverseSingleStockAdjustment', () async {
      final ings = await ingredientService.getIngredients();
      final bunsId = ings.firstWhere((i) => i['name'] == 'Sausage Buns')['id'] as int;
      const today = '2026-12-29';

      // 1. Opening stock 10 buns -> reverseOpeningStock restores to 0 and prevents double reversal
      final openBatchId = await inventoryService.recordOpeningStock(
        ingredientId: bunsId,
        quantity: 10.0,
        unitCost: 35.0,
        date: today,
      );
      await inventoryService.reverseOpeningStock(openBatchId, reason: 'Wrong entry');
      expect(await inventoryService.getUsableStock(bunsId, today), closeTo(0.0, 0.001));
      expect(
        () => inventoryService.reverseOpeningStock(openBatchId, reason: 'Again'),
        throwsA(isA<StateError>()),
      );

      // 2. Purchase 10 -> waste 3 -> reverseWastage restores 3 back to 10 and clears wastage cost
      await purchaseService.createPurchase(
        purchaseDate: today,
        supplierName: 'Shantha Bakery',
        items: [
          {'ingredient_id': bunsId, 'package_quantity': 10.0, 'package_unit': 'pieces', 'total_cost': 350.0},
        ],
      );
      final wId = await wastageService.recordWastage(
        ingredientId: bunsId,
        quantity: 3.0,
        reason: 'Damaged',
        wastageDate: today,
      );
      expect(await inventoryService.getUsableStock(bunsId, today), closeTo(7.0, 0.001));

      await wastageService.reverseWastage(wId, reason: 'Mistake');
      expect(await inventoryService.getUsableStock(bunsId, today), closeTo(10.0, 0.001));
      final fin = await financeService.calculate(today, today);
      expect((fin['wastage_cost'] as num).toDouble(), closeTo(0.0, 0.001));

      // 3. Surplus stock_adjustment -> reverseSingleStockAdjustment deducts it and marks ledger row reversed
      await inventoryService.performStockReconciliation(
        countDate: today,
        counts: [
          {'ingredient_id': bunsId, 'physical_quantity': 15.0},
        ],
      );
      expect(await inventoryService.getUsableStock(bunsId, today), closeTo(15.0, 0.001));

      var ledger = await inventoryService.getStockMovementsLedger();
      final adjMov = ledger.firstWhere(
        (m) => m['ingredient_id'] == bunsId && m['movement_type'] == 'stock_adjustment',
      );
      expect(adjMov['is_reversed'], equals(0));

      await inventoryService.reverseSingleStockAdjustment(adjMov['id'] as int, reason: 'Wrong count');
      expect(await inventoryService.getUsableStock(bunsId, today), closeTo(10.0, 0.001));

      ledger = await inventoryService.getStockMovementsLedger();
      final updatedAdj = ledger.firstWhere((m) => m['id'] == adjMov['id']);
      expect(updatedAdj['is_reversed'], equals(1));
    });

    test('44. Butter ingredient is seeded in grams with 250g tub conversion and LKR 500 inflow', () async {
      final ings = await ingredientService.getIngredients();
      final butter = ings.firstWhere((i) => i['name'] == 'Butter');
      final butterId = butter['id'] as int;

      expect(butter['measurement_unit'], equals('grams'));
      expect(butter['category'], equals('Dairy & Eggs'));
      expect((butter['units_per_pack'] as num).toDouble(), closeTo(250.0, 0.001));

      final conv = await ingredientService.convertPackageToStock(
        ingredientId: butterId,
        packageUnit: 'tub',
        packageQuantity: 1.0,
      );
      expect((conv['stock_quantity'] as num).toDouble(), closeTo(250.0, 0.001));
      expect((conv['multiplier'] as num).toDouble(), closeTo(250.0, 0.001));

      final today = DateTime.now().toIso8601String().substring(0, 10);
      await purchaseService.createPurchase(
        purchaseDate: today,
        supplierName: 'Keells Super',
        items: [
          {
            'ingredient_id': butterId,
            'package_quantity': 1.0,
            'package_unit': 'tub',
            'conversion_multiplier': 250.0,
            'total_cost': 500.0,
          },
        ],
      );

      expect(await inventoryService.getUsableStock(butterId, today), closeTo(250.0, 0.001));
      final updatedButter = await ingredientService.getIngredientById(butterId);
      expect((updatedButter!['last_unit_cost'] as num).toDouble(), closeTo(2.0, 0.001));
    });
  });
}
