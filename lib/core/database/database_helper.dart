import 'dart:async';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  static const int databaseVersion = 3;

  // For testing: allow injecting an in-memory or custom Database
  static void setDatabaseForTesting(Database testDb) {
    _database = testDb;
  }

  static Future<Database> createInMemoryDatabase() async {
    final db = await openDatabase(
      inMemoryDatabasePath,
      version: databaseVersion,
      onCreate: (db, version) async {
        await instance._createDB(db, version);
      },
      onConfigure: instance._onConfigure,
      onUpgrade: instance._onUpgrade,
    );
    await instance._ensureTomatoSlicesConfigured(db);
    await instance._ensurePaperServiettesConfigured(db);
    await instance._ensureSaladLeavesInGrams(db);
    await instance._ensureSausageBunsNoSaladLeaves(db);
    await instance._ensureChineseRollsConfigured(db);
    await instance._ensureButterConfigured(db);
    setDatabaseForTesting(db);
    return db;
  }

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('morning_cafe.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    final db = await openDatabase(
      path,
      version: databaseVersion,
      onCreate: _createDB,
      onConfigure: _onConfigure,
      onUpgrade: _onUpgrade,
    );
    await _ensureTomatoSlicesConfigured(db);
    await _ensurePaperServiettesConfigured(db);
    await _ensureSaladLeavesInGrams(db);
    await _ensureSausageBunsNoSaladLeaves(db);
    await _ensureChineseRollsConfigured(db);
    await _ensureButterConfigured(db);
    return db;
  }

  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    try {
      await db.execute('PRAGMA journal_mode = WAL');
      await db.execute('PRAGMA synchronous = NORMAL');
      await db.execute('PRAGMA temp_store = MEMORY');
      await db.execute('PRAGMA mmap_size = 67108864'); // 64 MB memory-mapped I/O for zero-syscall reads on slow eMMC flash
      await db.execute('PRAGMA cache_size = -10000'); // 10 MB page cache to keep active tables resident in RAM
    } catch (_) {
      // In-memory or restricted test environments fallback gracefully
    }
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _ensureTomatoSlicesConfigured(db);
    }
    if (oldVersion < 3) {
      await _migrateToV3(db);
    }
    await _ensurePaperServiettesConfigured(db);
    await _ensureSaladLeavesInGrams(db);
    await _ensureSausageBunsNoSaladLeaves(db);
    await _ensureChineseRollsConfigured(db);
    await _ensureButterConfigured(db);
    await _ensureV3Defaults(db);
  }

  Future<bool> _columnExists(Database db, String table, String column) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    return cols.any((c) => c['name'] == column);
  }

  Future<void> _migrateToV3(Database db) async {
    if (!await _columnExists(db, 'ingredients', 'category')) {
      await db.execute("ALTER TABLE ingredients ADD COLUMN category TEXT NOT NULL DEFAULT 'Sauces & Condiments'");
    }
    if (!await _columnExists(db, 'ingredients', 'last_unit_cost')) {
      await db.execute('ALTER TABLE ingredients ADD COLUMN last_unit_cost REAL');
    }
    if (!await _columnExists(db, 'ingredients', 'units_per_pack')) {
      await db.execute('ALTER TABLE ingredients ADD COLUMN units_per_pack REAL NOT NULL DEFAULT 1.0');
    }
    if (!await _columnExists(db, 'ingredients', 'prep_target_quantity')) {
      await db.execute('ALTER TABLE ingredients ADD COLUMN prep_target_quantity REAL NOT NULL DEFAULT 0.0');
    }

    if (!await _columnExists(db, 'purchases', 'payment_terms')) {
      await db.execute("ALTER TABLE purchases ADD COLUMN payment_terms TEXT NOT NULL DEFAULT 'cash_on_delivery'");
    }
    if (!await _columnExists(db, 'purchases', 'reversed_at')) {
      await db.execute('ALTER TABLE purchases ADD COLUMN reversed_at TEXT');
    }
    if (!await _columnExists(db, 'purchases', 'reversal_reason')) {
      await db.execute('ALTER TABLE purchases ADD COLUMN reversal_reason TEXT');
    }
    if (!await _columnExists(db, 'purchases', 'settled_at')) {
      await db.execute('ALTER TABLE purchases ADD COLUMN settled_at TEXT');
    }

    if (!await _columnExists(db, 'daily_sales', 'cash_amount')) {
      await db.execute('ALTER TABLE daily_sales ADD COLUMN cash_amount REAL NOT NULL DEFAULT 0.0');
    }
    if (!await _columnExists(db, 'daily_sales', 'bank_qr_amount')) {
      await db.execute('ALTER TABLE daily_sales ADD COLUMN bank_qr_amount REAL NOT NULL DEFAULT 0.0');
    }

    await db.execute('''
      CREATE TABLE IF NOT EXISTS inflow_presets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        supplier_name TEXT NOT NULL,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
        quantity REAL NOT NULL,
        unit_price REAL NOT NULL,
        unit_mode TEXT NOT NULL DEFAULT 'pcs',
        category TEXT NOT NULL,
        payment_terms TEXT NOT NULL DEFAULT 'cash_on_delivery',
        created_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      UPDATE daily_sales
      SET cash_amount = total_revenue
      WHERE (cash_amount + bank_qr_amount) <= 0.0001 AND total_revenue > 0
    ''');
  }

  Future<void> _ensureV3Defaults(Database db) async {
    try {
      await db.insert(
        'app_settings',
        {'key': 'business_location', 'value': 'Richmo Pizzeria - Suwarapola Branch, Suwarapola, Piliyandala, Sri Lanka'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final marginSetting = await db.query(
        'app_settings',
        where: 'key = ?',
        whereArgs: ['min_margin_threshold'],
      );
      if (marginSetting.isEmpty) {
        await db.insert('app_settings', {'key': 'min_margin_threshold', 'value': '30.0'});
      }

      // Ensure last_unit_cost is hydrated from latest confirmed purchase item when missing
      final ings = await db.query('ingredients');
      for (final ing in ings) {
        final id = ing['id'] as int;
        final name = (ing['name'] as String? ?? '').toLowerCase();
        final currentCat = ing['category'] as String? ?? '';
        final currentUpp = (ing['units_per_pack'] as num?)?.toDouble() ?? 1.0;

        String resolvedCat = currentCat;
        double resolvedUpp = currentUpp;
        double resolvedTarget = (ing['prep_target_quantity'] as num?)?.toDouble() ?? 0.0;

        if (name.contains('bun') && (resolvedCat.isEmpty || resolvedCat == 'Sauces & Condiments')) {
          resolvedCat = 'Bakery / Savory Buns';
        } else if (name.contains('sausage') && !name.contains('bun') && (resolvedCat.isEmpty || resolvedCat == 'Sauces & Condiments')) {
          resolvedCat = 'Certified Branded Meats';
          if (resolvedUpp <= 1.0) resolvedUpp = 10.0;
        } else if (name.contains('egg') && (resolvedCat.isEmpty || resolvedCat == 'Sauces & Condiments')) {
          resolvedCat = 'Dairy & Eggs';
        } else if (name.contains('butter')) {
          if (resolvedCat.isEmpty || resolvedCat == 'Sauces & Condiments') {
            resolvedCat = 'Dairy & Eggs';
          }
          if (resolvedUpp <= 1.0) resolvedUpp = 250.0;
        } else if ((name.contains('salad') || name.contains('tomato')) && !name.contains('sauce') && (resolvedCat.isEmpty || resolvedCat == 'Sauces & Condiments')) {
          resolvedCat = 'Fresh Produce';
        } else if ((name.contains('serviet') || name.contains('bag')) && (resolvedCat.isEmpty || resolvedCat == 'Sauces & Condiments')) {
          resolvedCat = 'Packaging';
          if (resolvedUpp <= 1.0) resolvedUpp = 100.0;
        } else if (name.contains('roll') && (resolvedCat.isEmpty || resolvedCat == 'Sauces & Condiments')) {
          resolvedCat = 'Ready-to-Fry Catering';
          if (resolvedUpp <= 1.0) resolvedUpp = 10.0;
        }

        if (resolvedTarget == 0.0) {
          if (name.contains('sausage bun')) {
            resolvedTarget = 30.0;
          } else if (name.contains('burger bun')) {
            resolvedTarget = 20.0;
          } else if (name.contains('sausage') && !name.contains('bun')) {
            resolvedTarget = 50.0;
          } else if (name.contains('egg')) {
            resolvedTarget = 25.0;
          } else if (name.contains('roll')) {
            resolvedTarget = 20.0;
          } else if (name.contains('butter')) {
            resolvedTarget = 250.0;
          }
        }

        double? lastCost = (ing['last_unit_cost'] as num?)?.toDouble();
        if (lastCost == null) {
          final latestPi = await db.rawQuery('''
            SELECT pi.unit_cost
            FROM purchase_items pi
            JOIN purchases p ON p.id = pi.purchase_id
            WHERE pi.ingredient_id = ? AND p.status = 'confirmed'
            ORDER BY p.purchase_date DESC, pi.id DESC
            LIMIT 1
          ''', [id]);
          if (latestPi.isNotEmpty) {
            lastCost = (latestPi.first['unit_cost'] as num).toDouble();
          }
        }

        if (resolvedCat != currentCat ||
            resolvedUpp != currentUpp ||
            resolvedTarget != ((ing['prep_target_quantity'] as num?)?.toDouble() ?? 0.0) ||
            lastCost != ing['last_unit_cost']) {
          await db.update(
            'ingredients',
            {
              'category': resolvedCat.isEmpty ? 'Sauces & Condiments' : resolvedCat,
              'units_per_pack': resolvedUpp,
              'prep_target_quantity': resolvedTarget,
              'last_unit_cost': ?lastCost,
            },
            where: 'id = ?',
            whereArgs: [id],
          );
        }
      }
    } catch (_) {
      // Safe guard if DB is still mid-init
    }
  }

  Future<void> _ensureSausageBunsNoSaladLeaves(Database db) async {
    try {
      final flag = await db.query(
        'app_settings',
        where: 'key = ? AND value = ?',
        whereArgs: ['sausage_bun_salad_removed', 'true'],
      );
      if (flag.isNotEmpty) return;

      final salad = await db.query(
        'ingredients',
        where: 'name LIKE ?',
        whereArgs: ['%Salad%'],
      );
      if (salad.isEmpty) return;
      final saladId = salad.first['id'] as int;
      final now = DateTime.now().toIso8601String();

      final sausageProducts = await db.query(
        'products',
        where: 'name IN (?, ?)',
        whereArgs: ['Single Sausage Bun', 'Double Sausage Bun'],
      );

      for (final prod in sausageProducts) {
        final pid = prod['id'] as int;
        final name = prod['name'] as String;
        final recipes = await db.query(
          'product_recipes',
          where: 'product_id = ?',
          whereArgs: [pid],
        );
        for (final rec in recipes) {
          final rid = rec['id'] as int;
          await db.update(
            'product_recipes',
            {
              'description': name.contains('Double')
                  ? '1 bun, 2 sausages, mayo, sauce'
                  : '1 bun, 1 sausage, mayo, sauce',
              'updated_at': now,
            },
            where: 'id = ?',
            whereArgs: [rid],
          );

          final versions = await db.query(
            'product_recipe_versions',
            where: 'recipe_id = ?',
            whereArgs: [rid],
            orderBy: 'effective_from DESC, version_number DESC',
            limit: 1,
          );
          if (versions.isNotEmpty) {
            final vid = versions.first['id'] as int;
            await db.delete(
              'product_recipe_items',
              where: 'recipe_version_id = ? AND ingredient_id = ?',
              whereArgs: [vid, saladId],
            );
          }
        }
      }

      await db.insert(
        'app_settings',
        {'key': 'sausage_bun_salad_removed', 'value': 'true'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {
      // Graceful fallback if schema is not initialized yet
    }
  }

  /// Ensures Chinese Rolls stock item, product, pack conversion, and 1-to-1 recipe exist once for both fresh and upgraded DBs.
  Future<void> _ensureChineseRollsConfigured(Database db) async {
    try {
      final now = DateTime.now().toIso8601String();
      final seededFlag = await db.query(
        'app_settings',
        where: 'key = ? AND value = ?',
        whereArgs: ['chinese_rolls_seeded', 'true'],
      );

      int? rollsIngId;
      final existingIng = await db.query(
        'ingredients',
        where: 'name LIKE ? OR name = ?',
        whereArgs: ['%Chinese Roll%', 'Rolls'],
      );
      if (existingIng.isNotEmpty) {
        rollsIngId = existingIng.first['id'] as int;
      }

      if (seededFlag.isEmpty) {
        // 1. Ensure Chinese Rolls stock ingredient exists
        rollsIngId ??= await db.insert('ingredients', {
          'name': 'Chinese Rolls',
          'description': 'Pre-made catering rolls for frying and serving',
          'measurement_unit': 'pieces',
          'min_stock_level': 20.0,
          'default_usable_days': 3,
          'default_storage_info': 'Chilled container, refrigerator / freezer',
          'is_active': 1,
          'notes': 'Ready-made catering rolls; no extra raw ingredients required',
          'created_at': now,
          'updated_at': now,
        });

        // 2. Ensure Chinese Rolls product exists
        final existingProd = await db.query(
          'products',
          where: 'name LIKE ?',
          whereArgs: ['%Chinese Roll%'],
        );
        int rollsProdId;
        if (existingProd.isEmpty) {
          rollsProdId = await db.insert('products', {
            'name': 'Chinese Rolls',
            'description': 'Crispy fried catering roll served hot',
            'selling_price': 120.00,
            'is_active': 1,
            'created_at': now,
            'updated_at': now,
          });
          await db.insert('product_price_history', {
            'product_id': rollsProdId,
            'old_price': 0.00,
            'new_price': 120.00,
            'changed_at': now,
            'changed_by': 'system_migration',
            'reason': 'Initial Chinese Rolls configuration',
          });
        } else {
          rollsProdId = existingProd.first['id'] as int;
        }

        // 3. Ensure 1-to-1 recipe links product Chinese Rolls -> 1 piece Chinese Rolls stock
        final existingRec = await db.query(
          'product_recipes',
          where: 'product_id = ?',
          whereArgs: [rollsProdId],
        );
        if (existingRec.isEmpty) {
          final recipeId = await db.insert('product_recipes', {
            'product_id': rollsProdId,
            'name': 'Standard Chinese Rolls Recipe',
            'description': '1 catering roll (fried and served)',
            'is_active': 1,
            'created_at': now,
            'updated_at': now,
          });
          final versionId = await db.insert('product_recipe_versions', {
            'recipe_id': recipeId,
            'version_number': 1,
            'effective_from': '2026-01-01',
            'notes': '1-to-1 catering roll stock deduction',
            'created_at': now,
          });
          await db.insert('product_recipe_items', {
            'recipe_version_id': versionId,
            'ingredient_id': rollsIngId,
            'quantity': 1.0,
            'unit': 'pieces',
          });
        }

        await db.insert(
          'app_settings',
          {'key': 'chinese_rolls_seeded', 'value': 'true'},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }

      // 4. Ensure Chinese Rolls has a default 'pack' conversion for pack-based purchases
      final packFlag = await db.query(
        'app_settings',
        where: 'key = ? AND value = ?',
        whereArgs: ['chinese_rolls_pack_seeded', 'true'],
      );
      if (packFlag.isEmpty && rollsIngId != null) {
        final existingPack = await db.query(
          'unit_conversions',
          where: 'ingredient_id = ? AND purchase_unit = ?',
          whereArgs: [rollsIngId, 'pack'],
        );
        if (existingPack.isEmpty) {
          await db.insert('unit_conversions', {
            'ingredient_id': rollsIngId,
            'purchase_unit': 'pack',
            'stock_unit': 'pieces',
            'multiplier': 10.0,
            'created_at': now,
          });
        }
        await db.insert(
          'app_settings',
          {'key': 'chinese_rolls_pack_seeded', 'value': 'true'},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    } catch (_) {
      // Graceful fallback if schema is not initialized yet
    }
  }

  Future<void> _ensureSaladLeavesInGrams(Database db) async {
    try {
      final now = DateTime.now().toIso8601String();
      final salad = await db.query(
        'ingredients',
        where: 'name LIKE ?',
        whereArgs: ['%Salad%'],
      );

      if (salad.isNotEmpty) {
        final saladId = salad.first['id'] as int;
        final currentUnit = salad.first['measurement_unit'] as String?;

        if (currentUnit != 'grams') {
          await db.update(
            'ingredients',
            {
              'measurement_unit': 'grams',
              'min_stock_level': 100.0,
              'updated_at': now,
            },
            where: 'id = ?',
            whereArgs: [saladId],
          );
        }

        // Only migrate legacy non-gram recipe items so custom user edits in grams are preserved
        await db.update(
          'product_recipe_items',
          {
            'quantity': 10.0,
            'unit': 'grams',
          },
          where: 'ingredient_id = ? AND unit != ?',
          whereArgs: [saladId, 'grams'],
        );

        final existingKg = await db.query(
          'unit_conversions',
          where: 'ingredient_id = ? AND purchase_unit = ?',
          whereArgs: [saladId, 'kg'],
        );
        if (existingKg.isEmpty) {
          await db.insert('unit_conversions', {
            'ingredient_id': saladId,
            'purchase_unit': 'kg',
            'stock_unit': 'grams',
            'multiplier': 1000.0,
            'created_at': now,
          });
        }

        final existingPack = await db.query(
          'unit_conversions',
          where: 'ingredient_id = ? AND purchase_unit = ?',
          whereArgs: [saladId, 'pack'],
        );
        if (existingPack.isEmpty) {
          await db.insert('unit_conversions', {
            'ingredient_id': saladId,
            'purchase_unit': 'pack',
            'stock_unit': 'grams',
            'multiplier': 250.0,
            'created_at': now,
          });
        }
      }
    } catch (_) {
      // In case table does not exist yet during initial create
    }
  }

  Future<void> _ensureButterConfigured(Database db) async {
    try {
      final now = DateTime.now().toIso8601String();
      final existing = await db.query(
        'ingredients',
        where: 'LOWER(name) = ?',
        whereArgs: ['butter'],
      );

      final int butterId;
      if (existing.isEmpty) {
        butterId = await db.insert('ingredients', {
          'name': 'Butter',
          'description': 'Cooking and spreading butter purchased in 250g tubs',
          'measurement_unit': 'grams',
          'min_stock_level': 100.0,
          'default_usable_days': 14,
          'default_storage_info': 'Refrigerate / cool storage',
          'category': 'Dairy & Eggs',
          'units_per_pack': 250.0,
          'prep_target_quantity': 250.0,
          'is_active': 1,
          'notes': 'Default seeded item',
          'created_at': now,
          'updated_at': now,
        });
      } else {
        butterId = existing.first['id'] as int;
      }

      for (final unitName in ['tub', 'pack']) {
        final existingConv = await db.query(
          'unit_conversions',
          where: 'ingredient_id = ? AND LOWER(purchase_unit) = ?',
          whereArgs: [butterId, unitName],
        );
        if (existingConv.isEmpty) {
          await db.insert('unit_conversions', {
            'ingredient_id': butterId,
            'purchase_unit': unitName,
            'stock_unit': 'grams',
            'multiplier': 250.0,
            'created_at': now,
          });
        }
      }
    } catch (_) {
      // In case table does not exist yet during initial create
    }
  }

  Future<void> _ensurePaperServiettesConfigured(Database db) async {
    try {
      final now = DateTime.now().toIso8601String();
      final existing = await db.query(
        'ingredients',
        where: 'name LIKE ? OR name LIKE ?',
        whereArgs: ['%Paper Serviet%', '%Serviette%'],
      );

      int servietId;
      if (existing.isEmpty) {
        servietId = await db.insert('ingredients', {
          'id': 11,
          'name': 'Paper Serviettes',
          'description': 'Disposable paper serviettes / napkins for food packaging (100 pcs bundle)',
          'measurement_unit': 'pieces',
          'min_stock_level': 100.0,
          'default_usable_days': null,
          'default_storage_info': 'Packaging / counter shelf',
          'is_active': 1,
          'notes': 'Added for packaging and inventory tracking',
          'created_at': now,
          'updated_at': now,
        });

        await db.insert('unit_conversions', {
          'ingredient_id': servietId,
          'purchase_unit': 'bundle',
          'stock_unit': 'pieces',
          'multiplier': 100.0,
          'created_at': now,
        });
        await db.insert('unit_conversions', {
          'ingredient_id': servietId,
          'purchase_unit': 'pack',
          'stock_unit': 'pieces',
          'multiplier': 100.0,
          'created_at': now,
        });
      } else {
        servietId = existing.first['id'] as int;
        final existingConv = await db.query(
          'unit_conversions',
          where: 'ingredient_id = ? AND purchase_unit = ?',
          whereArgs: [servietId, 'bundle'],
        );
        if (existingConv.isEmpty) {
          await db.insert('unit_conversions', {
            'ingredient_id': servietId,
            'purchase_unit': 'bundle',
            'stock_unit': 'pieces',
            'multiplier': 100.0,
            'created_at': now,
          });
        }
      }
    } catch (_) {
      // In case table does not exist yet during initial create
    }
  }

  Future<void> _ensureTomatoSlicesConfigured(Database db) async {
    try {
      final now = DateTime.now().toIso8601String();
      final existingTomato = await db.query(
        'ingredients',
        where: 'name LIKE ? OR name LIKE ?',
        whereArgs: ['%Tomato Slice%', '%Tomatoes%'],
      );

      int tomatoId;
      bool needsRecipeMigration = false;
      if (existingTomato.isEmpty) {
        needsRecipeMigration = true;
        tomatoId = await db.insert('ingredients', {
          'id': 10,
          'name': 'Tomatoes',
          'description': 'Fresh tomatoes for burgers and buns',
          'measurement_unit': 'grams',
          'min_stock_level': 200.0,
          'default_usable_days': 3,
          'default_storage_info': 'Chilled container, refrigerated',
          'is_active': 1,
          'notes': 'Added for burger recipe and inventory',
          'created_at': now,
          'updated_at': now,
        });

        await db.insert('unit_conversions', {
          'ingredient_id': tomatoId,
          'purchase_unit': 'kg',
          'stock_unit': 'grams',
          'multiplier': 1000.0,
          'created_at': now,
        });
        await db.insert('unit_conversions', {
          'ingredient_id': tomatoId,
          'purchase_unit': 'pack',
          'stock_unit': 'grams',
          'multiplier': 500.0,
          'created_at': now,
        });
      } else {
        tomatoId = existingTomato.first['id'] as int;
        final currentName = existingTomato.first['name'] as String?;
        final currentUnit = existingTomato.first['measurement_unit'] as String?;

        if (currentName != 'Tomatoes' || currentUnit != 'grams') {
          needsRecipeMigration = true;
          await db.update(
            'ingredients',
            {
              'name': 'Tomatoes',
              'measurement_unit': 'grams',
              'min_stock_level': 200.0,
              'updated_at': now,
            },
            where: 'id = ?',
            whereArgs: [tomatoId],
          );

          await db.delete(
            'unit_conversions',
            where: 'ingredient_id = ? AND stock_unit = ?',
            whereArgs: [tomatoId, 'slices'],
          );

          // Convert only legacy non-gram recipe items so custom user edits in grams are preserved
          await db.update(
            'product_recipe_items',
            {
              'quantity': 20.0,
              'unit': 'grams',
            },
            where: 'ingredient_id = ? AND unit != ?',
            whereArgs: [tomatoId, 'grams'],
          );
        }

        final existingKg = await db.query(
          'unit_conversions',
          where: 'ingredient_id = ? AND purchase_unit = ? AND stock_unit = ?',
          whereArgs: [tomatoId, 'kg', 'grams'],
        );
        if (existingKg.isEmpty) {
          await db.insert('unit_conversions', {
            'ingredient_id': tomatoId,
            'purchase_unit': 'kg',
            'stock_unit': 'grams',
            'multiplier': 1000.0,
            'created_at': now,
          });
        }

        final existingPack = await db.query(
          'unit_conversions',
          where: 'ingredient_id = ? AND purchase_unit = ? AND stock_unit = ?',
          whereArgs: [tomatoId, 'pack', 'grams'],
        );
        if (existingPack.isEmpty) {
          await db.insert('unit_conversions', {
            'ingredient_id': tomatoId,
            'purchase_unit': 'pack',
            'stock_unit': 'grams',
            'multiplier': 500.0,
            'created_at': now,
          });
        }
      }

      // Add Tomatoes to Omelette Burger recipe only during initial setup / legacy migration
      if (needsRecipeMigration) {
        final burgerProduct = await db.query('products', where: 'name = ?', whereArgs: ['Omelette Burger']);
        if (burgerProduct.isNotEmpty) {
          final pid = burgerProduct.first['id'] as int;
          final recipe = await db.query('product_recipes', where: 'product_id = ?', whereArgs: [pid]);
          if (recipe.isNotEmpty) {
            final rid = recipe.first['id'] as int;
            await db.update('product_recipes', {
              'description': '1 burger bun, 1 egg, mayo, salad, tomatoes',
              'updated_at': now,
            }, where: 'id = ?', whereArgs: [rid]);

            final versions = await db.query(
              'product_recipe_versions',
              where: 'recipe_id = ? ORDER BY version_number DESC',
              whereArgs: [rid],
            );
            if (versions.isNotEmpty) {
              final vid = versions.first['id'] as int;
              final existingItems = await db.query(
                'product_recipe_items',
                where: 'recipe_version_id = ? AND ingredient_id = ?',
                whereArgs: [vid, tomatoId],
              );
              if (existingItems.isEmpty) {
                await db.insert('product_recipe_items', {
                  'recipe_version_id': vid,
                  'ingredient_id': tomatoId,
                  'quantity': 20.0,
                  'unit': 'grams',
                });
              }
            }
          }
        }
      }
    } catch (_) {
      // In case table does not exist yet during initial create
    }
  }

  Future<void> _createDB(Database db, int version) async {
    // 1. Products
    await db.execute('''
      CREATE TABLE products (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE NOT NULL,
        description TEXT,
        selling_price REAL NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 2. Product Price History
    await db.execute('''
      CREATE TABLE product_price_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
        old_price REAL NOT NULL,
        new_price REAL NOT NULL,
        changed_at TEXT NOT NULL,
        changed_by TEXT,
        reason TEXT
      )
    ''');

    // 3. Ingredients
    await db.execute('''
      CREATE TABLE ingredients (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT UNIQUE NOT NULL,
        description TEXT,
        measurement_unit TEXT NOT NULL,
        min_stock_level REAL NOT NULL DEFAULT 0.0,
        default_usable_days INTEGER,
        default_storage_info TEXT,
        category TEXT NOT NULL DEFAULT 'Sauces & Condiments',
        last_unit_cost REAL,
        units_per_pack REAL NOT NULL DEFAULT 1.0,
        prep_target_quantity REAL NOT NULL DEFAULT 0.0,
        is_active INTEGER NOT NULL DEFAULT 1,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 4. Ingredient Units
    await db.execute('''
      CREATE TABLE ingredient_units (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        unit_name TEXT UNIQUE NOT NULL,
        abbreviation TEXT NOT NULL,
        unit_type TEXT NOT NULL
      )
    ''');

    // 5. Unit Conversions
    await db.execute('''
      CREATE TABLE unit_conversions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
        purchase_unit TEXT NOT NULL,
        stock_unit TEXT NOT NULL,
        multiplier REAL NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    // 6. Product Recipes
    await db.execute('''
      CREATE TABLE product_recipes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
        name TEXT NOT NULL,
        description TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 7. Product Recipe Versions
    await db.execute('''
      CREATE TABLE product_recipe_versions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        recipe_id INTEGER NOT NULL REFERENCES product_recipes(id) ON DELETE RESTRICT,
        version_number INTEGER NOT NULL,
        effective_from TEXT NOT NULL,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 8. Product Recipe Items
    await db.execute('''
      CREATE TABLE product_recipe_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        recipe_version_id INTEGER NOT NULL REFERENCES product_recipe_versions(id) ON DELETE CASCADE,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
        quantity REAL NOT NULL,
        unit TEXT NOT NULL
      )
    ''');

    // 9. Purchases
    await db.execute('''
      CREATE TABLE purchases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        reference_no TEXT UNIQUE NOT NULL,
        purchase_date TEXT NOT NULL,
        supplier_name TEXT,
        status TEXT NOT NULL DEFAULT 'confirmed',
        total_amount REAL NOT NULL DEFAULT 0.0,
        payment_status TEXT NOT NULL DEFAULT 'paid',
        payment_terms TEXT NOT NULL DEFAULT 'cash_on_delivery',
        reversed_at TEXT,
        reversal_reason TEXT,
        settled_at TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 10. Purchase Items
    await db.execute('''
      CREATE TABLE purchase_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        purchase_id INTEGER NOT NULL REFERENCES purchases(id) ON DELETE CASCADE,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
        package_quantity REAL NOT NULL,
        package_unit TEXT NOT NULL,
        conversion_multiplier REAL NOT NULL DEFAULT 1.0,
        stock_quantity REAL NOT NULL,
        stock_unit TEXT NOT NULL,
        total_cost REAL NOT NULL,
        unit_cost REAL NOT NULL,
        usable_duration_days INTEGER,
        use_by_date TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 11. Stock Batches
    await db.execute('''
      CREATE TABLE stock_batches (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        batch_code TEXT UNIQUE NOT NULL,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
        purchase_item_id INTEGER REFERENCES purchase_items(id) ON DELETE SET NULL,
        source_type TEXT NOT NULL DEFAULT 'purchase',
        purchase_date TEXT NOT NULL,
        initial_quantity REAL NOT NULL,
        remaining_quantity REAL NOT NULL,
        unit_cost REAL NOT NULL,
        use_by_date TEXT,
        usable_duration_days INTEGER,
        usable_end_date TEXT,
        status TEXT NOT NULL DEFAULT 'active',
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 12. Stock Movements
    await db.execute('''
      CREATE TABLE stock_movements (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        movement_code TEXT UNIQUE NOT NULL,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
        batch_id INTEGER REFERENCES stock_batches(id) ON DELETE SET NULL,
        movement_type TEXT NOT NULL,
        quantity REAL NOT NULL,
        unit_cost REAL NOT NULL,
        total_cost REAL NOT NULL,
        movement_date TEXT NOT NULL,
        reference_type TEXT NOT NULL,
        reference_id INTEGER,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 13. Daily Sales
    await db.execute('''
      CREATE TABLE daily_sales (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        sale_date TEXT UNIQUE NOT NULL,
        total_revenue REAL NOT NULL DEFAULT 0.0,
        total_cogs REAL NOT NULL DEFAULT 0.0,
        cash_amount REAL NOT NULL DEFAULT 0.0,
        bank_qr_amount REAL NOT NULL DEFAULT 0.0,
        notes TEXT,
        is_reconciled INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 14. Daily Sale Items
    await db.execute('''
      CREATE TABLE daily_sale_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        daily_sale_id INTEGER NOT NULL REFERENCES daily_sales(id) ON DELETE CASCADE,
        product_id INTEGER NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
        recipe_version_id INTEGER REFERENCES product_recipe_versions(id) ON DELETE RESTRICT,
        quantity_sold INTEGER NOT NULL,
        unit_price REAL NOT NULL,
        line_total REAL NOT NULL,
        line_cogs REAL NOT NULL DEFAULT 0.0,
        created_at TEXT NOT NULL
      )
    ''');

    // 15. Ingredient Usage Records
    await db.execute('''
      CREATE TABLE ingredient_usage_records (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        daily_sale_id INTEGER NOT NULL REFERENCES daily_sales(id) ON DELETE CASCADE,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
        theoretical_quantity REAL NOT NULL,
        actual_quantity REAL NOT NULL,
        unit TEXT NOT NULL,
        unit_cost REAL NOT NULL,
        total_cost REAL NOT NULL,
        variance_quantity REAL NOT NULL DEFAULT 0.0,
        is_confirmed INTEGER NOT NULL DEFAULT 1,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 16. Stock Wastage
    await db.execute('''
      CREATE TABLE stock_wastage (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        wastage_code TEXT UNIQUE NOT NULL,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
        batch_id INTEGER REFERENCES stock_batches(id) ON DELETE SET NULL,
        quantity REAL NOT NULL,
        unit TEXT NOT NULL,
        unit_cost REAL NOT NULL,
        total_cost REAL NOT NULL,
        reason TEXT NOT NULL,
        wastage_date TEXT NOT NULL,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 17. Additional Income
    await db.execute('''
      CREATE TABLE additional_income (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        transaction_date TEXT NOT NULL,
        received_date TEXT,
        category TEXT NOT NULL,
        description TEXT NOT NULL,
        amount REAL NOT NULL,
        payment_status TEXT NOT NULL DEFAULT 'received',
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 18. Additional Expenses
    await db.execute('''
      CREATE TABLE additional_expenses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        expense_date TEXT NOT NULL,
        paid_date TEXT,
        category TEXT NOT NULL,
        description TEXT NOT NULL,
        amount REAL NOT NULL,
        payment_status TEXT NOT NULL DEFAULT 'paid',
        receipt_path TEXT,
        notes TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 19. Stock Counts
    await db.execute('''
      CREATE TABLE stock_counts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        count_code TEXT UNIQUE NOT NULL,
        count_date TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'completed',
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 20. Stock Count Items
    await db.execute('''
      CREATE TABLE stock_count_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        stock_count_id INTEGER NOT NULL REFERENCES stock_counts(id) ON DELETE CASCADE,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE RESTRICT,
        system_quantity REAL NOT NULL,
        physical_quantity REAL NOT NULL,
        difference_quantity REAL NOT NULL,
        unit_cost REAL NOT NULL,
        adjustment_value REAL NOT NULL,
        adjustment_status TEXT NOT NULL DEFAULT 'adjusted'
      )
    ''');

    // 21. Reporting Periods
    await db.execute('''
      CREATE TABLE reporting_periods (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        period_start TEXT NOT NULL,
        period_end TEXT NOT NULL,
        sales_revenue REAL NOT NULL,
        cogs REAL NOT NULL,
        gross_profit REAL NOT NULL,
        wastage_cost REAL NOT NULL,
        operating_expenses REAL NOT NULL,
        additional_income REAL NOT NULL,
        net_profit REAL NOT NULL,
        cash_inflows REAL NOT NULL,
        cash_outflows REAL NOT NULL,
        net_cash_flow REAL NOT NULL,
        opening_inventory_value REAL NOT NULL,
        closing_inventory_value REAL NOT NULL,
        status TEXT NOT NULL DEFAULT 'finalized',
        is_finalized INTEGER NOT NULL DEFAULT 1,
        finalized_at TEXT NOT NULL,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 22. Audit Logs
    await db.execute('''
      CREATE TABLE audit_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        action_type TEXT NOT NULL,
        table_name TEXT NOT NULL,
        record_id INTEGER,
        old_values TEXT,
        new_values TEXT,
        action_description TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    // 23. App Settings
    await db.execute('''
      CREATE TABLE app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    // 24. Inflow Presets
    await db.execute('''
      CREATE TABLE inflow_presets (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        supplier_name TEXT NOT NULL,
        ingredient_id INTEGER NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
        quantity REAL NOT NULL,
        unit_price REAL NOT NULL,
        unit_mode TEXT NOT NULL DEFAULT 'pcs',
        category TEXT NOT NULL,
        payment_terms TEXT NOT NULL DEFAULT 'cash_on_delivery',
        created_at TEXT NOT NULL
      )
    ''');

    // Performance Indexes
    await db.execute('CREATE INDEX idx_products_active ON products(is_active)');
    await db.execute('CREATE INDEX idx_ingredients_active ON ingredients(is_active)');
    await db.execute('CREATE INDEX idx_purchases_date ON purchases(purchase_date)');
    await db.execute('CREATE INDEX idx_batches_ing_status ON stock_batches(ingredient_id, status)');
    await db.execute('CREATE INDEX idx_batches_date ON stock_batches(purchase_date)');
    await db.execute('CREATE INDEX idx_movements_date ON stock_movements(movement_date)');
    await db.execute('CREATE INDEX idx_movements_ing ON stock_movements(ingredient_id)');
    await db.execute('CREATE INDEX idx_movements_ref ON stock_movements(reference_type, reference_id)');
    await db.execute('CREATE INDEX idx_sales_date ON daily_sales(sale_date)');
    await db.execute('CREATE INDEX idx_wastage_date ON stock_wastage(wastage_date)');
    await db.execute('CREATE INDEX idx_income_date ON additional_income(transaction_date)');
    await db.execute('CREATE INDEX idx_expenses_date ON additional_expenses(expense_date)');

    // Seed Initial Data
    await seedInitialData(db);
  }

  /// Seeds initial products, ingredients, unit conversions, recipes, settings
  Future<void> seedInitialData(Database db) async {
    final now = DateTime.now().toIso8601String();

    // 1. Initial Products
    await db.insert('products', {
      'id': 1,
      'name': 'Single Sausage Bun',
      'description': 'Freshly baked bun with one juicy sausage and house sauce',
      'selling_price': 120.00,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('products', {
      'id': 2,
      'name': 'Double Sausage Bun',
      'description': 'Hearty bun with two juicy sausages and house sauce',
      'selling_price': 150.00,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('products', {
      'id': 3,
      'name': 'Omelette Burger',
      'description': 'Burger bun with fresh spiced egg omelette and garden greens',
      'selling_price': 150.00,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('products', {
      'id': 4,
      'name': 'Chinese Rolls',
      'description': 'Crispy fried catering roll served hot',
      'selling_price': 120.00,
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });

    // Initial Price History
    for (int pid = 1; pid <= 4; pid++) {
      final price = (pid == 1 || pid == 4) ? 120.00 : 150.00;
      await db.insert('product_price_history', {
        'product_id': pid,
        'old_price': 0.00,
        'new_price': price,
        'changed_at': now,
        'changed_by': 'system_seed',
        'reason': 'Initial product price configuration',
      });
    }

    // 2. Initial Ingredients
    final initialIngredients = [
      {'id': 1, 'name': 'Sausage Buns', 'unit': 'pieces', 'min': 20.0, 'days': 3, 'storage': 'Bakery crate, ambient dry shelf', 'cat': 'Bakery / Savory Buns', 'upp': 1.0, 'target': 30.0},
      {'id': 2, 'name': 'Omelette Burger Buns', 'unit': 'pieces', 'min': 15.0, 'days': 3, 'storage': 'Bakery crate, ambient dry shelf', 'cat': 'Bakery / Savory Buns', 'upp': 1.0, 'target': 20.0},
      {'id': 3, 'name': 'Sausages', 'unit': 'pieces', 'min': 30.0, 'days': 7, 'storage': 'Chilled refrigerator 2-4 C', 'cat': 'Certified Branded Meats', 'upp': 10.0, 'target': 50.0, 'desc': 'Certified branded sausage packs (e.g., Goldi / Keells)'},
      {'id': 4, 'name': 'Eggs', 'unit': 'pieces', 'min': 20.0, 'days': 7, 'storage': 'Egg rack, cool storage', 'cat': 'Dairy & Eggs', 'upp': 1.0, 'target': 25.0},
      {'id': 5, 'name': 'Mayonnaise', 'unit': 'ml', 'min': 200.0, 'days': 7, 'storage': 'Refrigerate after opening', 'cat': 'Sauces & Condiments', 'upp': 500.0, 'target': 500.0},
      {'id': 6, 'name': 'Tomato Sauce', 'unit': 'ml', 'min': 200.0, 'days': 7, 'storage': 'Refrigerate after opening', 'cat': 'Sauces & Condiments', 'upp': 500.0, 'target': 500.0},
      {'id': 7, 'name': 'Salad Leaves', 'unit': 'grams', 'min': 100.0, 'days': 2, 'storage': 'Crisper drawer, chilled', 'cat': 'Fresh Produce', 'upp': 250.0, 'target': 150.0},
      {'id': 8, 'name': 'Cooking Oil', 'unit': 'ml', 'min': 500.0, 'days': null, 'storage': 'Pantry shelf', 'cat': 'Sauces & Condiments', 'upp': 1000.0, 'target': 1000.0},
      {'id': 9, 'name': 'Packaging Bags', 'unit': 'pieces', 'min': 50.0, 'days': null, 'storage': 'Packaging dry shelf', 'cat': 'Packaging', 'upp': 100.0, 'target': 100.0},
      {'id': 10, 'name': 'Tomatoes', 'unit': 'grams', 'min': 200.0, 'days': 3, 'storage': 'Chilled container, refrigerated', 'cat': 'Fresh Produce', 'upp': 500.0, 'target': 250.0},
      {'id': 11, 'name': 'Paper Serviettes', 'unit': 'pieces', 'min': 100.0, 'days': null, 'storage': 'Packaging / counter shelf', 'cat': 'Packaging', 'upp': 100.0, 'target': 100.0},
      {'id': 12, 'name': 'Chinese Rolls', 'unit': 'pieces', 'min': 20.0, 'days': 3, 'storage': 'Chilled container, refrigerator / freezer', 'cat': 'Ready-to-Fry Catering', 'upp': 10.0, 'target': 20.0},
      {'id': 13, 'name': 'Butter', 'unit': 'grams', 'min': 100.0, 'days': 14, 'storage': 'Refrigerate / cool storage', 'cat': 'Dairy & Eggs', 'upp': 250.0, 'target': 250.0, 'desc': 'Cooking and spreading butter purchased in 250g tubs'},
    ];

    for (final ing in initialIngredients) {
      await db.insert('ingredients', {
        'id': ing['id'],
        'name': ing['name'],
        'description': ing['desc'] ?? 'Standard bakery / food ingredient',
        'measurement_unit': ing['unit'],
        'min_stock_level': ing['min'],
        'default_usable_days': ing['days'],
        'default_storage_info': ing['storage'],
        'category': ing['cat'],
        'units_per_pack': ing['upp'],
        'prep_target_quantity': ing['target'],
        'is_active': 1,
        'notes': 'Default seeded item',
        'created_at': now,
        'updated_at': now,
      });
    }

    // 3. Unit Conversions
    await db.insert('unit_conversions', {
      'ingredient_id': 3,
      'purchase_unit': 'pack',
      'stock_unit': 'pieces',
      'multiplier': 10.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 5,
      'purchase_unit': 'bottle',
      'stock_unit': 'ml',
      'multiplier': 500.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 6,
      'purchase_unit': 'bottle',
      'stock_unit': 'ml',
      'multiplier': 500.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 7,
      'purchase_unit': 'kg',
      'stock_unit': 'grams',
      'multiplier': 1000.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 7,
      'purchase_unit': 'pack',
      'stock_unit': 'grams',
      'multiplier': 250.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 8,
      'purchase_unit': 'bottle',
      'stock_unit': 'ml',
      'multiplier': 1000.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 9,
      'purchase_unit': 'pack',
      'stock_unit': 'pieces',
      'multiplier': 100.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 10,
      'purchase_unit': 'kg',
      'stock_unit': 'grams',
      'multiplier': 1000.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 10,
      'purchase_unit': 'pack',
      'stock_unit': 'grams',
      'multiplier': 500.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 11,
      'purchase_unit': 'bundle',
      'stock_unit': 'pieces',
      'multiplier': 100.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 11,
      'purchase_unit': 'pack',
      'stock_unit': 'pieces',
      'multiplier': 100.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 12,
      'purchase_unit': 'pack',
      'stock_unit': 'pieces',
      'multiplier': 10.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 13,
      'purchase_unit': 'tub',
      'stock_unit': 'grams',
      'multiplier': 250.0,
      'created_at': now,
    });
    await db.insert('unit_conversions', {
      'ingredient_id': 13,
      'purchase_unit': 'pack',
      'stock_unit': 'grams',
      'multiplier': 250.0,
      'created_at': now,
    });

    // 4. Recipes
    await db.insert('product_recipes', {
      'id': 1,
      'product_id': 1,
      'name': 'Standard Single Sausage Bun Recipe',
      'description': '1 bun, 1 sausage, mayo, sauce',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('product_recipes', {
      'id': 2,
      'product_id': 2,
      'name': 'Standard Double Sausage Bun Recipe',
      'description': '1 bun, 2 sausages, mayo, sauce',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('product_recipes', {
      'id': 3,
      'product_id': 3,
      'name': 'Standard Omelette Burger Recipe',
      'description': '1 burger bun, 1 egg, mayo, salad, tomatoes',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await db.insert('product_recipes', {
      'id': 4,
      'product_id': 4,
      'name': 'Standard Chinese Rolls Recipe',
      'description': '1 catering roll (fried and served)',
      'is_active': 1,
      'created_at': now,
      'updated_at': now,
    });

    // Recipe Versions (Version 1, effective 2026-01-01)
    await db.insert('product_recipe_versions', {
      'id': 1,
      'recipe_id': 1,
      'version_number': 1,
      'effective_from': '2026-01-01',
      'notes': 'Initial standard recipe',
      'created_at': now,
    });
    await db.insert('product_recipe_versions', {
      'id': 2,
      'recipe_id': 2,
      'version_number': 1,
      'effective_from': '2026-01-01',
      'notes': 'Initial standard recipe',
      'created_at': now,
    });
    await db.insert('product_recipe_versions', {
      'id': 3,
      'recipe_id': 3,
      'version_number': 1,
      'effective_from': '2026-01-01',
      'notes': 'Initial standard recipe',
      'created_at': now,
    });
    await db.insert('product_recipe_versions', {
      'id': 4,
      'recipe_id': 4,
      'version_number': 1,
      'effective_from': '2026-01-01',
      'notes': '1-to-1 catering roll stock deduction',
      'created_at': now,
    });

    // Recipe Items
    // Single Sausage Bun: 1 sausage bun (id 1), 1 sausage (id 3), 10 ml mayo (id 5), 10 ml tomato sauce (id 6)
    await db.insert('product_recipe_items', {'recipe_version_id': 1, 'ingredient_id': 1, 'quantity': 1.0, 'unit': 'pieces'});
    await db.insert('product_recipe_items', {'recipe_version_id': 1, 'ingredient_id': 3, 'quantity': 1.0, 'unit': 'pieces'});
    await db.insert('product_recipe_items', {'recipe_version_id': 1, 'ingredient_id': 5, 'quantity': 10.0, 'unit': 'ml'});
    await db.insert('product_recipe_items', {'recipe_version_id': 1, 'ingredient_id': 6, 'quantity': 10.0, 'unit': 'ml'});

    // Double Sausage Bun: 1 sausage bun (id 1), 2 sausages (id 3), 10 ml mayo (id 5), 10 ml tomato sauce (id 6)
    await db.insert('product_recipe_items', {'recipe_version_id': 2, 'ingredient_id': 1, 'quantity': 1.0, 'unit': 'pieces'});
    await db.insert('product_recipe_items', {'recipe_version_id': 2, 'ingredient_id': 3, 'quantity': 2.0, 'unit': 'pieces'});
    await db.insert('product_recipe_items', {'recipe_version_id': 2, 'ingredient_id': 5, 'quantity': 10.0, 'unit': 'ml'});
    await db.insert('product_recipe_items', {'recipe_version_id': 2, 'ingredient_id': 6, 'quantity': 10.0, 'unit': 'ml'});

    // Omelette Burger: 1 burger bun (id 2), 1 egg (id 4), 10 ml mayo (id 5), 10 g salad leaves (id 7), 20 g tomatoes (id 10)
    await db.insert('product_recipe_items', {'recipe_version_id': 3, 'ingredient_id': 2, 'quantity': 1.0, 'unit': 'pieces'});
    await db.insert('product_recipe_items', {'recipe_version_id': 3, 'ingredient_id': 4, 'quantity': 1.0, 'unit': 'pieces'});
    await db.insert('product_recipe_items', {'recipe_version_id': 3, 'ingredient_id': 5, 'quantity': 10.0, 'unit': 'ml'});
    await db.insert('product_recipe_items', {'recipe_version_id': 3, 'ingredient_id': 7, 'quantity': 10.0, 'unit': 'grams'});
    await db.insert('product_recipe_items', {'recipe_version_id': 3, 'ingredient_id': 10, 'quantity': 20.0, 'unit': 'grams'});

    // Chinese Rolls: 1 catering roll (id 12)
    await db.insert('product_recipe_items', {'recipe_version_id': 4, 'ingredient_id': 12, 'quantity': 1.0, 'unit': 'pieces'});

    // 5. App Settings
    await db.insert('app_settings', {'key': 'business_name', 'value': 'Morning Cafe'});
    await db.insert('app_settings', {'key': 'business_location', 'value': 'Richmo Pizzeria - Suwarapola Branch, Suwarapola, Piliyandala, Sri Lanka'});
    await db.insert('app_settings', {'key': 'currency', 'value': 'LKR'});
    await db.insert('app_settings', {'key': 'timezone', 'value': 'Asia/Colombo'});
    await db.insert('app_settings', {'key': 'theme_mode', 'value': 'system'});
    await db.insert('app_settings', {'key': 'biometric_enabled', 'value': 'false'});
    await db.insert('app_settings', {'key': 'last_backup_date', 'value': ''});
    await db.insert('app_settings', {'key': 'min_margin_threshold', 'value': '30.0'});
    await db.insert('app_settings', {'key': 'chinese_rolls_seeded', 'value': 'true'});
    await db.insert('app_settings', {'key': 'chinese_rolls_pack_seeded', 'value': 'true'});
  }

  /// Execute code inside a transactional block
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action) async {
    final db = await database;
    return await db.transaction(action);
  }

  /// Closes database connection
  Future<void> close() async {
    final db = _database;
    if (db != null) {
      await db.close();
      _database = null;
    }
  }
}
