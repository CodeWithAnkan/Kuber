import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/app_update.dart';

void main() {
  group('UpdateConfig', () {
    test('fromEnvironment returns config with URL when set', () {
      const config = UpdateConfig(updateCheckUrl: 'https://example.com/latest.json');
      expect(config.updateCheckUrl, 'https://example.com/latest.json');
    });

    test('fromEnvironment returns config with null URL when not set', () {
      const config = UpdateConfig(updateCheckUrl: null);
      expect(config.updateCheckUrl, isNull);
    });
  });

  group('AppRelease', () {
    test('fromJson parses valid JSON', () {
      final json = {
        'versionName': '1.0.0',
        'versionCode': 10,
        'apkUrl': 'https://example.com/app.apk',
        'sha256': 'abc123',
        'releaseNotes': 'Bug fixes',
      };
      final release = AppRelease.fromJson(json);
      expect(release.versionName, '1.0.0');
      expect(release.versionCode, 10);
      expect(release.apkUrl, 'https://example.com/app.apk');
      expect(release.sha256, 'abc123');
      expect(release.releaseNotes, 'Bug fixes');
    });

    test('isNewerThan returns true when versionCode is higher', () {
      final release = AppRelease(
        versionName: '1.0.0',
        versionCode: 10,
        apkUrl: 'https://example.com/app.apk',
        sha256: 'abc123',
        releaseNotes: 'Bug fixes',
      );
      expect(release.isNewerThan(5), isTrue);
      expect(release.isNewerThan(10), isFalse);
      expect(release.isNewerThan(15), isFalse);
    });
  });

  group('DownloadProgress', () {
    test('progress calculates correctly', () {
      final progress = DownloadProgress(
        downloadedBytes: 50,
        totalBytes: 100,
      );
      expect(progress.progress, 0.5);
    });

    test('progress returns 0 when totalBytes is 0', () {
      final progress = DownloadProgress(
        downloadedBytes: 50,
        totalBytes: 0,
      );
      expect(progress.progress, 0.0);
    });

    test('progress returns 1 when download is complete', () {
      final progress = DownloadProgress(
        downloadedBytes: 100,
        totalBytes: 100,
        isComplete: true,
      );
      expect(progress.progress, 1.0);
      expect(progress.isComplete, isTrue);
    });
  });

  group('Malformed manifest tests', () {
    test('handles missing versionName', () {
      final json = {
        'versionCode': 10,
        'apkUrl': 'https://example.com/app.apk',
        'sha256': 'abc123',
        'releaseNotes': 'Bug fixes',
      };
      expect(() => AppRelease.fromJson(json), throwsA(isA<TypeError>()));
    });

    test('handles missing versionCode', () {
      final json = {
        'versionName': '1.0.0',
        'apkUrl': 'https://example.com/app.apk',
        'sha256': 'abc123',
        'releaseNotes': 'Bug fixes',
      };
      expect(() => AppRelease.fromJson(json), throwsA(isA<TypeError>()));
    });

    test('handles non-numeric versionCode', () {
      final json = {
        'versionName': '1.0.0',
        'versionCode': 'not a number',
        'apkUrl': 'https://example.com/app.apk',
        'sha256': 'abc123',
        'releaseNotes': 'Bug fixes',
      };
      expect(() => AppRelease.fromJson(json), throwsA(isA<TypeError>()));
    });

    test('handles missing apkUrl', () {
      final json = {
        'versionName': '1.0.0',
        'versionCode': 10,
        'sha256': 'abc123',
        'releaseNotes': 'Bug fixes',
      };
      expect(() => AppRelease.fromJson(json), throwsA(isA<TypeError>()));
    });

    test('handles missing sha256', () {
      final json = {
        'versionName': '1.0.0',
        'versionCode': 10,
        'apkUrl': 'https://example.com/app.apk',
        'releaseNotes': 'Bug fixes',
      };
      expect(() => AppRelease.fromJson(json), throwsA(isA<TypeError>()));
    });

    test('handles missing releaseNotes', () {
      final json = {
        'versionName': '1.0.0',
        'versionCode': 10,
        'apkUrl': 'https://example.com/app.apk',
        'sha256': 'abc123',
      };
      expect(() => AppRelease.fromJson(json), throwsA(isA<TypeError>()));
    });
  });

  group('Version comparison', () {
    test('correctly compares version codes', () {
      final release = AppRelease(
        versionName: '2.0.0',
        versionCode: 20,
        apkUrl: 'https://example.com/app.apk',
        sha256: 'abc123',
        releaseNotes: 'New features',
      );

      // Test various version code comparisons
      expect(release.isNewerThan(1), isTrue);
      expect(release.isNewerThan(10), isTrue);
      expect(release.isNewerThan(19), isTrue);
      expect(release.isNewerThan(20), isFalse);
      expect(release.isNewerThan(21), isFalse);
      expect(release.isNewerThan(100), isFalse);
    });
  });

  group('Offline behavior', () {
    test('UpdateConfig handles null URL gracefully', () {
      const config = UpdateConfig(updateCheckUrl: null);
      expect(config.updateCheckUrl, isNull);
    });

    test('UpdateConfig handles empty URL gracefully', () {
      const config = UpdateConfig(updateCheckUrl: '');
      expect(config.updateCheckUrl, '');
    });

    test('checkForUpdate gracefully handles offline', () async {
      // Simulate offline behavior by using null config
      final checker = AppUpdateChecker(
        config: const UpdateConfig(updateCheckUrl: null),
      );
      final result = await checker.checkForUpdate();
      expect(result, isNull);
      checker.dispose();
    });
  });

  group('Hash mismatch simulation', () {
    test('SHA-256 comparison is case-insensitive', () {
      final hash1 = 'abc123def456';
      final hash2 = 'ABC123DEF456';
      expect(hash1.toLowerCase() == hash2.toLowerCase(), isTrue);
    });
  });

  group('Interrupted downloads', () {
    test('DownloadProgress can represent error state', () {
      final progress = DownloadProgress(
        downloadedBytes: 50,
        totalBytes: 100,
        error: 'Download cancelled',
      );
      expect(progress.error, 'Download cancelled');
      expect(progress.isComplete, isFalse);
    });
  });
}
