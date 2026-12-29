import 'dart:math';
import 'package:sqflite/sqflite.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/services/audit_service.dart';

class InventoryService {
  final DatabaseHelper _dbHelper;

  InventoryService([DatabaseHelper? dbHelper]) : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  /// Updates active stock batches to 'expired' if their expiry date or usable_end_date has passed
  Future<void> updateBatchExpiryStatuses([String? checkDate]) async {
    final date = checkDate ?? DateTime.now().toIso8601String().substring(0, 10);
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();

    await db.execute('''
      UPDATE stock_batches 
      SET status = 'expired', updated_at = ?
      WHERE status = 'active' 
        AND remaining_quantity > 0.0001
        AND (
          (use_by_date IS NOT NULL AND use_by_date < ?)
          OR
          (usable_end_date IS NOT NULL AND usable_end_date < ?)
        )
    ''', [now, date, date]);
  }

  /// Consumes ingredient quantity in strict FIFO order from active, non-expired batches
  Future<Map<String, dynamic>> consumeIngredientFIFO({
    required Transaction txn,
    required int ingredientId,
    required double quantityToConsume,
    required String referenceType,
    required int referenceId,
    required String movementDate,
    String? notes,
  }) async {
    if (quantityToConsume <= 0) {
      return {'total_cost': 0.0, 'consumed_quantity': 0.0, 'batches': []};
    }

    final now = DateTime.now().toIso8601String();

    // 1. Refresh expired status for this date
    await txn.execute('''
      UPDATE stock_batches 
      SET status = 'expired', updated_at = ?
      WHERE status = 'active' 
        AND remaining_quantity > 0.0001
        AND (
          (use_by_date IS NOT NULL AND use_by_date < ?)
          OR
          (usable_end_date IS NOT NULL AND usable_end_date < ?)
        )
    ''', [now, movementDate, movementDate]);

    // 2. Fetch active eligible batches in FIFO order (oldest purchase_date first, then lowest id)
    final eligibleBatches = await txn.query(
      'stock_batches',
      where: "ingredient_id = ? AND status = 'active' AND remaining_quantity > 0.0001",
      whereArgs: [ingredientId],
      orderBy: 'purchase_date ASC, id ASC',
    );

    double remainingNeed = quantityToConsume;
    double totalCost = 0.0;
    final consumedBatches = <Map<String, dynamic>>[];

    for (final b in eligibleBatches) {
      if (remainingNeed <= 0.00001) break;

      final batchId = b['id'] as int;
      final remQty = (b['remaining_quantity'] as num).toDouble();
      final unitCost = (b['unit_cost'] as num).toDouble();

      final deduct = min(remQty, remainingNeed);
      final cost = deduct * unitCost;
      final newRem = remQty - deduct;
      final newStatus = (newRem <= 0.0001) ? 'depleted' : 'active';

      await txn.update(
        'stock_batches',
        {
          'remaining_quantity': newRem,
          'status': newStatus,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [batchId],
      );

      final movCode = 'MOV-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
      final movType = referenceType == 'sale'
          ? 'sales_consumption'
          : (referenceType == 'wastage' ? 'wastage' : 'stock_adjustment');

      await txn.insert('stock_movements', {
        'movement_code': movCode,
        'ingredient_id': ingredientId,
        'batch_id': batchId,
        'movement_type': movType,
        'quantity': -deduct,
        'unit_cost': unitCost,
        'total_cost': cost,
        'movement_date': movementDate,
        'reference_type': referenceType,
        'reference_id': referenceId,
        'notes': notes ?? 'FIFO consumption from batch ${b['batch_code']}',
        'created_at': now,
      });

      totalCost += cost;
      remainingNeed -= deduct;

      consumedBatches.add({
        'batch_id': batchId,
        'batch_code': b['batch_code'],
        'quantity': deduct,
        'unit_cost': unitCost,
        'cost': cost,
      });
    }

    // If stock shortage occurred, log unbatched deficit at latest known unit cost
    if (remainingNeed > 0.0001) {
      final latest = await txn.query(
        'stock_batches',
        columns: ['unit_cost'],
        where: 'ingredient_id = ?',
        whereArgs: [ingredientId],
        orderBy: 'id DESC',
        limit: 1,
      );
      final fallbackCost = latest.isNotEmpty ? (latest.first['unit_cost'] as num).toDouble() : 0.0;
      final deficitCost = remainingNeed * fallbackCost;

      final movCode = 'DEF-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
      await txn.insert('stock_movements', {
        'movement_code': movCode,
        'ingredient_id': ingredientId,
        'batch_id': null,
        'movement_type': 'stock_adjustment',
        'quantity': -remainingNeed,
        'unit_cost': fallbackCost,
        'total_cost': deficitCost,
        'movement_date': movementDate,
        'reference_type': referenceType,
        'reference_id': referenceId,
        'notes': 'Unbatched consumption deficit (stock shortage)',
        'created_at': now,
      });

      totalCost += deficitCost;
      consumedBatches.add({
        'batch_id': null,
        'batch_code': 'DEFICIT',
        'quantity': remainingNeed,
        'unit_cost': fallbackCost,
        'cost': deficitCost,
      });
    }

    return {
      'total_cost': totalCost,
      'consumed_quantity': quantityToConsume,
      'batches': consumedBatches,
    };
  }

  /// Reverses all net un-reversed stock movements for a given reference (e.g. edited sale or cancelled purchase)
  Future<void> reverseMovementsForReference({
    required Transaction txn,
    required String referenceType,
    required int referenceId,
    required String reversalReason,
  }) async {
    // Group across all movements (including prior corrections) so repeated edits never double-reverse
    final grouped = await txn.rawQuery('''
      SELECT 
        ingredient_id,
        batch_id,
        unit_cost,
        MAX(CASE WHEN movement_type != 'correction' THEN movement_date ELSE NULL END) as orig_date,
        MAX(movement_date) as any_date,
        COALESCE(SUM(quantity), 0.0) as net_qty,
        COALESCE(SUM(CASE WHEN quantity > 0 THEN total_cost ELSE -total_cost END), 0.0) as net_signed_cost
      FROM stock_movements
      WHERE reference_type = ? AND reference_id = ?
      GROUP BY ingredient_id, batch_id, unit_cost
    ''', [referenceType, referenceId]);

    final now = DateTime.now().toIso8601String();
    final today = now.substring(0, 10);

    for (final g in grouped) {
      final netQty = (g['net_qty'] as num).toDouble();
      if (netQty.abs() <= 0.00001) continue;

      final batchId = g['batch_id'] as int?;
      final ingredientId = g['ingredient_id'] as int;
      final unitCost = (g['unit_cost'] as num).toDouble();
      final totalCostAbs = (g['net_signed_cost'] as num).toDouble().abs();
      final moveDate = (g['orig_date'] as String?) ?? (g['any_date'] as String?) ?? today;

      if (netQty < 0) {
        // Net deduction: restore quantity back to batch
        final restoreQty = netQty.abs();
        if (batchId != null) {
          await txn.execute('''
            UPDATE stock_batches 
            SET remaining_quantity = remaining_quantity + ?, status = 'active', updated_at = ?
            WHERE id = ?
          ''', [restoreQty, now, batchId]);
        }

        final corrCode = 'CORR-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
        await txn.insert('stock_movements', {
          'movement_code': corrCode,
          'ingredient_id': ingredientId,
          'batch_id': batchId,
          'movement_type': 'correction',
          'quantity': restoreQty,
          'unit_cost': unitCost,
          'total_cost': totalCostAbs,
          'movement_date': moveDate,
          'reference_type': referenceType,
          'reference_id': referenceId,
          'notes': 'Reversal of $referenceType #$referenceId: $reversalReason',
          'created_at': now,
        });
      } else {
        // Net addition (like purchase or opening): deduct quantity from batch
        final deductQty = netQty;
        if (batchId != null) {
          await txn.execute('''
            UPDATE stock_batches 
            SET remaining_quantity = MAX(0, remaining_quantity - ?),
                status = CASE WHEN remaining_quantity - ? <= 0.0001 THEN 'depleted' ELSE status END,
                updated_at = ?
            WHERE id = ?
          ''', [deductQty, deductQty, now, batchId]);
        }

        final corrCode = 'CORR-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
        await txn.insert('stock_movements', {
          'movement_code': corrCode,
          'ingredient_id': ingredientId,
          'batch_id': batchId,
          'movement_type': 'correction',
          'quantity': -deductQty,
          'unit_cost': unitCost,
          'total_cost': totalCostAbs,
          'movement_date': moveDate,
          'reference_type': referenceType,
          'reference_id': referenceId,
          'notes': 'Reversal of $referenceType #$referenceId: $reversalReason',
          'created_at': now,
        });
      }
    }
  }

  /// Records opening stock for an ingredient
  Future<int> recordOpeningStock({
    required int ingredientId,
    required double quantity,
    required double unitCost,
    required String date,
    int? usableDurationDays,
    String? useByDate,
    String? notes,
  }) async {
    if (quantity <= 0) throw ArgumentError('Quantity must be greater than zero');
    if (unitCost < 0) throw ArgumentError('Unit cost cannot be negative');

    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();

    String? usableEndDate;
    if (usableDurationDays != null && usableDurationDays > 0) {
      final parsedDate = DateTime.parse(date);
      usableEndDate = parsedDate.add(Duration(days: usableDurationDays - 1)).toIso8601String().substring(0, 10);
    }

    return await db.transaction((txn) async {
      final batchCode = 'OPEN-$ingredientId-${DateTime.now().millisecondsSinceEpoch}';
      final batchId = await txn.insert('stock_batches', {
        'batch_code': batchCode,
        'ingredient_id': ingredientId,
        'purchase_item_id': null,
        'source_type': 'opening_stock',
        'purchase_date': date,
        'initial_quantity': quantity,
        'remaining_quantity': quantity,
        'unit_cost': unitCost,
        'use_by_date': useByDate,
        'usable_duration_days': usableDurationDays,
        'usable_end_date': usableEndDate,
        'status': 'active',
        'notes': notes ?? 'Opening stock balance',
        'created_at': now,
        'updated_at': now,
      });

      final movCode = 'MOV-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
      await txn.insert('stock_movements', {
        'movement_code': movCode,
        'ingredient_id': ingredientId,
        'batch_id': batchId,
        'movement_type': 'opening_stock',
        'quantity': quantity,
        'unit_cost': unitCost,
        'total_cost': quantity * unitCost,
        'movement_date': date,
        'reference_type': 'opening_stock',
        'reference_id': batchId,
        'notes': notes ?? 'Initial opening stock',
        'created_at': now,
      });

      await AuditService.log(
        actionType: 'insert',
        tableName: 'stock_batches',
        recordId: batchId,
        description: 'Recorded opening stock: $quantity units at LKR $unitCost for ingredient $ingredientId',
        txn: txn,
      );

      return batchId;
    });
  }

  /// Performs physical stock count reconciliation
  Future<int> performStockReconciliation({
    required String countDate,
    required List<Map<String, dynamic>> counts,
    String? notes,
  }) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();
    final countCode = 'STK-COUNT-${DateTime.now().millisecondsSinceEpoch}';

    return await db.transaction((txn) async {
      final countId = await txn.insert('stock_counts', {
        'count_code': countCode,
        'count_date': countDate,
        'status': 'completed',
        'notes': notes?.trim(),
        'created_at': now,
      });

      for (final item in counts) {
        final ingredientId = item['ingredient_id'] as int;
        final physicalQty = (item['physical_quantity'] as num).toDouble();

        // Calculate current system quantity from movement ledger
        final moveRes = await txn.rawQuery('''
          SELECT COALESCE(SUM(quantity), 0) as balance 
          FROM stock_movements 
          WHERE ingredient_id = ? AND movement_date <= ?
        ''', [ingredientId, countDate]);
        final systemQty = (moveRes.first['balance'] as num).toDouble();
        final diff = physicalQty - systemQty;

        if (diff.abs() > 0.0001) {
          // Latest unit cost
          final costRes = await txn.rawQuery('''
            SELECT unit_cost FROM stock_batches WHERE ingredient_id = ? ORDER BY id DESC LIMIT 1
          ''', [ingredientId]);
          final unitCost = costRes.isNotEmpty ? (costRes.first['unit_cost'] as num).toDouble() : 0.0;
          final adjValue = diff.abs() * unitCost;

          await txn.insert('stock_count_items', {
            'stock_count_id': countId,
            'ingredient_id': ingredientId,
            'system_quantity': systemQty,
            'physical_quantity': physicalQty,
            'difference_quantity': diff,
            'unit_cost': unitCost,
            'adjustment_value': adjValue,
            'adjustment_status': 'adjusted',
          });

          if (diff < 0) {
            // Shortage: consume deficit via FIFO
            final shortage = diff.abs();
            await consumeIngredientFIFO(
              txn: txn,
              ingredientId: ingredientId,
              quantityToConsume: shortage,
              referenceType: 'stock_count',
              referenceId: countId,
              movementDate: countDate,
              notes: 'Physical count shortage adjustment (-$shortage)',
            );
          } else {
            // Surplus: create adjustment batch
            final surplus = diff;
            final adjBatchCode = 'ADJ-$ingredientId-${DateTime.now().millisecondsSinceEpoch}';
            final batchId = await txn.insert('stock_batches', {
              'batch_code': adjBatchCode,
              'ingredient_id': ingredientId,
              'source_type': 'adjustment',
              'purchase_date': countDate,
              'initial_quantity': surplus,
              'remaining_quantity': surplus,
              'unit_cost': unitCost,
              'status': 'active',
              'notes': 'Stock count surplus adjustment (+$surplus)',
              'created_at': now,
              'updated_at': now,
            });

            final movCode = 'MOV-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
            await txn.insert('stock_movements', {
              'movement_code': movCode,
              'ingredient_id': ingredientId,
              'batch_id': batchId,
              'movement_type': 'stock_adjustment',
              'quantity': surplus,
              'unit_cost': unitCost,
              'total_cost': surplus * unitCost,
              'movement_date': countDate,
              'reference_type': 'stock_count',
              'reference_id': countId,
              'notes': 'Physical count surplus adjustment (+$surplus)',
              'created_at': now,
            });
          }
        }
      }

      await AuditService.log(
        actionType: 'reconciliation',
        tableName: 'stock_counts',
        recordId: countId,
        description: 'Completed physical stock count reconciliation on $countDate',
        txn: txn,
      );

      return countId;
    });
  }

