import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../purchases/data/purchase_service.dart';
import '../../sales/data/sales_service.dart';
import '../../wastage/data/wastage_service.dart';
import '../data/inventory_service.dart';

class StockMovementsScreen extends StatefulWidget {
  const StockMovementsScreen({super.key});

  @override
  State<StockMovementsScreen> createState() => _StockMovementsScreenState();
}

class _StockMovementsScreenState extends State<StockMovementsScreen> {
  final InventoryService _inventoryService = InventoryService();
  final PurchaseService _purchaseService = PurchaseService();
  final WastageService _wastageService = WastageService();
  final SalesService _salesService = SalesService();

  List<Map<String, dynamic>> _movements = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadMovements();
  }

  Future<void> _loadMovements() async {
    setState(() => _isLoading = true);
    final rows = await _inventoryService.getStockMovementsLedger();
    if (mounted) {
      setState(() {
        _movements = rows;
        _isLoading = false;
      });
    }
  }

  String _scopeWarningForMovement(Map<String, dynamic> m) {
    final refType = (m['reference_type'] as String? ?? '').toLowerCase();
    final date = m['movement_date'] as String? ?? '';
    switch (refType) {
      case 'purchase':
        return 'This will reverse the linked supplier purchase and deduct its remaining stock back out of inventory.';
      case 'wastage':
        return 'This will restore the wasted quantity back to stock and remove the wastage cost entry.';
      case 'opening_stock':
        return 'This will reverse the opening stock batch if none of it has been consumed.';
      case 'sale':
        return 'This will cancel the entire Daily Sale recorded for $date and restore all ingredients consumed on that date.';
      default:
        return 'This will post a compensating correction entry and adjust remaining stock accordingly.';
    }
  }

  Future<void> _openReverseSheet(Map<String, dynamic> m) async {
    final movementId = m['id'] as int;
    final ing = m['ingredient_name'] as String? ?? 'Item';
    final unit = m['stock_unit'] as String? ?? 'pieces';
    final qty = (m['quantity'] as num).toDouble();
    final date = m['movement_date'] as String? ?? '';
    final type = (m['movement_type'] as String? ?? '').toUpperCase();
    final refType = (m['reference_type'] as String? ?? '').toLowerCase();
    final refId = m['reference_id'] as int?;

    final noteCtrl = TextEditingController();
    String selectedReason = AppConstants.reversalReasons.first;

    final result = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
        final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
        final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;

        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                14,
                18,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: subColor.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Reverse Stock Movement',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$ing • ${qty > 0 ? '+' : ''}${Formatters.quantity(qty, unit)} ($type • $date)',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: accentColor),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.darkWarningBackground : const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _scopeWarningForMovement(m),
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? AppColors.highlightOrange : AppColors.warning,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Reason',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: subColor),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: AppConstants.reversalReasons.map((reason) {
                      return ChoiceChip(
                        label: Text(reason),
                        selected: selectedReason == reason,
                        onSelected: (_) {
                          FeedbackService.instance.selectionClick();
                          setSheetState(() => selectedReason = reason);
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Short Note (Optional)',
                      hintText: 'e.g. Entered wrong quantity',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 48,
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Cancel'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: isDark ? AppColors.highlightRed : AppColors.danger,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => Navigator.pop(ctx, {
                              'reason': selectedReason,
                              'note': noteCtrl.text.trim(),
                            }),
                            child: const Text(
                              'Confirm Reverse',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    noteCtrl.dispose();

    if (result == null) return;
    final reason = result['reason'] ?? 'Wrong qty';
    final note = result['note'] ?? '';
    final fullReason = note.isNotEmpty ? '$reason: $note' : reason;

    try {
      switch (refType) {
        case 'purchase':
          if (refId == null) throw StateError('Missing purchase reference.');
          await _purchaseService.reversePurchase(refId, reason: reason, note: note);
          break;
        case 'wastage':
          if (refId == null) throw StateError('Missing wastage reference.');
          await _wastageService.reverseWastage(refId, reason: fullReason);
          break;
        case 'opening_stock':
          if (refId == null) throw StateError('Missing opening stock batch reference.');
          await _inventoryService.reverseOpeningStock(refId, reason: fullReason);
          break;
        case 'sale':
          if (refId == null) throw StateError('Missing daily sale reference.');
          await _salesService.cancelSale(refId, fullReason);
          break;
        default:
          await _inventoryService.reverseSingleStockAdjustment(movementId, reason: fullReason);
      }

      await HapticFeedback.lightImpact();
      FeedbackService.instance.actionSuccess();
      await _loadMovements();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Reversed $ing movement ($reason)'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        FeedbackService.instance.errorAlert();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.toString().replaceFirst('Bad state: ', '')),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
    final amountColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final borderColor = isDark ? AppColors.borderDark : AppColors.borderLight;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Stock Movement Ledger'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadMovements),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _movements.isEmpty
              ? const Center(child: Text('No stock movements recorded yet.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: _movements.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final m = _movements[idx];
                    final date = m['movement_date'] as String;
                    final ing = m['ingredient_name'] as String;
                    final unit = m['stock_unit'] as String;
                    final qty = (m['quantity'] as num).toDouble();
                    final cost = (m['total_cost'] as num).toDouble();
                    final type = m['movement_type'] as String;
                    final code = m['movement_code'] as String;
                    final isCorrection = type == 'correction';
                    final isReversed = (m['is_reversed'] as num?)?.toInt() == 1;

                    final isAddition = qty > 0;
                    final color = isAddition
                        ? (isDark ? AppColors.highlightGreen : AppColors.success)
                        : (isDark ? AppColors.highlightRed : AppColors.danger);

                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              backgroundColor: color.withValues(alpha: 0.12),
                              child: Icon(
                                isAddition ? Icons.arrow_downward : Icons.arrow_upward,
                                color: color,
                                size: 18,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Text(
                                          ing,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 13.5,
                                            color: isReversed
                                                ? subColor
                                                : (isDark ? AppColors.textDark : AppColors.darkText),
                                            decoration: isReversed ? TextDecoration.lineThrough : null,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        '${isAddition ? '+' : ''}${Formatters.quantity(qty, unit)}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: isReversed ? subColor : color,
                                          fontSize: 13,
                                          decoration: isReversed ? TextDecoration.lineThrough : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Type: ${type.toUpperCase()} • $date',
                                    style: TextStyle(fontSize: 11, color: subColor),
                                  ),
                                  Text(
                                    'Cost: ${Formatters.currency(cost)} • $code',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 10, color: subColor),
                                  ),
                                  const SizedBox(height: 8),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      if (isCorrection)
                                        _buildStatusBadge(
                                          'Reversal Entry',
                                          isDark ? AppColors.highlightOrange : AppColors.warning,
                                          isDark ? AppColors.darkWarningBackground : const Color(0xFFFEF3C7),
                                        )
                                      else if (isReversed)
                                        _buildStatusBadge(
                                          'Reversed',
                                          isDark ? AppColors.highlightRed : AppColors.danger,
                                          isDark ? AppColors.darkDangerBackground : const Color(0xFFFEE2E2),
                                        )
                                      else
                                        InkWell(
                                          borderRadius: BorderRadius.circular(18),
                                          onTap: () => _openReverseSheet(m),
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(minHeight: 36, minWidth: 88),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                              decoration: BoxDecoration(
                                                color: isDark ? AppColors.surfaceWarmDark : AppColors.surfaceWarm,
                                                borderRadius: BorderRadius.circular(18),
                                                border: Border.all(color: borderColor),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                mainAxisAlignment: MainAxisAlignment.center,
                                                children: [
                                                  Icon(Icons.replay, size: 14, color: amountColor),
                                                  const SizedBox(width: 5),
                                                  Text(
                                                    'Reverse',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      fontWeight: FontWeight.w600,
                                                      color: isDark ? AppColors.textDark : AppColors.darkText,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }

  Widget _buildStatusBadge(String label, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg),
      ),
    );
  }
}
