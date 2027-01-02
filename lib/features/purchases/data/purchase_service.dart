import 'dart:math';
import '../../../core/constants/app_constants.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/services/audit_service.dart';
import '../../ingredients/data/ingredient_service.dart';
import '../../inventory/data/inventory_service.dart';

class PurchaseService {
  final DatabaseHelper _dbHelper;
  final IngredientService _ingredientService;
  final InventoryService _inventoryService;

  PurchaseService([
    DatabaseHelper? dbHelper,
    IngredientService? ingredientService,
    InventoryService? inventoryService,
  ])  : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _ingredientService = ingredientService ?? IngredientService(dbHelper),
        _inventoryService = inventoryService ?? InventoryService(dbHelper);

  static String resolvePaymentStatusFromTerms(String? paymentTerms, [String fallback = 'paid']) {
    if (paymentTerms == AppConstants.paymentTermCredit14) return 'pending';
    if (paymentTerms == AppConstants.paymentTermCod || paymentTerms == AppConstants.paymentTermPaidAdvance) {
      return 'paid';
    }
    return fallback;
  }

  static String resolvePaymentTermsFromStatus(String? paymentTerms, String? paymentStatus) {
    if (paymentTerms != null && AppConstants.paymentTermsLabels.containsKey(paymentTerms)) {
      return paymentTerms;
    }
    if ((paymentStatus ?? '').toLowerCase() == 'pending') {
      return AppConstants.paymentTermCredit14;
    }
    return AppConstants.paymentTermCod;
  }

  /// Returns positive per-unit cost drift above previous confirmed batch, or null if no upward drift.
  static double? computePriceDrift(double enteredPerUnitCost, double? previousPerUnitCost) {
    if (previousPerUnitCost == null || previousPerUnitCost <= 0 || enteredPerUnitCost <= 0) {
      return null;
    }
    final diff = enteredPerUnitCost - previousPerUnitCost;
    return diff > 0.001 ? diff : null;
  }

  Future<int> recordPurchase({
    String? referenceNo,
    required String purchaseDate,
    String? supplierName,
    String? invoiceNumber,
    String paymentStatus = 'paid',
    String? paymentTerms,
    String? paymentMethod,
    required List<Map<String, dynamic>> items,
    String? notes,
  }) async {
    final ref = referenceNo ?? invoiceNumber ?? 'INFLOW-${DateTime.now().millisecondsSinceEpoch}';
    final formattedItems = items.map((it) {
      return {
        'ingredient_id': it['ingredient_id'],
        'package_quantity': it['quantity'] ?? it['package_quantity'] ?? 1.0,
        'package_unit': it['package_unit'] ?? it['unit'] ?? 'pcs',
        'conversion_multiplier': it['conversion_multiplier'] ?? it['pieces_per_pack'],
        'total_cost': it['total_cost'] ?? ((it['quantity'] as num).toDouble() * (it['unit_price'] as num).toDouble()),
        'category': it['category'],
        'usable_duration_days': it['usable_duration_days'],
        'use_by_date': it['use_by_date'],
      };
    }).toList();

    return await createPurchase(
      referenceNo: ref,
      purchaseDate: purchaseDate,
      supplierName: supplierName,
      paymentStatus: paymentStatus,
      paymentTerms: paymentTerms,
      items: formattedItems,
      notes: notes,
    );
  }

