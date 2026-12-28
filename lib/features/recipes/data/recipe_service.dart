import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/services/audit_service.dart';
import '../../../core/utils/formatters.dart';

class RecipeService {
  /// Global revision counter incremented whenever a recipe version is created or updated.
  static final ValueNotifier<int> recipeChanges = ValueNotifier<int>(0);

  final DatabaseHelper _dbHelper;

  RecipeService([DatabaseHelper? dbHelper]) : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  Future<Map<String, dynamic>?> getRecipeForProduct(int productId) async {
    final db = await _dbHelper.database;
    final res = await db.query(
      'product_recipes',
      where: 'product_id = ? AND is_active = 1',
      whereArgs: [productId],
    );
    return res.isNotEmpty ? res.first : null;
  }

  Future<Map<String, dynamic>?> getActiveRecipeVersion(int recipeId, [String? targetDate]) async {
    final date = targetDate ?? Formatters.date(DateTime.now());
    final db = await _dbHelper.database;
    final res = await db.query(
      'product_recipe_versions',
      where: 'recipe_id = ? AND effective_from <= ?',
      whereArgs: [recipeId, date],
      orderBy: 'effective_from DESC, version_number DESC',
      limit: 1,
    );
    if (res.isNotEmpty) return res.first;

    // Fallback: earliest available version
    final fallback = await db.query(
      'product_recipe_versions',
      where: 'recipe_id = ?',
      whereArgs: [recipeId],
      orderBy: 'version_number ASC',
      limit: 1,
    );
    return fallback.isNotEmpty ? fallback.first : null;
  }

  Future<List<Map<String, dynamic>>> getRecipeItems(int versionId) async {
    final db = await _dbHelper.database;
    return await db.rawQuery('''
      SELECT 
        pri.id,
        pri.recipe_version_id,
        pri.ingredient_id,
        pri.quantity,
        pri.unit,
        i.name as ingredient_name,
        i.measurement_unit as stock_unit
      FROM product_recipe_items pri
      JOIN ingredients i ON pri.ingredient_id = i.id
      WHERE pri.recipe_version_id = ?
      ORDER BY i.name ASC
    ''', [versionId]);
  }

  Future<int> createNewRecipeVersion({
    required int recipeId,
    required List<Map<String, dynamic>> items,
    required String effectiveFrom,
    String? notes,
  }) async {
    if (items.isEmpty) throw ArgumentError('Recipe must have at least one ingredient');

    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();

    final versionId = await db.transaction((txn) async {
      final latest = await txn.query(
        'product_recipe_versions',
        columns: ['version_number'],
        where: 'recipe_id = ?',
        whereArgs: [recipeId],
        orderBy: 'version_number DESC',
        limit: 1,
      );
      final nextVer = latest.isNotEmpty ? (latest.first['version_number'] as int) + 1 : 1;

      final vid = await txn.insert('product_recipe_versions', {
        'recipe_id': recipeId,
        'version_number': nextVer,
        'effective_from': effectiveFrom,
        'notes': notes?.trim(),
        'created_at': now,
      });

      for (final item in items) {
        await txn.insert('product_recipe_items', {
          'recipe_version_id': vid,
          'ingredient_id': item['ingredient_id'],
          'quantity': (item['quantity'] as num).toDouble(),
          'unit': (item['unit'] as String).trim(),
        });
      }

      await AuditService.log(
        actionType: 'insert',
        tableName: 'product_recipe_versions',
        recordId: vid,
        description: 'Created recipe version $nextVer for recipe $recipeId (Effective: $effectiveFrom)',
        txn: txn,
      );

      return vid;
    });

    recipeChanges.value++;
    return versionId;
  }

  /// Calculates theoretical ingredient consumption for a product and quantity sold
  Future<List<Map<String, dynamic>>> calculateTheoreticalUsage({
    required int productId,
    required int quantitySold,
    String? saleDate,
  }) async {
    if (quantitySold <= 0) return [];

    final recipe = await getRecipeForProduct(productId);
    if (recipe == null) return [];

    final version = await getActiveRecipeVersion(recipe['id'] as int, saleDate);
    if (version == null) return [];

    final items = await getRecipeItems(version['id'] as int);
    final usage = <Map<String, dynamic>>[];

    for (final item in items) {
      final perProductQty = (item['quantity'] as num).toDouble();
      final totalQty = perProductQty * quantitySold;

      usage.add({
        'ingredient_id': item['ingredient_id'],
        'ingredient_name': item['ingredient_name'],
        'recipe_version_id': version['id'],
        'per_product_quantity': perProductQty,
        'total_quantity': totalQty,
        'unit': item['unit'],
      });
    }

    return usage;
  }

