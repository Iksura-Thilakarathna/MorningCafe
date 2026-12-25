import 'package:flutter/material.dart';
import '../../../core/services/backup_service.dart';
import '../../../core/services/feedback_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/formatters.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  final BackupService _backupService = BackupService();
  String? _lastBackupDate;
  String? _lastExportedFileName;
  bool _isProcessing = false;

  @override
  void initState() {
    super.initState();
    _loadLastBackup();
  }

  Future<void> _loadLastBackup() async {
    final date = await _backupService.getLastBackupDate();
    if (mounted) {
      setState(() => _lastBackupDate = date);
    }
  }

  Future<void> _exportJsonFile() async {
    setState(() => _isProcessing = true);
    try {
      final savedName = await _backupService.exportBackupToDevice();
      if (!mounted) return;
      if (savedName == null) {
        setState(() => _isProcessing = false);
        return;
      }
      FeedbackService.instance.actionSuccess();
      setState(() {
        _lastExportedFileName = savedName;
        _isProcessing = false;
      });
      await _loadLastBackup();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Exported backup file: $savedName'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        FeedbackService.instance.errorAlert();
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  Future<void> _createAndShareBackup() async {
    setState(() => _isProcessing = true);
    try {
      final path = await _backupService.createBackupFile();
      await _loadLastBackup();
      if (mounted) {
        setState(() => _isProcessing = false);
      }
      await _backupService.shareBackupFile(path);
      FeedbackService.instance.actionSuccess();
    } catch (e) {
      if (mounted) {
        FeedbackService.instance.errorAlert();
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Share failed: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  Future<void> _pickAndRestoreJsonFile() async {
    setState(() => _isProcessing = true);
    try {
      final picked = await _backupService.pickBackupJsonFile();
      if (!mounted) return;
      if (picked == null) {
        setState(() => _isProcessing = false);
        return;
      }

      final summary = _backupService.validateAndSummarizeBackup(picked.content);
      setState(() => _isProcessing = false);
      if (!mounted) return;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          final dangerColor = isDark ? AppColors.highlightRed : AppColors.danger;
          final createdAt = summary['created_at'] as String? ?? '';
          return AlertDialog(
            title: const Text('Confirm Restore from File'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Selected File: ${picked.fileName}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  if (createdAt.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Created: ${Formatters.displayDateTime(createdAt)}',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    'Contains ${summary['products']} products, ${summary['ingredients']} ingredients, '
                    '${summary['sales']} daily sales, ${summary['purchases']} purchases, '
                    '${summary['income']} income records, and ${summary['expenses']} expenses.',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'WARNING: Restoring will overwrite your current database on this phone.',
                    style: TextStyle(
                      color: dangerColor,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: () => Navigator.pop(ctx, false),
                style: OutlinedButton.styleFrom(
                  foregroundColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                  side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
                ),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: dangerColor,
                  foregroundColor: Colors.white,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Restore Now', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      );

      if (confirmed != true || !mounted) return;

      setState(() => _isProcessing = true);
      await _backupService.restoreFromBackup(picked.content);
      await _loadLastBackup();
      FeedbackService.instance.actionSuccess();
      if (mounted) {
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Database restored from ${picked.fileName}!'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        FeedbackService.instance.errorAlert();
        setState(() => _isProcessing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  void _showPasteRestoreDialog() {
    final jsonCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          title: const Text('Paste Backup JSON'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'WARNING: Restoring will overwrite the current database. Make sure you have a recent backup.',
                  style: TextStyle(
                    color: isDark ? AppColors.highlightRed : AppColors.danger,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: jsonCtrl,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    labelText: 'Paste Backup JSON Content',
                    hintText: 'Paste the contents of your backup JSON file here...',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx),
              style: OutlinedButton.styleFrom(
                foregroundColor: isDark ? AppColors.secondaryTextDark : AppColors.secondaryText,
                side: BorderSide(color: isDark ? AppColors.borderDark : AppColors.borderLight),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? AppColors.highlightRed : AppColors.danger,
                foregroundColor: Colors.white,
                elevation: isDark ? 2 : 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              ),
              child: const Text('Confirm Restore', style: TextStyle(fontWeight: FontWeight.bold)),
              onPressed: () async {
                final text = jsonCtrl.text.trim();
                if (text.isEmpty) return;

                try {
                  await _backupService.restoreFromBackup(text);
                  FeedbackService.instance.actionSuccess();
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    await _loadLastBackup();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Database restored successfully!'), backgroundColor: AppColors.success),
                    );
                  }
                } catch (e) {
                  FeedbackService.instance.errorAlert();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Restore failed: $e'), backgroundColor: AppColors.danger),
                    );
                  }
                }
              },
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryAccent = isDark ? AppColors.highlightYellow : AppColors.primary;
    final dangerColor = isDark ? AppColors.highlightRed : AppColors.danger;
    final subColor = isDark ? AppColors.secondaryTextDark : AppColors.secondaryText;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Backup & Data Safety'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.shield_outlined, color: primaryAccent),
                        const SizedBox(width: 8),
                        const Text('Local Offline Storage Safety', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'All your cafe business records are stored securely on this phone without internet or cloud servers. Export a .json backup file anytime to Downloads, Drive, or WhatsApp.',
                      style: TextStyle(fontSize: 12, color: subColor),
                    ),
                    const Divider(height: 24),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Last Backup Created:', style: TextStyle(fontSize: 13)),
                        Text(
                          _lastBackupDate != null ? Formatters.displayDateTime(_lastBackupDate!) : 'Never',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: _lastBackupDate != null
                                ? (isDark ? AppColors.highlightGreen : AppColors.success)
                                : dangerColor,
                          ),
                        ),
                      ],
                    ),
                    if (_lastExportedFileName != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Last exported file: $_lastExportedFileName',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: isDark ? AppColors.highlightGreen : AppColors.success,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.download_outlined),
                label: _isProcessing
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: isDark ? AppColors.primaryDark : Colors.white,
                        ),
                      )
                    : const Text('Export & Save JSON File', style: TextStyle(fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: primaryAccent,
                  foregroundColor: isDark ? AppColors.primaryDark : Colors.white,
                  elevation: isDark ? 2 : 0,
                ),
                onPressed: _isProcessing ? null : _exportJsonFile,
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton.icon(
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share JSON File (WhatsApp, Drive, Email)', style: TextStyle(fontWeight: FontWeight.w600)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: primaryAccent,
                  side: BorderSide(color: primaryAccent.withValues(alpha: 0.7)),
                ),
                onPressed: _isProcessing ? null : _createAndShareBackup,
              ),
            ),
            const SizedBox(height: 28),
            const Divider(),
            const SizedBox(height: 10),
            const Text('Restore from JSON Backup File', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 6),
            Text(
              'Select a saved .json backup file from your device (such as Downloads) to restore your database without copy-pasting.',
              style: TextStyle(fontSize: 12, color: subColor),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: OutlinedButton.icon(
                icon: Icon(Icons.upload_file_outlined, color: dangerColor),
                label: Text(
                  'Select & Restore JSON File',
                  style: TextStyle(color: dangerColor, fontWeight: FontWeight.bold),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: dangerColor),
                ),
                onPressed: _isProcessing ? null : _pickAndRestoreJsonFile,
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton.icon(
                icon: Icon(Icons.content_paste_outlined, size: 16, color: subColor),
                label: Text(
                  'Or paste JSON text manually',
                  style: TextStyle(fontSize: 12, color: subColor),
                ),
                onPressed: _isProcessing ? null : _showPasteRestoreDialog,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