  Future<int> createPurchase({
    String? referenceNo,
    required String purchaseDate,
    String? supplierName,
    String paymentStatus = 'paid',
    String? paymentTerms,
    required List<Map<String, dynamic>> items,
    String? notes,
  }) async {
    if (items.isEmpty) throw ArgumentError('Purchase must contain at least one item');
    final trimmedRef = referenceNo?.trim() ?? '';
    final resolvedRef = trimmedRef.isNotEmpty
        ? trimmedRef
        : 'INFLOW-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(900) + 100}';

    final resolvedTerms = resolvePaymentTermsFromStatus(paymentTerms, paymentStatus);
    final resolvedPaymentStatus = paymentTerms != null
        ? resolvePaymentStatusFromTerms(paymentTerms, paymentStatus)
        : paymentStatus;

    // Pre-calculate conversions before transaction to avoid nested DB connection locks
    final resolvedItems = <Map<String, dynamic>>[];
    for (final it in items) {
      final ingredientId = it['ingredient_id'] as int;
      final pkgQty = (it['package_quantity'] as num).toDouble();
      final pkgUnit = it['package_unit'] as String;
      final totalCost = (it['total_cost'] as num).toDouble();
      final durationDays = it['usable_duration_days'] as int?;
      final useByDate = it['use_by_date'] as String?;
      final category = it['category'] as String?;

      final conv = await _ingredientService.convertPackageToStock(
        ingredientId: ingredientId,
        packageUnit: pkgUnit,
        packageQuantity: pkgQty,
      );

      final customMult = (it['conversion_multiplier'] as num?)?.toDouble();
      final multiplier = (customMult != null && customMult > 0)
          ? customMult
          : (conv['multiplier'] as num).toDouble();
      final stockQty = pkgQty * multiplier;
      final stockUnit = conv['stock_unit'] as String;
      final unitCost = stockQty > 0 ? (totalCost / stockQty) : 0.0;

      String? usableEndDate;
      if (durationDays != null && durationDays > 0) {
        final pDate = DateTime.parse(purchaseDate);
        usableEndDate = pDate.add(Duration(days: durationDays - 1)).toIso8601String().substring(0, 10);
      }

      resolvedItems.add({
        'ingredient_id': ingredientId,
        'package_quantity': pkgQty,
        'package_unit': pkgUnit,
        'total_cost': totalCost,
        'usable_duration_days': durationDays,
        'use_by_date': useByDate,
        'usable_end_date': usableEndDate,
        'stock_quantity': stockQty,
        'conversion_multiplier': multiplier,
        'stock_unit': stockUnit,
        'unit_cost': unitCost,
        'category': category,
      });
    }

    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();
    final settledAt = resolvedPaymentStatus == 'paid' ? now : null;

    return await db.transaction((txn) async {
      final purchaseId = await txn.insert('purchases', {
        'reference_no': resolvedRef,
        'purchase_date': purchaseDate,
        'supplier_name': supplierName?.trim(),
        'status': 'confirmed',
        'total_amount': 0.0,
        'payment_status': resolvedPaymentStatus,
        'payment_terms': resolvedTerms,
        'settled_at': settledAt,
        'notes': notes?.trim(),
        'created_at': now,
        'updated_at': now,
      });

      double totalPurchaseAmount = 0.0;

      for (final it in resolvedItems) {
        final ingredientId = it['ingredient_id'] as int;
        final pkgQty = (it['package_quantity'] as num).toDouble();
        final pkgUnit = it['package_unit'] as String;
        final totalCost = (it['total_cost'] as num).toDouble();
        final durationDays = it['usable_duration_days'] as int?;
        final useByDate = it['use_by_date'] as String?;
        final stockQty = (it['stock_quantity'] as num).toDouble();
        final multiplier = (it['conversion_multiplier'] as num).toDouble();
        final stockUnit = it['stock_unit'] as String;
        final unitCost = (it['unit_cost'] as num).toDouble();
        final usableEndDate = it['usable_end_date'] as String?;
        final category = it['category'] as String?;

        final itemId = await txn.insert('purchase_items', {
          'purchase_id': purchaseId,
          'ingredient_id': ingredientId,
          'package_quantity': pkgQty,
          'package_unit': pkgUnit,
          'conversion_multiplier': multiplier,
          'stock_quantity': stockQty,
          'stock_unit': stockUnit,
          'total_cost': totalCost,
          'unit_cost': unitCost,
          'usable_duration_days': durationDays,
          'use_by_date': useByDate,
          'created_at': now,
        });

        final batchCode = 'BAT-$purchaseId-$itemId-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(999)}';
        final batchId = await txn.insert('stock_batches', {
          'batch_code': batchCode,
          'ingredient_id': ingredientId,
          'purchase_item_id': itemId,
          'source_type': 'purchase',
          'purchase_date': purchaseDate,
          'initial_quantity': stockQty,
          'remaining_quantity': stockQty,
          'unit_cost': unitCost,
          'use_by_date': useByDate,
          'usable_duration_days': durationDays,
          'usable_end_date': usableEndDate,
          'status': 'active',
          'notes': 'Inflow batch $itemId',
          'created_at': now,
          'updated_at': now,
        });

        final movCode = 'MOV-${DateTime.now().millisecondsSinceEpoch}-${Random().nextInt(9999)}';
        await txn.insert('stock_movements', {
          'movement_code': movCode,
          'ingredient_id': ingredientId,
          'batch_id': batchId,
          'movement_type': 'purchase',
          'quantity': stockQty,
          'unit_cost': unitCost,
          'total_cost': totalCost,
          'movement_date': purchaseDate,
          'reference_type': 'purchase',
          'reference_id': purchaseId,
          'notes': 'Stock inflow receipt',
          'created_at': now,
        });

        // Update latest unit cost and optional category on ingredient record
        final lowerPkg = pkgUnit.toLowerCase();
        await txn.update(
          'ingredients',
          {
            'last_unit_cost': unitCost,
            if (category != null && category.trim().isNotEmpty) 'category': category.trim(),
            if ((lowerPkg == 'pack' || lowerPkg == 'tub' || lowerPkg == 'bundle') && multiplier > 1.0)
              'units_per_pack': multiplier,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [ingredientId],
        );

        totalPurchaseAmount += totalCost;
      }

      await txn.update(
        'purchases',
        {'total_amount': totalPurchaseAmount},
        where: 'id = ?',
        whereArgs: [purchaseId],
      );

      await AuditService.log(
        actionType: 'insert',
        tableName: 'purchases',
        recordId: purchaseId,
        newValues: {
          'amount': totalPurchaseAmount,
          'supplier': supplierName?.trim(),
          'payment_terms': resolvedTerms,
        },
        description: 'Recorded stock inflow total LKR $totalPurchaseAmount',
        txn: txn,
      );

      return purchaseId;
    });
  }

  Future<double?> getLatestConfirmedUnitCost(int ingredientId) async {
    final db = await _dbHelper.database;
    final res = await db.rawQuery('''
      SELECT pi.unit_cost
      FROM purchase_items pi
      JOIN purchases p ON p.id = pi.purchase_id
      WHERE pi.ingredient_id = ? AND p.status = 'confirmed'
      ORDER BY p.purchase_date DESC, pi.id DESC
      LIMIT 1
    ''', [ingredientId]);
    if (res.isNotEmpty) {
      return (res.first['unit_cost'] as num).toDouble();
    }
    final ing = await db.query(
      'ingredients',
      columns: ['last_unit_cost'],
      where: 'id = ?',
      whereArgs: [ingredientId],
    );
    if (ing.isNotEmpty && ing.first['last_unit_cost'] != null) {
      return (ing.first['last_unit_cost'] as num).toDouble();
    }
    return null;
  }

  Future<void> reversePurchase(
    int purchaseId, {
    required String reason,
    String? note,
  }) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();
    final fullReason = (note != null && note.trim().isNotEmpty)
        ? '$reason: ${note.trim()}'
        : reason;

    await db.transaction((txn) async {
      final existing = await txn.query('purchases', where: 'id = ?', whereArgs: [purchaseId]);
      if (existing.isEmpty) {
        throw StateError('Purchase record not found.');
      }
      final currentStatus = existing.first['status'] as String? ?? 'confirmed';
      if (currentStatus == 'reversed' || currentStatus == 'cancelled') {
        throw StateError('This stock inflow has already been reversed.');
      }

      // Guard against negative stock if any portion of the batch has already been sold/consumed
      final batches = await txn.rawQuery('''
        SELECT sb.id, sb.initial_quantity, sb.remaining_quantity, i.name as ingredient_name, i.measurement_unit
        FROM stock_batches sb
        JOIN purchase_items pi ON pi.id = sb.purchase_item_id
        JOIN ingredients i ON i.id = sb.ingredient_id
        WHERE pi.purchase_id = ?
      ''', [purchaseId]);

      for (final b in batches) {
        final initial = (b['initial_quantity'] as num).toDouble();
        final remaining = (b['remaining_quantity'] as num).toDouble();
        if (remaining + 0.0001 < initial) {
          final consumed = initial - remaining;
          final iName = b['ingredient_name'] as String? ?? 'Item';
          final unit = b['measurement_unit'] as String? ?? 'pcs';
          throw StateError(
            'Cannot reverse $iName: ${consumed.toStringAsFixed(consumed % 1 == 0 ? 0 : 1)} $unit from this batch was already sold or wasted.',
          );
        }
      }

      await _inventoryService.reverseMovementsForReference(
        txn: txn,
        referenceType: 'purchase',
        referenceId: purchaseId,
        reversalReason: fullReason,
      );

      await txn.update(
        'purchases',
        {
          'status': 'reversed',
          'reversed_at': now,
          'reversal_reason': fullReason,
          'settled_at': null,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [purchaseId],
      );

      // Refresh ingredient last_unit_cost to the most recent remaining confirmed purchase
      final affectedItems = await txn.query(
        'purchase_items',
        columns: ['ingredient_id'],
        where: 'purchase_id = ?',
        whereArgs: [purchaseId],
      );
      for (final ai in affectedItems) {
        final ingId = ai['ingredient_id'] as int;
        final prev = await txn.rawQuery('''
          SELECT pi.unit_cost
          FROM purchase_items pi
          JOIN purchases p ON p.id = pi.purchase_id
          WHERE pi.ingredient_id = ? AND p.status = 'confirmed'
          ORDER BY p.purchase_date DESC, pi.id DESC
          LIMIT 1
        ''', [ingId]);
        await txn.update(
          'ingredients',
          {
            'last_unit_cost': prev.isNotEmpty ? (prev.first['unit_cost'] as num).toDouble() : null,
            'updated_at': now,
          },
          where: 'id = ?',
          whereArgs: [ingId],
        );
      }

      await AuditService.log(
        actionType: 'reverse',
        tableName: 'purchases',
        recordId: purchaseId,
        description: 'Reversed stock inflow #$purchaseId ($fullReason)',
        txn: txn,
      );
    });
  }

  Future<void> cancelPurchase(int purchaseId, String reason) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();

    await db.transaction((txn) async {
      await _inventoryService.reverseMovementsForReference(
        txn: txn,
        referenceType: 'purchase',
        referenceId: purchaseId,
        reversalReason: reason,
      );

      await txn.update(
        'purchases',
        {
          'status': 'cancelled',
          'reversed_at': now,
          'reversal_reason': reason,
          'updated_at': now,
        },
        where: 'id = ?',
        whereArgs: [purchaseId],
      );

      await AuditService.log(
        actionType: 'cancel',
        tableName: 'purchases',
        recordId: purchaseId,
        description: 'Cancelled purchase $purchaseId: $reason',
        txn: txn,
      );
    });
  }

