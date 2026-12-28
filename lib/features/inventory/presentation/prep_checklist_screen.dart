import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../../purchases/presentation/purchases_screen.dart';
import '../data/inventory_service.dart';

class PrepChecklistScreen extends StatefulWidget {
  const PrepChecklistScreen({super.key});

  @override
  State<PrepChecklistScreen> createState() => _PrepChecklistScreenState();
}

class _PrepChecklistScreenState extends State<PrepChecklistScreen> {
  final InventoryService _inventoryService = InventoryService();
  List<Map<String, dynamic>> _items = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadChecklist();
  }

  Future<void> _loadChecklist() async {
    setState(() => _isLoading = true);
    final data = await _inventoryService.getInventoryDashboard();
    // Sort shortfalls first, then targeted items, then untargeted
    final sorted = List<Map<String, dynamic>>.from(data);
    sorted.sort((a, b) {
      final aTarget = (a['prep_target_quantity'] as num?)?.toDouble() ?? 0.0;
      final bTarget = (b['prep_target_quantity'] as num?)?.toDouble() ?? 0.0;
      final aStock = (a['usable_stock'] as num).toDouble();
      final bStock = (b['usable_stock'] as num).toDouble();
      final aShort = (aTarget - aStock) > 0.0001 ? 1 : 0;
      final bShort = (bTarget - bStock) > 0.0001 ? 1 : 0;
      if (aShort != bShort) return bShort.compareTo(aShort);
      return (bTarget > 0 ? 1 : 0).compareTo(aTarget > 0 ? 1 : 0);
    });
    if (mounted) {
      setState(() {
        _items = sorted;
        _isLoading = false;
      });
    }
  }

  Future<void> _editTargetDialog(Map<String, dynamic> item) async {
    final id = item['id'] as int;
    final name = item['name'] as String;
    final unit = item['measurement_unit'] as String;
    final curTarget = (item['prep_target_quantity'] as num?)?.toDouble() ?? 0.0;
    final ctrl = TextEditingController(
      text: curTarget > 0
          ? (curTarget % 1 == 0 ? curTarget.toInt().toString() : curTarget.toString())
          : '',
    );

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    final nextTarget = await showDialog<double>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        title: Text('Morning Target: $name'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Target Stock Before Opening',
            suffixText: unit,
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(dlgCtx),
            style: OutlinedButton.styleFrom(
              foregroundColor: subColor,
              side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
            ),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: accentColor,
              foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
            ),
            onPressed: () => Navigator.pop(dlgCtx, Formatters.parseDouble(ctrl.text)),
            child: const Text('Save Target', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (nextTarget != null && nextTarget >= 0) {
      await _inventoryService.setPrepTargetQuantity(id, nextTarget);
      FeedbackService.instance.actionSuccess();
      await _loadChecklist();
    }
  }

  Future<void> _openPrefilledRestock(Map<String, dynamic> item, double shortfall) async {
    await HapticFeedback.lightImpact();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PurchasesScreen(
          initialIngredientId: item['id'] as int,
          initialQuantity: shortfall > 0 ? shortfall : null,
        ),
      ),
    );
    _loadChecklist();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
    final shortfallCount = _items.where((it) {
      final t = (it['prep_target_quantity'] as num?)?.toDouble() ?? 0.0;
      final u = (it['usable_stock'] as num).toDouble();
      return t > 0 && u + 0.0001 < t;
    }).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pre-Open Prep Checklist'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadChecklist,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _items.length + 1,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (ctx, idx) {
                if (idx == 0) {
                  final okColor = isDark ? AppColors.highlightGreen : AppColors.success;
                  final alertColor = isDark ? AppColors.highlightOrange : AppColors.warning;
                  return Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: shortfallCount > 0
                          ? (isDark ? AppColors.darkWarningBackground : const Color(0xFFFFFBEB))
                          : (isDark ? AppColors.darkSuccessBackground : const Color(0xFFDCFCE7)),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: (shortfallCount > 0 ? alertColor : okColor).withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          shortfallCount > 0 ? Icons.checklist_rtl_rounded : Icons.verified_outlined,
                          color: shortfallCount > 0 ? alertColor : okColor,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            shortfallCount > 0
                                ? '$shortfallCount ingredient${shortfallCount == 1 ? '' : 's'} below morning opening target.'
                                : 'All morning prep targets met. Stall ready to open!',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: shortfallCount > 0 ? alertColor : okColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }

                final it = _items[idx - 1];
                final name = it['name'] as String;
                final unit = it['measurement_unit'] as String;
                final usable = (it['usable_stock'] as num).toDouble();
                final target = (it['prep_target_quantity'] as num?)?.toDouble() ?? 0.0;
                final shortfall = target > usable ? (target - usable) : 0.0;
                final hasTarget = target > 0;
                final isShort = hasTarget && shortfall > 0.0001;
                final isCritical = isShort && usable <= 0.0001;
                final statusColor = isCritical
                    ? (isDark ? AppColors.highlightRed : AppColors.danger)
                    : (isShort
                        ? (isDark ? AppColors.highlightOrange : AppColors.warning)
                        : (isDark ? AppColors.highlightGreen : AppColors.success));

                return Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(
                      color: isShort
                          ? statusColor.withValues(alpha: 0.7)
                          : (isDark ? AppColors.borderDark : AppColors.borderLight),
                      width: isShort ? 1.4 : 1.0,
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                name,
                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                            ),
                            if (hasTarget)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  isShort
                                      ? 'Short ${Formatters.quantity(shortfall, unit)}'
                                      : 'Ready',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: statusColor,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'On Hand: ${Formatters.quantity(usable, unit)}',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isShort ? statusColor : subColor,
                              ),
                            ),
                            InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => _editTargetDialog(it),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      hasTarget
                                          ? 'Target: ${Formatters.quantity(target, unit)}'
                                          : 'Set Target',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: accentColor,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(Icons.edit_outlined, size: 13, color: accentColor),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (isShort) ...[
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: ElevatedButton.icon(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isDark ? AppColors.highlightYellow : AppColors.accentGold,
                                foregroundColor: AppColors.primaryDark,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              icon: const Icon(Icons.add_shopping_cart_rounded, size: 16),
                              label: Text(
                                'Restock ${Formatters.number(shortfall)} $unit',
                                style: const TextStyle(fontWeight: FontWeight.w800),
                              ),
                              onPressed: () => _openPrefilledRestock(it, shortfall),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
