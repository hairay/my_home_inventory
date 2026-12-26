import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:my_home_inventory/core/constants.dart';
import 'package:my_home_inventory/core/exceptions/domain_exceptions.dart';
import 'package:my_home_inventory/core/providers/app_providers.dart';
import 'package:my_home_inventory/core/providers/settings_providers.dart';
import 'package:my_home_inventory/core/services/backup_service.dart';
import 'package:my_home_inventory/core/utils/backup_reminder.dart';
import 'package:my_home_inventory/features/settings/application/maintenance_provider.dart'
    show mediaBaseDirectoryProvider;

/// 本機 ZIP 與密碼加密備份／還原頁（PRD v1.3 §6.3，路由 `/settings/backup`）。
///
/// * 顯示上次備份狀態與 30 天未備份提醒。
/// * 未加密 ZIP 匯出明確警示「本機 ZIP 備份未加密，內含個人資料」。
/// * 密碼加密備份採用 Argon2id + AES-256-GCM（AEAD）；密碼僅保留於記憶體，
///   絕不寫入偏好設定、日誌或備份檔。
/// * 還原前要求確認，並於暫存目錄驗證解密／SHA-256／`PRAGMA integrity_check`
///   全數通過後才替換既有資料。
final class BackupPage extends ConsumerStatefulWidget {
  const BackupPage({super.key});

  @override
  ConsumerState<BackupPage> createState() => _BackupPageState();
}