  /// Returns batches for an ingredient or all batches
  Future<List<Map<String, dynamic>>> getStockBatches({int? ingredientId, String? status}) async {
    final db = await _dbHelper.database;
    String whereClause = '1=1';
    final args = <dynamic>[];

    if (ingredientId != null) {
      whereClause += ' AND sb.ingredient_id = ?';
      args.add(ingredientId);
    }
    if (status != null) {
      whereClause += ' AND sb.status = ?';
      args.add(status);
    }

    return await db.rawQuery('''
      SELECT 
        sb.*,
        i.name as ingredient_name,
        i.measurement_unit as stock_unit
      FROM stock_batches sb
      JOIN ingredients i ON sb.ingredient_id = i.id
      WHERE $whereClause
      ORDER BY sb.purchase_date ASC, sb.id ASC
    ''', args);
  }

  /// Calculates total inventory valuation across active batches
  Future<double> getTotalInventoryValuation() async {
    final db = await _dbHelper.database;
    final res = await db.rawQuery('''
      SELECT COALESCE(SUM(remaining_quantity * unit_cost), 0.0) as total_val
      FROM stock_batches
      WHERE status = 'active' AND remaining_quantity > 0.0001
    ''');
    return (res.first['total_val'] as num).toDouble();
  }

  /// Returns full inventory dashboard data with warnings
  Future<List<Map<String, dynamic>>> getInventoryDashboard([String? targetDate]) async {
    final date = targetDate ?? DateTime.now().toIso8601String().substring(0, 10);
    await updateBatchExpiryStatuses(date);

    final db = await _dbHelper.database;
    final rows = await db.rawQuery('''
      SELECT 
        i.id,
        i.name,
        i.measurement_unit,
        i.category,
        i.min_stock_level,
        i.prep_target_quantity,
        i.units_per_pack,
        i.last_unit_cost,
        i.default_storage_info,
        i.is_active,
        COALESCE(SUM(CASE WHEN sb.status = 'active' THEN sb.remaining_quantity ELSE 0 END), 0) as usable_stock,
        COALESCE(SUM(CASE WHEN sb.status = 'expired' THEN sb.remaining_quantity ELSE 0 END), 0) as expired_stock,
        COALESCE(SUM(sb.remaining_quantity), 0) as total_current_stock,
        COALESCE(SUM(CASE WHEN sb.status = 'active' THEN sb.remaining_quantity * sb.unit_cost ELSE 0 END), 0) as inventory_value,
        MIN(CASE WHEN sb.status = 'active' AND sb.remaining_quantity > 0.0001 THEN COALESCE(sb.use_by_date, sb.usable_end_date) ELSE NULL END) as next_expiry_date
      FROM ingredients i
      LEFT JOIN stock_batches sb ON i.id = sb.ingredient_id AND sb.remaining_quantity > 0.0001
      WHERE i.is_active = 1
      GROUP BY i.id
      ORDER BY i.name ASC
    ''');

    return rows;
  }

