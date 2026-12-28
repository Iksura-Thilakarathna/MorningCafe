import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/export_service.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../ingredients/presentation/ingredients_screen.dart';
import '../../inventory/presentation/prep_checklist_screen.dart';
import '../../products/presentation/products_screen.dart';
import '../../purchases/presentation/supplier_balances_screen.dart';
import '../../recipes/presentation/recipes_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../wastage/presentation/wastage_screen.dart';

class MoreScreen extends StatelessWidget {
  final ThemeMode currentThemeMode;
  final Function(ThemeMode) onThemeModeChanged;
  final VoidCallback? onSecuritySettingsChanged;
  final VoidCallback? onLockAppRequested;

  const MoreScreen({
    super.key,
    required this.currentThemeMode,
    required this.onThemeModeChanged,
    this.onSecuritySettingsChanged,
    this.onLockAppRequested,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final menuItems = [
      {
        'title': 'Products & Selling Prices',
        'subtitle': 'Manage product catalog, selling prices & price history',
        'icon': Icons.fastfood_outlined,
        'color': isDark ? AppColors.highlightOrange : AppColors.accentSausage,
        'page': const ProductsScreen(),
      },
      {
        'title': 'Recipes & Live Margins',
        'subtitle': 'BOM ratios, live production costs & margin alerts',
        'icon': Icons.menu_book_outlined,
        'color': isDark ? AppColors.highlightYellow : AppColors.accentGold,
        'page': const RecipesScreen(),
      },
      {
        'title': 'Pre-Open Prep Checklist',
        'subtitle': 'Morning stock targets vs on-hand shortfalls',
        'icon': Icons.checklist_rtl_rounded,
        'color': isDark ? AppColors.highlightGreen : AppColors.success,
        'page': const PrepChecklistScreen(),
      },
      {
        'title': 'Supplier Balances',
        'subtitle': 'Track paid/COD vs unpaid supplier credit & mark settled',
        'icon': Icons.storefront_outlined,
        'color': isDark ? AppColors.highlightOrange : AppColors.warning,
        'page': const SupplierBalancesScreen(),
      },
      {
        'title': 'Ingredients & Conversions',
        'subtitle': 'Raw materials, units & pack conversion factors',
        'icon': Icons.egg_alt_outlined,
        'color': isDark ? AppColors.highlightOrange : AppColors.warning,
        'page': const IngredientsScreen(),
      },
      {
        'title': 'End-of-Day Wastage Log',
        'subtitle': '15-second closing log for leftover, damaged or staff meal items',
        'icon': Icons.delete_outline,
        'color': isDark ? AppColors.highlightRed : AppColors.danger,
        'page': const WastageScreen(),
      },
      {
        'title': 'Backup & Restore',
        'subtitle': 'Full JSON database export, share & safe restore',
        'icon': Icons.backup_outlined,
        'color': isDark ? AppColors.highlightOrange : AppColors.info,
        'page': const BackupScreen(),
      },
      {
        'title': 'Export Analytics CSVs',
        'subtitle': 'Share flat CSVs for purchases, wastage, sales margins & suppliers',
        'icon': Icons.table_chart_outlined,
        'color': isDark ? AppColors.highlightGreen : AppColors.success,
        'action': () => _showCsvExportSheet(context),
      },
      {
        'title': 'Settings & Security',
        'subtitle': 'Business profile, PIN & fingerprint lock, theme mode',
        'icon': Icons.settings_outlined,
        'color': isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
        'page': SettingsScreen(
          currentThemeMode: currentThemeMode,
          onThemeModeChanged: onThemeModeChanged,
          onSecuritySettingsChanged: onSecuritySettingsChanged,
          onLockAppRequested: onLockAppRequested,
        ),
      },
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('More Operations'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Morning Cafe Brand Header
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.1),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(3),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: Image.asset(
                        'assets/images/logo.png',
                        width: 52,
                        height: 52,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Morning Cafe',
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 18,
                            color: isDark ? AppColors.highlightYellow : AppColors.primary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          AppConstants.businessLocation,
                          style: TextStyle(fontSize: 11.5),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          AppConstants.appTagline,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: isDark ? AppColors.highlightOrange : AppColors.accentSausage,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          ...menuItems.map((item) {
            final color = item['color'] as Color;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: color.withValues(alpha: isDark ? 0.22 : 0.12),
                    child: Icon(item['icon'] as IconData, color: color, size: 20),
                  ),
                  title: Text(
                    item['title'] as String,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: isDark ? AppColors.textDark : AppColors.darkText,
                    ),
                  ),
                  subtitle: Text(
                    item['subtitle'] as String,
                    style: TextStyle(
                      fontSize: 11,
                      color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                    ),
                  ),
                  trailing: Icon(
                    Icons.chevron_right,
                    color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                  ),
                  onTap: () {
                    final action = item['action'] as VoidCallback?;
                    if (action != null) {
                      action();
                    } else {
                      Navigator.push(context, MaterialPageRoute(builder: (_) => item['page'] as Widget));
                    }
                  },
                ),
              ),
            );
          }),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  void _showCsvExportSheet(BuildContext context) {
    final csvOptions = [
      ('purchases_inflow.csv', 'Purchases & Stock Inflow'),
      ('wastage_log.csv', 'End-of-Day Wastage Log'),
      ('daily_sales_margins.csv', 'Daily Sales & Product Margins'),
      ('supplier_balances.csv', 'Supplier Balances & Credit'),
    ];

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
        final accentColor = isDark ? AppColors.highlightYellow : AppColors.primary;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'One-Tap Analytics CSV Export',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'Flat ISO-date CSVs ready for Excel & pandas',
                style: TextStyle(fontSize: 12, color: AppColors.subtext(sheetCtx)),
              ),
              const SizedBox(height: 12),
              ...csvOptions.map((opt) {
                return ListTile(
                  dense: true,
                  leading: Icon(Icons.description_outlined, color: accentColor),
                  title: Text(opt.$1, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(opt.$2),
                  trailing: const Icon(Icons.share_outlined, size: 18),
                  onTap: () async {
                    await HapticFeedback.lightImpact();
                    if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                    await ExportService.shareAnalyticsCsvBundle(fileNames: [opt.$1]);
                    FeedbackService.instance.actionSuccess();
                  },
                );
              }),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentColor,
                    foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
                  ),
                  icon: const Icon(Icons.folder_zip_outlined, size: 18),
                  label: const Text('Export All 4 CSV Files', style: TextStyle(fontWeight: FontWeight.bold)),
                  onPressed: () async {
                    await HapticFeedback.lightImpact();
                    if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                    await ExportService.shareAnalyticsCsvBundle();
                    FeedbackService.instance.actionSuccess();
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
