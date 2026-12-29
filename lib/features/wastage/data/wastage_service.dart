import 'dart:math';
import 'package:sqflite/sqflite.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/services/audit_service.dart';
import '../../inventory/data/inventory_service.dart';

class WastageService {
  final DatabaseHelper _dbHelper;
  final InventoryService _inventoryService;

  WastageService([DatabaseHelper? dbHelper, InventoryService? inventoryService])
      : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _inventoryService = inventoryService ?? InventoryService(dbHelper);

  Future<Map<String, dynamic>> _recordWastageInTxn({
    required Transaction txn,
    required int ingredientId,
    required double quantity,
    String? unit,
    required String reason,
    required String wastageDate,
    int? batchId,
    String? notes,
  }) async {
    final now = DateTime.now().toIso8601String();
    final wasteCode = 'WST-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';

    String wastageUnit = unit ?? 'units';
    if (unit == null) {
      final ingRes = await txn.query('ingredients', where: 'id = ?', whereArgs: [ingredientId]);
      if (ingRes.isNotEmpty) {
        wastageUnit = ingRes.first['measurement_unit'] as String;
      }
    }

    final batchesToUse = <Map<String, dynamic>>[];
    if (batchId != null) {
      final bRes = await txn.query('stock_batches', where: 'id = ?', whereArgs: [batchId]);
      if (bRes.isEmpty) throw StateError('Selected batch not found');
      batchesToUse.add(bRes.first);
    } else {
      final eligible = await txn.query(
        'stock_batches',
        where: 'ingredient_id = ? AND remaining_quantity > 0.0001',
        whereArgs: [ingredientId],
        orderBy: 'purchase_date ASC, id ASC',
      );
      batchesToUse.addAll(eligible);
    }

    double remainingToWaste = quantity;
    double totalCost = 0.0;
    int? primaryBatchId = batchId;
    final plannedMovements = <Map<String, dynamic>>[];

    for (final batch in batchesToUse) {
      if (remainingToWaste <= 0.00001) break;
      final bId = batch['id'] as int;
      primaryBatchId ??= bId;
      final remQty = (batch['remaining_quantity'] as num).toDouble();
      if (remQty <= 0.0001) continue;

      final batchCost = (batch['unit_cost'] as num).toDouble();
      final deduct = min(remQty, remainingToWaste);
      final newRem = remQty - deduct;
      final newStatus = newRem <= 0.0001 ? 'depleted' : batch['status'];

      await txn.update(
        'stock_batches',
        {'remaining_quantity': newRem, 'status': newStatus, 'updated_at': now},
        where: 'id = ?',
        whereArgs: [bId],
      );

      final partCost = deduct * batchCost;
      totalCost += partCost;
      remainingToWaste -= deduct;

      plannedMovements.add({
        'batch_id': bId,
        'quantity': -deduct,
        'unit_cost': batchCost,
        'total_cost': partCost,
      });
    }

    if (remainingToWaste > 0.0001) {
      final latest = await txn.query(
        'stock_batches',
        columns: ['unit_cost'],
        where: 'ingredient_id = ?',
        whereArgs: [ingredientId],
        orderBy: 'id DESC',
        limit: 1,
      );
      double fallbackCost = latest.isNotEmpty ? (latest.first['unit_cost'] as num).toDouble() : 0.0;
      if (fallbackCost == 0.0) {
        final ingRow = await txn.query(
          'ingredients',
          columns: ['last_unit_cost'],
          where: 'id = ?',
          whereArgs: [ingredientId],
        );
        if (ingRow.isNotEmpty && ingRow.first['last_unit_cost'] != null) {
          fallbackCost = (ingRow.first['last_unit_cost'] as num).toDouble();
        }
      }
      final defCost = remainingToWaste * fallbackCost;
      totalCost += defCost;
      plannedMovements.add({
        'batch_id': null,
        'quantity': -remainingToWaste,
        'unit_cost': fallbackCost,
        'total_cost': defCost,
      });
    }

    final avgUnitCost = quantity > 0 ? (totalCost / quantity) : 0.0;

    final wasteId = await txn.insert('stock_wastage', {
      'wastage_code': wasteCode,
      'ingredient_id': ingredientId,
      'batch_id': primaryBatchId,
      'quantity': quantity,
      'unit': wastageUnit,
      'unit_cost': avgUnitCost,
      'total_cost': totalCost,
      'reason': reason,
      'wastage_date': wastageDate,
      'notes': notes?.trim(),
      'created_at': now,
    });

    for (final pm in plannedMovements) {
      final movCode = 'MOV-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
      await txn.insert('stock_movements', {
        'movement_code': movCode,
        'ingredient_id': ingredientId,
        'batch_id': pm['batch_id'],
        'movement_type': 'wastage',
        'quantity': pm['quantity'],
        'unit_cost': pm['unit_cost'],
        'total_cost': pm['total_cost'],
        'movement_date': wastageDate,
        'reference_type': 'wastage',
        'reference_id': wasteId,
        'notes': 'Recorded wastage: $reason',
        'created_at': now,
      });
    }

    await AuditService.log(
      actionType: 'insert',
      tableName: 'stock_wastage',
      recordId: wasteId,
      description: 'Recorded wastage of $quantity $wastageUnit ($reason) at cost LKR $totalCost',
      txn: txn,
    );

    return {'id': wasteId, 'total_cost': totalCost};
  }