  Future<List<Map<String, dynamic>>> getInflowPresets() async {
    final db = await _dbHelper.database;
    return await db.rawQuery('''
      SELECT ip.*, i.name as ingredient_name, i.measurement_unit
      FROM inflow_presets ip
      JOIN ingredients i ON i.id = ip.ingredient_id
      ORDER BY ip.id DESC
    ''');
  }

  Future<int> saveInflowPreset({
    required String name,
    required String supplierName,
    required int ingredientId,
    required double quantity,
    required double unitPrice,
    required String unitMode,
    required String category,
    required String paymentTerms,
  }) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();
    return await db.insert('inflow_presets', {
      'name': name.trim(),
      'supplier_name': supplierName.trim(),
      'ingredient_id': ingredientId,
      'quantity': quantity,
      'unit_price': unitPrice,
      'unit_mode': unitMode,
      'category': category,
      'payment_terms': paymentTerms,
      'created_at': now,
    });
  }

  Future<void> deleteInflowPreset(int id) async {
    final db = await _dbHelper.database;
    await db.delete('inflow_presets', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getSupplierBalances() async {
    final db = await _dbHelper.database;
    final rows = await db.query(
      'purchases',
      where: "status = 'confirmed'",
      orderBy: 'purchase_date DESC, id DESC',
    );

    final bySupplier = <String, Map<String, dynamic>>{};
    for (final p in rows) {
      final rawName = (p['supplier_name'] as String? ?? '').trim();
      final supplier = rawName.isNotEmpty ? rawName : 'Direct Market';
      final amount = (p['total_amount'] as num).toDouble();
      final paymentStatus = (p['payment_status'] as String? ?? 'paid').toLowerCase();
      final isCredit = paymentStatus == 'pending';

      final bucket = bySupplier.putIfAbsent(supplier, () => {
        'supplier_name': supplier,
        'paid_total': 0.0,
        'unpaid_credit_total': 0.0,
        'total_purchases': 0,
        'unpaid_purchase_count': 0,
        'last_purchase_date': p['purchase_date'] as String,
        'last_settled_at': p['settled_at'] as String?,
      });

      bucket['total_purchases'] = (bucket['total_purchases'] as int) + 1;
      if (isCredit) {
        bucket['unpaid_credit_total'] = (bucket['unpaid_credit_total'] as double) + amount;
        bucket['unpaid_purchase_count'] = (bucket['unpaid_purchase_count'] as int) + 1;
      } else {
        bucket['paid_total'] = (bucket['paid_total'] as double) + amount;
        final settled = p['settled_at'] as String?;
        if (settled != null && (bucket['last_settled_at'] == null || settled.compareTo(bucket['last_settled_at'] as String) > 0)) {
          bucket['last_settled_at'] = settled;
        }
      }
    }

    final result = bySupplier.values.toList();
    result.sort((a, b) {
      final cmpCredit = (b['unpaid_credit_total'] as double).compareTo(a['unpaid_credit_total'] as double);
      if (cmpCredit != 0) return cmpCredit;
      return (b['paid_total'] as double).compareTo(a['paid_total'] as double);
    });
    return result;
  }

  Future<void> markSupplierCreditSettled(String supplierName) async {
    final db = await _dbHelper.database;
    final now = DateTime.now().toIso8601String();
    await db.transaction((txn) async {
      final whereClause = supplierName == 'Direct Market'
          ? "status = 'confirmed' AND payment_status = 'pending' AND (supplier_name IS NULL OR TRIM(supplier_name) = '' OR supplier_name = 'Direct Market')"
          : "status = 'confirmed' AND payment_status = 'pending' AND TRIM(supplier_name) = ?";
      final whereArgs = supplierName == 'Direct Market' ? <dynamic>[] : <dynamic>[supplierName.trim()];

      final count = await txn.update(
        'purchases',
        {
          'payment_status': 'paid',
          'settled_at': now,
          'updated_at': now,
        },
        where: whereClause,
        whereArgs: whereArgs,
      );

      await AuditService.log(
        actionType: 'update',
        tableName: 'purchases',
        description: 'Marked $count credit purchases settled for $supplierName',
        txn: txn,
      );
    });
  }

  Future<List<Map<String, dynamic>>> getPurchases({String? startDate, String? endDate}) async {
    final db = await _dbHelper.database;
    String whereClause = '1=1';
    final args = <dynamic>[];

    if (startDate != null) {
      whereClause += ' AND purchase_date >= ?';
      args.add(startDate);
    }
    if (endDate != null) {
      whereClause += ' AND purchase_date <= ?';
      args.add(endDate);
    }

    return await db.query(
      'purchases',
      where: whereClause,
      whereArgs: args,
      orderBy: 'purchase_date DESC, id DESC',
    );
  }

  /// Returns purchases sorted newest-first with their joined line items (`ingredient_name`, quantities, unit cost).
  Future<List<Map<String, dynamic>>> getPurchasesWithItems({String? startDate, String? endDate}) async {
    final purchases = await getPurchases(startDate: startDate, endDate: endDate);
    if (purchases.isEmpty) return [];

    final db = await _dbHelper.database;
    final ids = purchases.map((p) => p['id'] as int).toList();
    final placeholders = List.filled(ids.length, '?').join(',');
    final itemRows = await db.rawQuery('''
      SELECT
        pi.*,
        i.name as ingredient_name,
        i.category as ingredient_category
      FROM purchase_items pi
      JOIN ingredients i ON pi.ingredient_id = i.id
      WHERE pi.purchase_id IN ($placeholders)
      ORDER BY pi.id ASC
    ''', ids);

    final itemsByPurchase = <int, List<Map<String, dynamic>>>{};
    for (final row in itemRows) {
      final pid = row['purchase_id'] as int;
      itemsByPurchase.putIfAbsent(pid, () => []).add(Map<String, dynamic>.from(row));
    }

    return purchases.map((p) {
      final copy = Map<String, dynamic>.from(p);
      copy['items'] = itemsByPurchase[p['id'] as int] ?? <Map<String, dynamic>>[];
      return copy;
    }).toList();
  }

  Future<Map<String, dynamic>?> getPurchaseById(int id) async {
    final db = await _dbHelper.database;
    final res = await db.query('purchases', where: 'id = ?', whereArgs: [id]);
    return res.isNotEmpty ? res.first : null;
  }

  Future<List<Map<String, dynamic>>> getPurchaseItems(int purchaseId) async {
    final db = await _dbHelper.database;
    return await db.rawQuery('''
      SELECT 
        pi.*,
        i.name as ingredient_name
      FROM purchase_items pi
      JOIN ingredients i ON pi.ingredient_id = i.id
      WHERE pi.purchase_id = ?
      ORDER BY pi.id ASC
    ''', [purchaseId]);
  }
}