  Future<double> getMinMarginThreshold() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['min_margin_threshold'],
    );
    if (rows.isNotEmpty) {
      return double.tryParse(rows.first['value'] as String) ?? 30.0;
    }
    return 30.0;
  }

  Future<void> setMinMarginThreshold(double pct) async {
    final db = await _dbHelper.database;
    final clamped = pct.clamp(0.0, 95.0);
    await db.insert(
      'app_settings',
      {'key': 'min_margin_threshold', 'value': clamped.toStringAsFixed(1)},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    recipeChanges.value++;
  }

  Future<double> _resolveLatestIngredientUnitCost(Database db, int ingredientId) async {
    final latestConfirmed = await db.rawQuery('''
      SELECT pi.unit_cost
      FROM purchase_items pi
      JOIN purchases p ON p.id = pi.purchase_id
      WHERE pi.ingredient_id = ? AND p.status = 'confirmed'
      ORDER BY p.purchase_date DESC, pi.id DESC
      LIMIT 1
    ''', [ingredientId]);
    if (latestConfirmed.isNotEmpty) {
      return (latestConfirmed.first['unit_cost'] as num).toDouble();
    }

    final ingRow = await db.query(
      'ingredients',
      columns: ['last_unit_cost'],
      where: 'id = ?',
      whereArgs: [ingredientId],
    );
    if (ingRow.isNotEmpty && ingRow.first['last_unit_cost'] != null) {
      return (ingRow.first['last_unit_cost'] as num).toDouble();
    }

    final batchRow = await db.query(
      'stock_batches',
      columns: ['unit_cost'],
      where: 'ingredient_id = ?',
      whereArgs: [ingredientId],
      orderBy: 'purchase_date DESC, id DESC',
      limit: 1,
    );
    if (batchRow.isNotEmpty) {
      return (batchRow.first['unit_cost'] as num).toDouble();
    }
    return 0.0;
  }

  /// Calculates live BOM production cost, selling price, unit profit, margin %, and low-margin alert per menu item.
  Future<List<Map<String, dynamic>>> getLiveProductMargins({String? targetDate}) async {
    final db = await _dbHelper.database;
    final threshold = await getMinMarginThreshold();
    final products = await db.query('products', where: 'is_active = 1', orderBy: 'id ASC');
    final costCache = <int, double>{};
    final results = <Map<String, dynamic>>[];

    for (final p in products) {
      final pid = p['id'] as int;
      final sellingPrice = (p['selling_price'] as num).toDouble();
      final recipe = await getRecipeForProduct(pid);
      Map<String, dynamic>? ver;
      List<Map<String, dynamic>> items = [];
      if (recipe != null) {
        ver = await getActiveRecipeVersion(recipe['id'] as int, targetDate);
        if (ver != null) {
          items = await getRecipeItems(ver['id'] as int);
        }
      }

      double productionCost = 0.0;
      final costBreakdown = <Map<String, dynamic>>[];
      for (final it in items) {
        final ingId = it['ingredient_id'] as int;
        final qty = (it['quantity'] as num).toDouble();
        final unitCost = costCache.putIfAbsent(ingId, () => 0.0) == 0.0
            ? (costCache[ingId] = await _resolveLatestIngredientUnitCost(db, ingId))
            : costCache[ingId]!;
        final lineCost = qty * unitCost;
        productionCost += lineCost;
        costBreakdown.add({
          ...it,
          'latest_unit_cost': unitCost,
          'line_cost': lineCost,
        });
      }

      final unitProfit = sellingPrice - productionCost;
      final marginPct = sellingPrice > 0 ? (unitProfit / sellingPrice) * 100.0 : 0.0;
      final isLowMargin = productionCost > 0 && marginPct < threshold;

      results.add({
        'product_id': pid,
        'product_name': p['name'] as String,
        'description': p['description'] as String? ?? '',
        'selling_price': sellingPrice,
        'production_cost': productionCost,
        'unit_profit': unitProfit,
        'margin_percent': marginPct,
        'threshold_percent': threshold,
        'is_low_margin': isLowMargin,
        'version_number': ver?['version_number'],
        'effective_from': ver?['effective_from'],
        'items': costBreakdown,
      });
    }

    return results;
  }
}