  /// Helper to consume stock FIFO directly without manual transaction handling
  Future<double> consumeStockFIFO({
    required int ingredientId,
    required double requiredQuantity,
    required String transactionType,
    required int referenceId,
    required String transactionDate,
    String? notes,
  }) async {
    final db = await _dbHelper.database;
    return await db.transaction((txn) async {
      final res = await consumeIngredientFIFO(
        txn: txn,
        ingredientId: ingredientId,
        quantityToConsume: requiredQuantity,
        referenceType: transactionType,
        referenceId: referenceId,
        movementDate: transactionDate,
        notes: notes,
      );
      return (res['total_cost'] as num).toDouble();
    });
  }

  /// Helper to return current active usable stock quantity for an ingredient
  Future<double> getUsableStock(int ingredientId, [String? checkDate]) async {
    await updateBatchExpiryStatuses(checkDate);
    final batches = await getStockBatches(ingredientId: ingredientId, status: 'active');
    double total = 0.0;
    for (final b in batches) {
      total += (b['remaining_quantity'] as num).toDouble();
    }
    return total;
  }

  /// Updates the pre-open morning target stock quantity for an ingredient.
  Future<void> setPrepTargetQuantity(int ingredientId, double targetQuantity) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();
    await db.update(
      'ingredients',
      {
        'prep_target_quantity': targetQuantity < 0 ? 0.0 : targetQuantity,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [ingredientId],
    );
  }