  Future<int> recordWastage({
    required int ingredientId,
    required double quantity,
    String? unit,
    required String reason,
    required String wastageDate,
    int? batchId,
    String? notes,
  }) async {
    if (quantity <= 0) throw ArgumentError('Wastage quantity must be greater than zero');
    final db = await _dbHelper.database;
    return await db.transaction((txn) async {
      final res = await _recordWastageInTxn(
        txn: txn,
        ingredientId: ingredientId,
        quantity: quantity,
        unit: unit,
        reason: reason,
        wastageDate: wastageDate,
        batchId: batchId,
        notes: notes,
      );
      return res['id'] as int;
    });
  }

  /// Commits multiple end-of-day wastage entries in a single atomic transaction and returns total wastage cost.
  Future<double> recordBatchWastage(
    List<Map<String, dynamic>> entries, {
    required String reason,
    required String wastageDate,
    String? notes,
  }) async {
    final validEntries = entries.where((e) => (e['quantity'] as num).toDouble() > 0).toList();
    if (validEntries.isEmpty) {
      throw ArgumentError('At least one wastage quantity must be greater than zero');
    }

    final db = await _dbHelper.database;
    return await db.transaction((txn) async {
      double grandCost = 0.0;
      for (final entry in validEntries) {
        final res = await _recordWastageInTxn(
          txn: txn,
          ingredientId: entry['ingredient_id'] as int,
          quantity: (entry['quantity'] as num).toDouble(),
          unit: entry['unit'] as String?,
          reason: (entry['reason'] as String?) ?? reason,
          wastageDate: wastageDate,
          notes: notes,
        );
        grandCost += (res['total_cost'] as num).toDouble();
      }
      return grandCost;
    });
  }

  /// Reverses a recorded wastage entry atomically, restoring stock batches and removing the wastage cost entry.
  Future<void> reverseWastage(int wastageId, {required String reason}) async {
    final db = await _dbHelper.database;
    await db.transaction((txn) async {
      final rows = await txn.query('stock_wastage', where: 'id = ?', whereArgs: [wastageId]);
      if (rows.isEmpty) {
        throw StateError('Wastage record not found or already reversed.');
      }
      final w = rows.first;

      await _inventoryService.reverseMovementsForReference(
        txn: txn,
        referenceType: 'wastage',
        referenceId: wastageId,
        reversalReason: reason,
      );

      await txn.delete('stock_wastage', where: 'id = ?', whereArgs: [wastageId]);

      await AuditService.log(
        actionType: 'reverse',
        tableName: 'stock_wastage',
        recordId: wastageId,
        oldValues: w,
        description: 'Reversed wastage #$wastageId ($reason)',
        txn: txn,
      );
    });
  }

  Future<List<Map<String, dynamic>>> getWastageList({String? startDate, String? endDate}) async {
    final db = await _dbHelper.database;
    String whereClause = '1=1';
    final args = <dynamic>[];

    if (startDate != null) {
      whereClause += ' AND sw.wastage_date >= ?';
      args.add(startDate);
    }
    if (endDate != null) {
      whereClause += ' AND sw.wastage_date <= ?';
      args.add(endDate);
    }

    return await db.rawQuery('''
      SELECT 
        sw.*,
        i.name as ingredient_name
      FROM stock_wastage sw
      JOIN ingredients i ON sw.ingredient_id = i.id
      WHERE $whereClause
      ORDER BY sw.wastage_date DESC, sw.id DESC
    ''', args);
  }
}
