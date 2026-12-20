import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sqflite/sqflite.dart';
import '../../features/inventory/data/inventory_service.dart';
import '../../features/purchases/presentation/purchases_screen.dart';
import '../database/database_helper.dart';
import '../theme/app_theme.dart';
import '../utils/formatters.dart';
import 'feedback_service.dart';

class LowStockAlertService {
  static final LowStockAlertService instance = LowStockAlertService();

  static const String keyAlertsEnabled = 'low_stock_alerts_enabled';
  static const MethodChannel _channel = MethodChannel('com.morningcafe.morning_cafe/notifications');

  final DatabaseHelper _dbHelper;
  final InventoryService _inventoryService;

  bool _permissionRequested = false;
  bool _dialogShowing = false;
  String? _lastAlertSignature;

  LowStockAlertService([DatabaseHelper? dbHelper, InventoryService? inventoryService])
      : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _inventoryService = inventoryService ?? InventoryService(dbHelper);

  Future<bool> isAlertsEnabled() async {
    final db = await _dbHelper.database;
    final res = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: [keyAlertsEnabled],
      limit: 1,
    );
    if (res.isEmpty) return true;
    return res.first['value'] != 'false';
  }

  Future<void> setAlertsEnabled(bool enabled) async {
    final db = await _dbHelper.database;
    await db.insert(
      'app_settings',
      {'key': keyAlertsEnabled, 'value': enabled ? 'true' : 'false'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<bool> requestPermission() async {
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      _permissionRequested = true;
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Returns active ingredients whose current usable stock is strictly lower than min_stock_level.
  Future<List<Map<String, dynamic>>> getLowStockIngredients({
    Set<int>? onlyIngredientIds,
    bool requireStockHistory = false,
  }) async {
    final dashboard = await _inventoryService.getInventoryDashboard();

    Set<int>? stockedIds;
    if (requireStockHistory) {
      final db = await _dbHelper.database;
      final rows = await db.rawQuery('SELECT DISTINCT ingredient_id FROM stock_batches');
      stockedIds = rows.map((r) => r['ingredient_id'] as int).toSet();
    }

    return dashboard.where((row) {
      final id = row['id'] as int;
      if (onlyIngredientIds != null && !onlyIngredientIds.contains(id)) return false;
      if (stockedIds != null && !stockedIds.contains(id)) return false;

      final usable = (row['usable_stock'] as num).toDouble();
      final minLevel = (row['min_stock_level'] as num).toDouble();
      return minLevel > 0 && usable < minLevel;
    }).toList();
  }

  String _buildSignature(List<Map<String, dynamic>> items) {
    return items
        .map((i) => '${i['id']}:${(i['usable_stock'] as num).toStringAsFixed(2)}:${(i['min_stock_level'] as num).toStringAsFixed(2)}')
        .join('|');
  }

  Future<bool> _dispatchSystemNotification(List<Map<String, dynamic>> lowItems) async {
    if (lowItems.isEmpty) return false;
    if (!_permissionRequested) {
      await requestPermission();
    }

    final title = lowItems.length == 1
        ? 'Low Stock: ${lowItems.first['name']}'
        : 'Low Stock Alert (${lowItems.length} items)';

    final first = lowItems.first;
    final firstMsg =
        '${first['name']}: ${Formatters.quantity(first['usable_stock'], first['measurement_unit'])} left (min ${Formatters.quantity(first['min_stock_level'], first['measurement_unit'])})';

    final body = lowItems.length == 1
        ? firstMsg
        : '${lowItems.take(3).map((e) => e['name']).join(', ')}${lowItems.length > 3 ? '...' : ''} below minimum stock';

    final lines = lowItems
        .map((it) =>
            '• ${it['name']}: ${Formatters.quantity(it['usable_stock'], it['measurement_unit'])} left (Min ${Formatters.quantity(it['min_stock_level'], it['measurement_unit'])})')
        .join('\n');

    try {
      final shown = await _channel.invokeMethod<bool>('showLowStockNotification', {
        'id': 2001,
        'title': title,
        'body': body,
        'bigText': lines,
      });
      return shown ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Checks low-stock ingredients and triggers both a system heads-up notification
  /// and an in-app popup AlertDialog when [context] is mounted.
  Future<List<Map<String, dynamic>>> notifyIfLowStock({
    BuildContext? context,
    Set<int>? onlyIngredientIds,
    bool requireStockHistory = false,
    bool forcePopup = false,
    bool bypassSetting = false,
    VoidCallback? onRestockPressed,
  }) async {
    if (!bypassSetting && !await isAlertsEnabled()) {
      return [];
    }

    final lowItems = await getLowStockIngredients(
      onlyIngredientIds: onlyIngredientIds,
      requireStockHistory: requireStockHistory,
    );

    if (lowItems.isEmpty) {
      _lastAlertSignature = null;
      return [];
    }

    final sig = _buildSignature(lowItems);
    if (!forcePopup && sig == _lastAlertSignature) {
      return lowItems;
    }
    _lastAlertSignature = sig;

    await _dispatchSystemNotification(lowItems);

    if (context != null && context.mounted && !_dialogShowing) {
      _dialogShowing = true;
      FeedbackService.instance.warningAlert();
      try {
        await showLowStockPopupDialog(
          context,
          lowItems,
          onRestockPressed: onRestockPressed,
        );
      } finally {
        _dialogShowing = false;
      }
    }

    return lowItems;
  }

  static Future<void> showLowStockPopupDialog(
    BuildContext context,
    List<Map<String, dynamic>> lowItems, {
    VoidCallback? onRestockPressed,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (dlgCtx) {
        final isDark = Theme.of(dlgCtx).brightness == Brightness.dark;
        final dangerColor = isDark ? AppColors.highlightRed : AppColors.danger;
        final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;

        return AlertDialog(
          icon: Icon(Icons.notifications_active_rounded, color: dangerColor, size: 34),
          title: Text(
            lowItems.length == 1
                ? 'Low Stock Alert'
                : 'Low Stock Alert (${lowItems.length} Items)',
            style: TextStyle(fontWeight: FontWeight.w800, color: dangerColor),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280, maxWidth: 360),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'The following stock levels have fallen below their minimum threshold:',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                    ),
                  ),
                  const SizedBox(height: 12),
                  ...lowItems.map((it) {
                    final usable = (it['usable_stock'] as num).toDouble();
                    final minStock = (it['min_stock_level'] as num).toDouble();
                    final unit = it['measurement_unit'] as String;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark ? AppColors.darkDangerBackground : const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: dangerColor.withValues(alpha: isDark ? 0.5 : 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.warning_amber_rounded, color: dangerColor, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  it['name'] as String,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: isDark ? AppColors.textDark : AppColors.darkText,
                                  ),
                                ),
                                Text(
                                  'Available: ${Formatters.quantity(usable, unit)} • Min: ${Formatters.quantity(minStock, unit)}',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: dangerColor,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(dlgCtx),
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
              ),
              child: const Text('Dismiss'),
            ),
            ElevatedButton.icon(
              icon: Icon(
                Icons.add_shopping_cart,
                size: 16,
                color: isDark ? AppColors.primaryDark : Colors.white,
              ),
              label: const Text('Restock Now', style: TextStyle(fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: accentColor,
                foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
              ),
              onPressed: () {
                Navigator.pop(dlgCtx);
                if (onRestockPressed != null) {
                  onRestockPressed();
                } else if (context.mounted) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const PurchasesScreen()),
                  );
                }
              },
            ),
          ],
        );
      },
    );
  }
}