  /// Returns stock movements newest-first with active/reversed status for the Stock Movement Ledger UI.
  Future<List<Map<String, dynamic>>> getStockMovementsLedger({int limit = 150}) async {
    final db = await _dbHelper.database;
    return await db.rawQuery('''
      SELECT
        sm.*,
        i.name as ingredient_name,
        i.measurement_unit as stock_unit,
        CASE
          WHEN sm.movement_type = 'correction' THEN 0
          WHEN sm.reference_type = 'purchase' AND EXISTS (
            SELECT 1 FROM purchases p WHERE p.id = sm.reference_id AND p.status IN ('reversed', 'cancelled')
          ) THEN 1
          WHEN sm.reference_type = 'wastage' AND NOT EXISTS (
            SELECT 1 FROM stock_wastage sw WHERE sw.id = sm.reference_id
          ) THEN 1
          WHEN sm.reference_type = 'sale' AND (
            EXISTS (
              SELECT 1 FROM daily_sales ds WHERE ds.id = sm.reference_id AND ds.notes LIKE 'CANCELLED:%'
            )
            OR EXISTS (
              SELECT 1 FROM stock_movements c
              WHERE c.reference_type = 'sale' AND c.reference_id = sm.reference_id
                AND c.ingredient_id = sm.ingredient_id
                AND c.movement_type = 'correction' AND c.id > sm.id
            )
          ) THEN 1
          WHEN sm.reference_type = 'opening_stock' AND EXISTS (
            SELECT 1 FROM stock_movements c
            WHERE c.reference_type = 'opening_stock' AND c.reference_id = sm.reference_id
              AND c.movement_type = 'correction' AND c.id > sm.id
          ) THEN 1
          WHEN EXISTS (
            SELECT 1 FROM stock_movements c
            WHERE c.reference_type = 'movement_reversal' AND c.reference_id = sm.id
              AND c.movement_type = 'correction'
          ) THEN 1
          WHEN sm.reference_type = 'stock_count' AND EXISTS (
            SELECT 1 FROM stock_movements c
            WHERE c.reference_type = 'stock_count' AND c.reference_id = sm.reference_id
              AND c.ingredient_id = sm.ingredient_id
              AND c.movement_type = 'correction' AND c.id > sm.id
          ) THEN 1
          ELSE 0
        END as is_reversed
      FROM stock_movements sm
      JOIN ingredients i ON sm.ingredient_id = i.id
      ORDER BY sm.movement_date DESC, sm.id DESC
      LIMIT ?
    ''', [limit]);
  }

