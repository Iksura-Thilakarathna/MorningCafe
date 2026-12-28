import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';
import '../data/purchase_service.dart';

class SupplierBalancesScreen extends StatefulWidget {
  const SupplierBalancesScreen({super.key});

  @override
  State<SupplierBalancesScreen> createState() => _SupplierBalancesScreenState();
}

class _SupplierBalancesScreenState extends State<SupplierBalancesScreen> {
  final PurchaseService _purchaseService = PurchaseService();
  List<Map<String, dynamic>> _balances = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadBalances();
  }

  Future<void> _loadBalances() async {
    setState(() => _isLoading = true);
    final rows = await _purchaseService.getSupplierBalances();
    if (mounted) {
      setState(() {
        _balances = rows;
        _isLoading = false;
      });
    }
  }

  Future<void> _markSettled(String supplierName, double unpaidAmount) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        return AlertDialog(
          title: Text('Mark $supplierName Settled?'),
          content: Text(
            'This will mark ${Formatters.currency(unpaidAmount)} in unpaid 14-day credit purchases as settled today.',
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? AppColors.highlightGreen : AppColors.success,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Mark Settled', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;
    await _purchaseService.markSupplierCreditSettled(supplierName);
    await HapticFeedback.lightImpact();
    FeedbackService.instance.actionSuccess();
    await _loadBalances();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Marked $supplierName credit balance settled.'),
          backgroundColor: AppColors.success,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;
    final greenColor = isDark ? AppColors.highlightGreen : AppColors.success;
    final warnColor = isDark ? AppColors.highlightOrange : AppColors.warning;

    final totalUnpaid = _balances.fold<double>(
      0.0,
      (s, b) => s + (b['unpaid_credit_total'] as num).toDouble(),
    );
    final totalPaid = _balances.fold<double>(
      0.0,
      (s, b) => s + (b['paid_total'] as num).toDouble(),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Supplier Balances'),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _loadBalances),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _balances.isEmpty
              ? const Center(child: Text('No confirmed supplier purchases yet.'))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _balances.length + 1,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (ctx, idx) {
                    if (idx == 0) {
                      return Card(
                        color: isDark ? AppColors.cardDark : AppColors.primary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                            color: isDark ? AppColors.highlightYellow : AppColors.borderLight,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'PAID / COD',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: isDark ? AppColors.secondaryTextDark : Colors.white70,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      Formatters.currency(totalPaid),
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w800,
                                        color: isDark ? greenColor : Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      'UNPAID CREDIT',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: isDark ? AppColors.secondaryTextDark : Colors.white70,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      Formatters.currency(totalUnpaid),
                                      style: TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w800,
                                        color: totalUnpaid > 0
                                            ? warnColor
                                            : (isDark ? greenColor : Colors.white),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    final b = _balances[idx - 1];
                    final supplier = b['supplier_name'] as String;
                    final paid = (b['paid_total'] as num).toDouble();
                    final unpaid = (b['unpaid_credit_total'] as num).toDouble();
                    final unpaidCount = (b['unpaid_purchase_count'] as num).toInt();
                    final settledAt = b['last_settled_at'] as String?;

                    return Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.storefront_outlined, size: 18, color: accentColor),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    supplier,
                                    style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: (unpaid > 0 ? warnColor : greenColor).withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    unpaid > 0 ? '$unpaidCount Credit Due' : 'All Paid',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: unpaid > 0 ? warnColor : greenColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Paid / COD / Advance', style: TextStyle(fontSize: 11, color: subColor)),
                                    Text(
                                      Formatters.currency(paid),
                                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: greenColor),
                                    ),
                                  ],
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text('Unpaid Credit', style: TextStyle(fontSize: 11, color: subColor)),
                                    Text(
                                      Formatters.currency(unpaid),
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: unpaid > 0 ? warnColor : subColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                            if (settledAt != null && settledAt.length >= 10) ...[
                              const SizedBox(height: 6),
                              Text(
                                'Last settled: ${Formatters.displayDate(settledAt.substring(0, 10))}',
                                style: TextStyle(fontSize: 11, color: subColor),
                              ),
                            ],
                            if (unpaid > 0) ...[
                              const SizedBox(height: 12),
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: greenColor,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                  ),
                                  icon: const Icon(Icons.check_circle_outline, size: 17),
                                  label: Text(
                                    'Mark Settled · ${Formatters.currency(unpaid)}',
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  onPressed: () => _markSettled(supplier, unpaid),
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
