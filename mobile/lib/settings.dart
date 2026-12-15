import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_update.dart';
import 'backup.dart';
import 'carbon.dart';
import 'ledger.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'receipt_store.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.ledger,
    this.onRestore,
    this.receipts,
    this.updateChecker,
  });
  final Ledger ledger;
  final VoidCallback? onRestore;
  final ReceiptStore? receipts;
  final AppUpdateChecker? updateChecker;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isChecking = false;
  bool _isDownloading = false;
  bool _installing = false;
  bool _backupBusy = false;
  DownloadProgress? _downloadProgress;
  String? _backupProgress;
  String _currentVersion = '';
  String _currentBuildNumber = '';
  AppRelease? _pendingRelease;
  String? _pendingApkPath;

  late final AppUpdateChecker _updateChecker =
      widget.updateChecker ??
      AppUpdateChecker(config: UpdateConfig.fromEnvironment());

  @override
  void initState() {
    super.initState();
    _loadVersionInfo();
  }

  @override
  void dispose() {
    _updateChecker.dispose();
    super.dispose();
  }

  Future<void> _loadVersionInfo() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _currentVersion = packageInfo.version;
        _currentBuildNumber = packageInfo.buildNumber;
      });
    } on MissingPluginException {
      /* Desktop tests. */
    }
  }

  Future<void> _checkForUpdates() async {
    if (_isChecking) return;
    setState(() {
      _isChecking = true;
    });

    final result = await _updateChecker.checkForUpdate();

    if (!mounted) return;

    setState(() {
      _isChecking = false;
    });

    final messenger = ScaffoldMessenger.of(context);
    switch (result.status) {
      case UpdateCheckStatus.updateAvailable:
        final release = result.release;
        if (release != null) _showUpdateDialog(release);
      case UpdateCheckStatus.upToDate:
        messenger.showSnackBar(
          const SnackBar(content: Text('Kuber is up to date.')),
        );
      case UpdateCheckStatus.failed:
        final failure = result.failure;
        if (failure != null) {
          messenger.showSnackBar(
            SnackBar(content: Text(failure.userMessage)),
          );
        }
    }
  }

  void _showUpdateDialog(AppRelease release) {
    _pendingRelease = release;
    showDialog(
      context: context,
      builder: (ctx) => LedgerDialog(
        title: 'Update Available: ${release.versionName}',
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Build ${release.versionCode}', style: caption),
            const SizedBox(height: 12),
            const Text(
              'Release notes:',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(release.releaseNotes),
          ],
        ),
        actions: FormActions(
          cancelLabel: 'Later',
          label: 'Download update',
          onSave: () {
            Navigator.pop(ctx);
            _downloadAndInstall(release);
          },
        ),
      ),
    );
  }

  Future<void> _downloadAndInstall(AppRelease release) async {
    if (_isDownloading) return;
    _pendingRelease = release;
    setState(() {
      _isDownloading = true;
      _downloadProgress = null;
    });

    final result = await _updateChecker.downloadApk(
      release.apkUrl,
      release.sha256,
      onProgress: (progress) {
        if (mounted) {
          setState(() {
            _downloadProgress = progress;
          });
        }
      },
    );

    if (!mounted) return;

    setState(() {
      _isDownloading = false;
    });

    if (result.path != null) {
      _pendingApkPath = result.path;
      await _installPendingApk();
    } else {
      _showDownloadFailure(result.failure);
    }
  }

  void _showDownloadFailure(ApkDownloadFailure? failure) {
    final message = switch (failure) {
      ApkDownloadFailure.hashMismatch =>
        'The downloaded update failed verification and was removed.',
      ApkDownloadFailure.storage =>
        'Not enough storage space to download the update.',
      ApkDownloadFailure.interrupted => 'Download interrupted. Please try again.',
      _ => 'Download failed. Please try again.',
    };
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'Retry',
          onPressed: () {
            final release = _pendingRelease;
            if (release != null) _downloadAndInstall(release);
          },
        ),
      ),
    );
  }

  Future<void> _installPendingApk() async {
    final apkPath = _pendingApkPath;
    if (apkPath == null || _installing || !mounted) return;
    setState(() {
      _installing = true;
    });
    try {
      var permitted = await ApkInstaller.hasInstallPermission();
      if (!permitted) {
        permitted = await ApkInstaller.requestInstallPermission();
      }
      if (!mounted) return;
      if (!permitted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text(
              'Kuber needs permission to install updates. Allow "Install unknown apps" for Kuber in Android Settings, then tap Retry.',
            ),
            duration: const Duration(seconds: 8),
            action: SnackBarAction(
              label: 'Retry',
              onPressed: _installPendingApk,
            ),
          ),
        );
        return;
      }
      final success = await ApkInstaller.installApk(apkPath);
      if (!success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Failed to install update.'),
            action: SnackBarAction(
              label: 'Retry',
              onPressed: _installPendingApk,
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
        });
      }
    }
  }

  Future<void> _runBackup(bool restore) async {
    if (_backupBusy) return;
    setState(() {
      _backupBusy = true;
      _backupProgress = restore ? 'Choose a backup' : 'Preparing backup';
    });
    final report = await runBackupOperation(
      ledger: widget.ledger,
      receipts: widget.receipts,
      restore: restore,
      onProgress: (stage) {
        if (mounted) setState(() => _backupProgress = stage);
      },
      confirmRestore: (checked) {
        if (!mounted) return Future.value(false);
        return showDialog<bool>(
          context: context,
          builder: (ctx) => LedgerDialog(
            title: 'Replace this ledger?',
            content: Text(
              'Backup from ${checked.created.toLocal().toString().substring(0, 16)}\n\n'
              '${checked.bills} bills · ${checked.expenses} spending entries\n'
              '${checked.schedules} active schedules · ${checked.receipts} receipts\n\n'
              'This replaces all current bills, expenses, budgets, schedules and receipts. '
              'It does not merge records. Export a backup of your current data first if you want to keep it.',
            ),
            actions: FormActions(
              cancelLabel: 'Keep current data',
              label: 'Replace ledger',
              onSave: () => Navigator.pop(ctx, true),
            ),
          ),
        );
      },
    );
    if (!mounted) return;
    setState(() {
      _backupBusy = false;
      _backupProgress = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    switch (report.outcome) {
      case BackupOutcome.restored:
        widget.onRestore?.call();
        messenger.showSnackBar(
          const SnackBar(content: Text('Ledger restored.')),
        );
      case BackupOutcome.saved:
        messenger.showSnackBar(
          const SnackBar(content: Text('Backup saved.')),
        );
      case BackupOutcome.failed:
        final error = report.error;
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              error is BackupFailure
                  ? error.message
                  : report.committed
                  ? 'Ledger restored. Reopen this screen to refresh.'
                  : restore
                  ? 'Could not restore this backup. Your current ledger was kept.'
                  : 'Could not create the backup. Try again.',
            ),
          ),
        );
      case BackupOutcome.cancelled:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text('Backup & Restore', style: heading),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Glass(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Icon(Icons.backup_outlined, size: 32, color: ice),
                      const SizedBox(height: 12),
                      const Text('Create backup', style: heading),
                      const SizedBox(height: 8),
                      const Text(
                        'Contains your full ledger and receipts. Backup files are not encrypted, so choose a private storage location. Maximum file size is 100 MB.',
                        style: caption,
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _backupBusy ? null : () => _runBackup(false),
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('Save backup'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Glass(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Restore backup', style: heading),
                      const SizedBox(height: 8),
                      const Text(
                        'Choose a .kuber file. We check it before asking you to replace your current ledger. Reminder permissions stay with this device.',
                        style: caption,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _backupBusy ? null : () => _runBackup(true),
                        icon: const Icon(Icons.restore),
                        label: const Text('Choose backup'),
                      ),
                    ],
                  ),
                ),
                if (_backupBusy) ...[
                  const SizedBox(height: 20),
                  const LinearProgressIndicator(),
                  const SizedBox(height: 10),
                  Text(_backupProgress!, style: caption),
                ],
              ],
            ),
          ),
          const Divider(height: 1, color: edge),
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('Version'),
            subtitle: Text('$_currentVersion (build $_currentBuildNumber)'),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text('App Updates', style: heading),
          ),
          ListTile(
            leading: const Icon(Icons.system_update),
            title: const Text('Check for updates'),
            subtitle: _isChecking ? const Text('Checking...') : null,
            trailing: _isChecking
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
            onTap: _isChecking ? null : _checkForUpdates,
          ),
          if (_isDownloading) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Downloading update...'),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _downloadProgress?.progress,
                  ),
                  const SizedBox(height: 4),
                  if (_downloadProgress != null)
                    Text('${(_downloadProgress!.progress * 100).toStringAsFixed(0)}%'),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