  /// Reverses an opening stock batch if none of its quantity has been consumed yet.
  Future<void> reverseOpeningStock(int batchId, {required String reason}) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      final rows = await txn.query('stock_batches', where: 'id = ?', whereArgs: [batchId]);
      if (rows.isEmpty) {
        throw StateError('Opening stock batch not found.');
      }
      final b = rows.first;
      final initial = (b['initial_quantity'] as num).toDouble();
      final remaining = (b['remaining_quantity'] as num).toDouble();
      if (remaining <= 0.0001 && b['status'] == 'depleted') {
        throw StateError('Opening stock batch is already reversed or depleted.');
      }
      if (remaining + 0.0001 < initial) {
        final consumed = initial - remaining;
        throw StateError(
          'Cannot reverse opening stock: ${consumed.toStringAsFixed(consumed % 1 == 0 ? 0 : 1)} units were already consumed.',
        );
      }

      await reverseMovementsForReference(
        txn: txn,
        referenceType: 'opening_stock',
        referenceId: batchId,
        reversalReason: reason,
      );

      await txn.update(
        'stock_batches',
        {'remaining_quantity': 0.0, 'status': 'depleted', 'updated_at': now},
        where: 'id = ?',
        whereArgs: [batchId],
      );

      await AuditService.log(
        actionType: 'reverse',
        tableName: 'stock_batches',
        recordId: batchId,
        description: 'Reversed opening stock batch #$batchId ($reason)',
        txn: txn,
      );
    });
  }

  /// Reverses a single non-purchase/non-sale/non-wastage stock adjustment movement row safely.
  Future<void> reverseSingleStockAdjustment(int movementId, {required String reason}) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      final rows = await txn.query('stock_movements', where: 'id = ?', whereArgs: [movementId]);
      if (rows.isEmpty) throw StateError('Stock movement not found.');
      final m = rows.first;

      if (m['movement_type'] == 'correction') {
        throw StateError('Cannot reverse a correction entry.');
      }

      final alreadyReversed = await txn.query(
        'stock_movements',
        where: "reference_type = 'movement_reversal' AND reference_id = ? AND movement_type = 'correction'",
        whereArgs: [movementId],
      );
      if (alreadyReversed.isNotEmpty) {
        throw StateError('This stock movement has already been reversed.');
      }

      final qty = (m['quantity'] as num).toDouble();
      final batchId = m['batch_id'] as int?;
      final ingredientId = m['ingredient_id'] as int;
      final unitCost = (m['unit_cost'] as num).toDouble();
      final totalCost = (m['total_cost'] as num).toDouble().abs();
      final moveDate = m['movement_date'] as String;

      if (qty > 0) {
        // Reversing an addition -> verify batch still holds enough stock
        if (batchId != null) {
          final batches = await txn.query('stock_batches', where: 'id = ?', whereArgs: [batchId]);
          if (batches.isNotEmpty) {
            final rem = (batches.first['remaining_quantity'] as num).toDouble();
            if (rem + 0.0001 < qty) {
              throw StateError(
                'Cannot reverse this addition: part of the batch (${(qty - rem).toStringAsFixed(1)}) was already consumed.',
              );
            }
            final nextRem = max(0.0, rem - qty);
            await txn.update(
              'stock_batches',
              {
                'remaining_quantity': nextRem,
                'status': nextRem <= 0.0001 ? 'depleted' : 'active',
                'updated_at': now,
              },
              where: 'id = ?',
              whereArgs: [batchId],
            );
          }
        }
      } else if (qty < 0 && batchId != null) {
        // Reversing a deduction -> restore quantity to batch
        final restoreQty = qty.abs();
        await txn.execute('''
          UPDATE stock_batches
          SET remaining_quantity = remaining_quantity + ?, status = 'active', updated_at = ?
          WHERE id = ?
        ''', [restoreQty, now, batchId]);
      }

      final corrCode = 'CORR-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
      await txn.insert('stock_movements', {
        'movement_code': corrCode,
        'ingredient_id': ingredientId,
        'batch_id': batchId,
        'movement_type': 'correction',
        'quantity': -qty,
        'unit_cost': unitCost,
        'total_cost': totalCost,
        'movement_date': moveDate,
        'reference_type': 'movement_reversal',
        'reference_id': movementId,
        'notes': 'Reversed movement #$movementId: $reason',
        'created_at': now,
      });

      await AuditService.log(
        actionType: 'reverse',
        tableName: 'stock_movements',
        recordId: movementId,
        description: 'Reversed stock movement #$movementId ($reason)',
        txn: txn,
      );
    });
  }

  /// Helper to return all batches for an ingredient
  Future<List<Map<String, dynamic>>> getBatchDetails(int ingredientId) async {
    return await getStockBatches(ingredientId: ingredientId);
  }
}