final class _BackupPageState extends ConsumerState<BackupPage> {
  final TextEditingController _restorePathController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _busy = false;
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void dispose() {
    _restorePathController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _exportBackup() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final dir = await ref.read(mediaBaseDirectoryProvider.future);
      final now = ref.read(clockProvider).now().toUtc();
      final stamp = now.toIso8601String().replaceAll(':', '-');
      final outputFile = File(p.join(dir.path, 'backups', 'backup_$stamp.zip'));
      final mediaDir = Directory(p.join(dir.path, 'media'));
      final result = await ref
          .read(backupServiceProvider)
          .createBackup(
            database: ref.read(databaseProvider),
            mediaDir: mediaDir,
            outputZipFile: outputFile,
          );
      await ref.read(lastBackupAtProvider.notifier).set(now);
      if (!mounted) return;
      _restorePathController.text = result.zipFile.path;
      setState(() {
        _statusMessage =
            '已建立備份：${result.zipFile.path}（共 ${result.fileCount} 個檔案）';
        _statusIsError = false;
      });
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'backup',
          context: ErrorDescription('建立本機 ZIP 備份失敗'),
        ),
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = '建立備份失敗：$error';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportEncryptedBackup() async {
    if (_busy) return;
    final password = _passwordController.text;
    if (password.isEmpty) {
      setState(() {
        _statusMessage = '請輸入加密備份密碼（密碼遺失將無法復原）';
        _statusIsError = true;
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final dir = await ref.read(mediaBaseDirectoryProvider.future);
      final now = ref.read(clockProvider).now().toUtc();
      final stamp = now.toIso8601String().replaceAll(':', '-');
      final outputFile = File(
        p.join(dir.path, 'backups', 'backup_$stamp.mhibkp'),
      );
      final mediaDir = Directory(p.join(dir.path, 'media'));
      final result = await ref
          .read(encryptedBackupServiceProvider)
          .createEncryptedBackup(
            database: ref.read(databaseProvider),
            mediaDir: mediaDir,
            outputFile: outputFile,
            password: password,
          );
      await ref.read(lastBackupAtProvider.notifier).set(now);
      if (!mounted) return;
      _restorePathController.text = result.zipFile.path;
      setState(() {
        _statusMessage =
            '已建立加密備份：${result.zipFile.path}（共 ${result.fileCount} 個檔案）。請妥善保管密碼，遺失將無法復原。';
        _statusIsError = false;
      });
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'encrypted_backup',
          context: ErrorDescription('建立加密備份失敗'),
        ),
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = '建立加密備份失敗：$error';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreBackup({required bool encrypted}) async {
    if (_busy) return;
    final rawPath = _restorePathController.text.trim();
    if (rawPath.isEmpty) {
      setState(() {
        _statusMessage = '請輸入備份檔案路徑';
        _statusIsError = true;
      });
      return;
    }
    final password = _passwordController.text;
    if (encrypted && password.isEmpty) {
      setState(() {
        _statusMessage = '請輸入解密密碼';
        _statusIsError = true;
      });
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: Text(encrypted ? '確認還原加密備份？' : '確認還原備份？'),
        content: Text(
          encrypted
              ? '系統會先以密碼解密，並在暫存目錄驗證 SHA-256 與資料庫完整性；'
                    '全部通過後才會替換目前資料，任何失敗都不會動到既有資料。'
              : '系統會先在暫存目錄驗證 SHA-256 與資料庫完整性；'
                    '全部通過後才會替換目前資料，任何失敗都不會動到既有資料。',
        ),
        actions: <Widget>[
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('驗證並還原'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _statusMessage = null;
      _statusIsError = false;
    });
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final dbFile = File(p.join(docsDir.path, kDatabaseFileName));
      final mediaDir = Directory(p.join(docsDir.path, 'media'));
      final RestoreResult result = encrypted
          ? await ref
                .read(encryptedBackupServiceProvider)
                .restoreEncryptedBackup(
                  encryptedFile: File(rawPath),
                  password: password,
                  targetDatabaseFile: dbFile,
                  targetMediaDir: mediaDir,
                  closeActiveDatabase: () => ref.read(databaseProvider).close(),
                )
          : await ref
                .read(backupServiceProvider)
                .restoreBackup(
                  zipFile: File(rawPath),
                  targetDatabaseFile: dbFile,
                  targetMediaDir: mediaDir,
                  closeActiveDatabase: () => ref.read(databaseProvider).close(),
                );
      if (!mounted) return;
      setState(() {
        _statusMessage =
            '驗證通過並已還原（媒體檔 ${result.restoredMediaCount} 個）。請重新啟動 App 載入還原後的資料庫。';
        _statusIsError = false;
      });
    } on BackupVerificationException catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage = '還原已中止（原資料未受影響）：${error.message}';
        _statusIsError = true;
      });
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'backup_restore',
          context: ErrorDescription('還原備份失敗'),
        ),
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = '還原失敗（原資料未受影響）：$error';
        _statusIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final now = ref.watch(clockProvider).now();
    final lastBackupAsync = ref.watch(lastBackupAtProvider);
    final reminderBanner = lastBackupAsync.whenOrNull(
      data: (DateTime? lastBackupAt) {
        final overdue = isBackupOverdue(lastBackupAt: lastBackupAt, now: now);
        return Container(
          key: const Key('backup_reminder_banner'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: overdue ? colors.errorContainer : colors.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                overdue
                    ? Icons.notifications_active_outlined
                    : Icons.verified_outlined,
                color: overdue
                    ? colors.onErrorContainer
                    : colors.onSecondaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  backupReminderLabel(lastBackupAt: lastBackupAt, now: now),
                  style: TextStyle(
                    color: overdue
                        ? colors.onErrorContainer
                        : colors.onSecondaryContainer,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );

    return Scaffold(
      appBar: AppBar(title: const Text('本機備份與還原')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          if (reminderBanner != null) ...<Widget>[
            reminderBanner,
            const SizedBox(height: 12),
          ],
          Container(
            key: const Key('backup_unencrypted_warning'),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF3CD),
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.warning_amber_rounded, color: Color(0xFF664D03)),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    kUnencryptedBackupWarning,
                    style: TextStyle(color: Color(0xFF664D03), fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text('匯出本機備份', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  const Text(
                    '包含 SQLite 快照（VACUUM INTO）、media/ 媒體檔案與含 SHA-256 校驗碼的 manifest.json。',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    key: const Key('backup_export_button'),
                    onPressed: _busy ? null : _exportBackup,
                    icon: const Icon(Icons.archive_outlined),
                    label: Text(_busy ? '處理中…' : '建立本機備份 ZIP'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    '加密備份（Argon2id + AES-256-GCM）',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  const Text('密碼僅用於加解密，不會儲存於裝置或備份檔內；遺失密碼將無法復原資料。'),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('backup_password_field'),
                    controller: _passwordController,
                    obscureText: true,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: '備份密碼'),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    key: const Key('backup_export_encrypted_button'),
                    onPressed: _busy ? null : _exportEncryptedBackup,
                    icon: const Icon(Icons.lock_outline),
                    label: Text(_busy ? '處理中…' : '建立加密備份（.mhibkp）'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    '驗證並還原備份',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('backup_restore_path_field'),
                    controller: _restorePathController,
                    decoration: const InputDecoration(labelText: '備份檔案路徑'),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const Key('backup_restore_button'),
                    onPressed: _busy
                        ? null
                        : () => _restoreBackup(encrypted: false),
                    icon: const Icon(Icons.restore_outlined),
                    label: const Text('驗證並還原 ZIP'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('backup_restore_encrypted_button'),
                    onPressed: _busy
                        ? null
                        : () => _restoreBackup(encrypted: true),
                    icon: const Icon(Icons.lock_open_outlined),
                    label: const Text('解密並還原加密備份'),
                  ),
                ],
              ),
            ),
          ),
          if (_statusMessage != null) ...<Widget>[
            const SizedBox(height: 12),
            Container(
              key: const Key('backup_status_message'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _statusIsError
                    ? colors.errorContainer
                    : colors.primaryContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _statusMessage!,
                style: TextStyle(
                  color: _statusIsError
                      ? colors.onErrorContainer
                      : colors.onPrimaryContainer,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
