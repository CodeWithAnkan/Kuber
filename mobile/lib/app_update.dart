import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Configuration for update checks.
/// If [updateCheckUrl] is null, update checks are disabled.
class UpdateConfig {
  final String? updateCheckUrl;

  const UpdateConfig({this.updateCheckUrl});

  factory UpdateConfig.fromEnvironment() {
    return UpdateConfig(
      updateCheckUrl: const String.fromEnvironment('UPDATE_CHECK_URL'),
    );
  }
}

/// Represents the latest release information from latest.json.
class AppRelease {
  final String versionName;
  final int versionCode;
  final String apkUrl;
  final String sha256;
  final String releaseNotes;

  AppRelease({
    required this.versionName,
    required this.versionCode,
    required this.apkUrl,
    required this.sha256,
    required this.releaseNotes,
  });

  factory AppRelease.fromJson(Map<String, dynamic> json) {
    return AppRelease(
      versionName: json['versionName'] as String,
      versionCode: json['versionCode'] as int,
      apkUrl: json['apkUrl'] as String,
      sha256: json['sha256'] as String,
      releaseNotes: json['releaseNotes'] as String,
    );
  }

  /// Returns true if this release is newer than the current installed version.
  bool isNewerThan(int currentVersionCode) {
    return versionCode > currentVersionCode;
  }
}

/// Result of checking for updates.
enum UpdateCheckResult {
  /// No update available.
  upToDate,
  /// Update available.
  updateAvailable,
  /// Update check failed (offline, network error, etc.).
  checkFailed,
  /// Update checks are disabled (no URL configured).
  disabled,
}

/// State of an ongoing APK download.
class DownloadProgress {
  final int downloadedBytes;
  final int totalBytes;
  final bool isComplete;
  final String? error;

  DownloadProgress({
    required this.downloadedBytes,
    required this.totalBytes,
    this.isComplete = false,
    this.error,
  });

  double get progress {
    if (totalBytes <= 0) return 0.0;
    return downloadedBytes / totalBytes;
  }
}

/// Handles in-app update checking and APK installation.
class AppUpdateChecker {
  final UpdateConfig config;
  final http.Client? httpClient;

  AppUpdateChecker({
    this.config = const UpdateConfig(),
    http.Client? client,
  }) : httpClient = client ?? http.Client();

  /// Checks for updates by fetching latest.json.
  /// Returns null if no update is available or check fails.
  Future<AppRelease?> checkForUpdate() async {
    if (config.updateCheckUrl == null || config.updateCheckUrl!.isEmpty) {
      debugPrint('Update checks disabled: no URL configured');
      return null;
    }

    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersionCode = int.tryParse(packageInfo.buildNumber) ?? 0;

      final response = await httpClient!.get(
        Uri.parse(config.updateCheckUrl!),
      ).timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          throw TimeoutException('Update check timed out');
        },
      );

      if (response.statusCode != 200) {
        debugPrint('Update check failed: HTTP ${response.statusCode}');
        return null;
      }

      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final release = AppRelease.fromJson(json);

      if (release.isNewerThan(currentVersionCode)) {
        debugPrint('Update available: ${release.versionName} (build ${release.versionCode})');
        return release;
      } else {
        debugPrint('App is up to date');
        return null;
      }
    } on TimeoutException catch (e) {
      debugPrint('Update check timed out: $e');
      return null;
    } on FormatException catch (e) {
      debugPrint('Update check failed: invalid JSON - $e');
      return null;
    } on Exception catch (e) {
      debugPrint('Update check failed: $e');
      return null;
    }
  }

  /// Downloads the APK to the app cache directory.
  /// Returns the file path if successful, null otherwise.
  Future<String?> downloadApk(
    String url,
    String expectedSha256, {
    void Function(DownloadProgress)? onProgress,
    void Function()? onCancel,
  }) async {
    try {
      final cacheDir = await getTemporaryDirectory();
      final apkFile = File('${cacheDir.path}/update.apk');

      // Clean up any existing download
      if (await apkFile.exists()) {
        await apkFile.delete();
      }

      final request = http.Request('GET', Uri.parse(url));
      final streamedResponse = await httpClient!.send(request);

      if (streamedResponse.statusCode != 200) {
        throw Exception('Download failed: HTTP ${streamedResponse.statusCode}');
      }

      final contentLength = streamedResponse.contentLength ?? -1;
      final sink = apkFile.openWrite();
      int downloadedBytes = 0;

      final stream = streamedResponse.stream.map((bytes) {
        downloadedBytes += bytes.length;
        onProgress?.call(DownloadProgress(
          downloadedBytes: downloadedBytes,
          totalBytes: contentLength,
        ));
        return bytes;
      });

      await sink.addStream(stream);
      await sink.close();

      // Verify SHA-256
      final fileBytes = await apkFile.readAsBytes();
      final digest = sha256.convert(fileBytes);
      final actualSha256 = digest.toString();

      if (actualSha256.toLowerCase() != expectedSha256.toLowerCase()) {
        await apkFile.delete();
        throw Exception('SHA-256 mismatch: expected $expectedSha256, got $actualSha256');
      }

      onProgress?.call(DownloadProgress(
        downloadedBytes: downloadedBytes,
        totalBytes: contentLength,
        isComplete: true,
      ));

      return apkFile.path;
    } on Exception catch (e) {
      debugPrint('Download failed: $e');
      onProgress?.call(DownloadProgress(
        downloadedBytes: 0,
        totalBytes: 0,
        error: e.toString(),
      ));
      return null;
    }
  }

  /// Cancels any ongoing download.
  void cancelDownload() {
    httpClient?.close();
  }

  /// Cleans up the downloaded APK file.
  Future<void> cleanup() async {
    try {
      final cacheDir = await getTemporaryDirectory();
      final apkFile = File('${cacheDir.path}/update.apk');
      if (await apkFile.exists()) {
        await apkFile.delete();
      }
    } catch (e) {
      debugPrint('Cleanup failed: $e');
    }
  }

  /// Disposes the HTTP client.
  void dispose() {
    httpClient?.close();
  }
}

/// Platform channel for installing the downloaded APK.
class ApkInstaller {
  static const MethodChannel _channel = MethodChannel('kuberai/apkInstaller');

  /// Installs the APK at the given path.
  /// Returns true if the installation was initiated successfully.
  static Future<bool> installApk(String apkPath) async {
    try {
      final result = await _channel.invokeMethod<bool>('installApk', {
        'apkPath': apkPath,
      });
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint('Failed to install APK: ${e.message}');
      return false;
    } catch (e) {
      debugPrint('Failed to install APK: $e');
      return false;
    }
  }

  /// Checks if the app has permission to install APKs.
  static Future<bool> hasInstallPermission() async {
    try {
      final result = await _channel.invokeMethod<bool>('hasInstallPermission');
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint('Failed to check install permission: ${e.message}');
      return false;
    } catch (e) {
      debugPrint('Failed to check install permission: $e');
      return false;
    }
  }

  /// Requests permission to install APKs.
  /// Returns true if permission was granted or already had permission.
  static Future<bool> requestInstallPermission() async {
    try {
      final result = await _channel.invokeMethod<bool>('requestInstallPermission');
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint('Failed to request install permission: ${e.message}');
      return false;
    } catch (e) {
      debugPrint('Failed to request install permission: $e');
      return false;
    }
  }
}
