import 'package:material_ui/material_ui.dart';
import 'app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isChecking = false;
  bool _isDownloading = false;
  DownloadProgress? _downloadProgress;
  String? _errorMessage;
  String _currentVersion = '';
  String _currentBuildNumber = '';

  final AppUpdateChecker _updateChecker = AppUpdateChecker(
    config: UpdateConfig.fromEnvironment(),
  );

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
    final packageInfo = await PackageInfo.fromPlatform();
    setState(() {
      _currentVersion = packageInfo.version;
      _currentBuildNumber = packageInfo.buildNumber;
    });
  }

  Future<void> _checkForUpdates() async {
    setState(() {
      _isChecking = true;
      _errorMessage = null;
    });

    final update = await _updateChecker.checkForUpdate();

    if (!mounted) return;

    setState(() {
      _isChecking = false;
    });

    if (update != null) {
      _showUpdateDialog(update);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kuber is up to date.')),
      );
    }
  }

  void _showUpdateDialog(AppRelease release) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Update Available: ${release.versionName}'),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Build ${release.versionCode}'),
              const SizedBox(height: 12),
              const Text('Release notes:', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(release.releaseNotes),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              _downloadAndInstall(release);
            },
            child: const Text('Download update'),
          ),
        ],
      ),
    );
  }

  Future<void> _downloadAndInstall(AppRelease release) async {
    setState(() {
      _isDownloading = true;
      _downloadProgress = null;
      _errorMessage = null;
    });

    final apkPath = await _updateChecker.downloadApk(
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

    if (apkPath != null) {
      // Check for install permission
      final hasPermission = await ApkInstaller.hasInstallPermission();
      if (!hasPermission) {
        final granted = await ApkInstaller.requestInstallPermission();
        if (!granted && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Install permission required. Please enable it in settings.')),
          );
          return;
        }
      }

      // Install the APK
      final success = await ApkInstaller.installApk(apkPath);
      if (!success && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Failed to install update.')),
        );
      }
    } else {
      setState(() {
        _errorMessage = 'Download failed. Please try again.';
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_errorMessage!)),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = UpdateConfig.fromEnvironment();
    final updatesEnabled = config.updateCheckUrl != null && config.updateCheckUrl!.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.info_outline),
            title: const Text('Version'),
            subtitle: Text('$_currentVersion (build $_currentBuildNumber)'),
          ),
          const Divider(height: 1),
          if (updatesEnabled) ...[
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
            const Divider(height: 1),
          ],
          if (_isDownloading) ...[
            Padding(
              padding: const EdgeInsets.all(16),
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
            const Divider(height: 1),
          ],
          if (_errorMessage != null) ...[
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                _errorMessage!,
                style: const TextStyle(color: Colors.red),
              ),
            ),
            const Divider(height: 1),
          ],
          if (!updatesEnabled)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'Update checks are disabled. Set UPDATE_CHECK_URL environment variable to enable.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Colors.grey,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
