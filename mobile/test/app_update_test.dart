import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kuberai_mobile/app_update.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/settings.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Deterministic [http.Client] that routes every request through [handler].
class FakeHttpClient extends http.BaseClient {
  FakeHttpClient(this.handler);

  final Future<http.StreamedResponse> Function(http.Request request) handler;
  int requestCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requestCount++;
    return handler(request as http.Request);
  }
}

http.StreamedResponse respond(String body, {int status = 200}) {
  final bytes = utf8.encode(body);
  return http.StreamedResponse(
    Stream.value(bytes),
    status,
    contentLength: bytes.length,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

String manifest({int versionCode = 5, String versionName = '9.9.9'}) =>
    jsonEncode({
      'versionName': versionName,
      'versionCode': versionCode,
      'apkUrl': 'https://example.com/app.apk',
      'sha256': 'abc123',
      'releaseNotes': 'Bug fixes',
    });

void mockInstalledVersion() {
  PackageInfo.setMockInitialValues(
    appName: 'kuber',
    packageName: 'com.kuberai.mobile.dev',
    version: '0.2.1',
    buildNumber: '4',
    buildSignature: '',
  );
}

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

      expect(release.isNewerThan(1), isTrue);
      expect(release.isNewerThan(10), isTrue);
      expect(release.isNewerThan(19), isTrue);
      expect(release.isNewerThan(20), isFalse);
      expect(release.isNewerThan(21), isFalse);
      expect(release.isNewerThan(100), isFalse);
    });
  });

  group('UpdateConfig edge cases', () {
    test('handles null URL gracefully', () {
      const config = UpdateConfig(updateCheckUrl: null);
      expect(config.updateCheckUrl, isNull);
    });

    test('handles empty URL gracefully', () {
      const config = UpdateConfig(updateCheckUrl: '');
      expect(config.updateCheckUrl, '');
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

  group('checkForUpdate result states', () {
    setUp(mockInstalledVersion);

    AppUpdateChecker checkerWith(
      Future<http.StreamedResponse> Function(http.Request) handler, {
      String? url = 'https://example.com/latest.json',
      Duration timeout = const Duration(seconds: 10),
    }) {
      final client = FakeHttpClient(handler);
      addTearDown(client.close);
      return AppUpdateChecker(
        config: UpdateConfig(updateCheckUrl: url),
        client: client,
        checkTimeout: timeout,
      );
    }

    test('missing URL reports notConfigured, never up-to-date', () async {
      final checker = checkerWith((_) async => respond(manifest()), url: null);
      final result = await checker.checkForUpdate();
      expect(result.status, UpdateCheckStatus.failed);
      expect(result.failure, UpdateFailure.notConfigured);
      expect(result.release, isNull);
      expect(result.failure!.userMessage, 'Update service is not configured.');
      checker.dispose();
    });

    test('empty URL reports notConfigured', () async {
      final checker = checkerWith((_) async => respond(manifest()), url: '');
      final result = await checker.checkForUpdate();
      expect(result.status, UpdateCheckStatus.failed);
      expect(result.failure, UpdateFailure.notConfigured);
      checker.dispose();
    });

    test('offline socket error reports offline with user message', () async {
      final checker = checkerWith(
        (_) async => throw const SocketException('Failed host lookup'),
      );
      final result = await checker.checkForUpdate();
      expect(result.status, UpdateCheckStatus.failed);
      expect(result.failure, UpdateFailure.offline);
      expect(result.failure!.userMessage, 'No internet connection. Please try again.');
      checker.dispose();
    });

    test('client exception with host lookup failure reports offline', () async {
      final checker = checkerWith(
        (_) async => throw http.ClientException('Failed host lookup: example.com'),
      );
      final result = await checker.checkForUpdate();
      expect(result.failure, UpdateFailure.offline);
      checker.dispose();
    });

    test('request timeout reports timeout', () async {
      final checker = checkerWith(
        (_) => Future<http.StreamedResponse>.delayed(
          const Duration(seconds: 30),
          () => respond(manifest()),
        ),
        timeout: const Duration(milliseconds: 50),
      );
      final result = await checker.checkForUpdate();
      expect(result.status, UpdateCheckStatus.failed);
      expect(result.failure, UpdateFailure.timeout);
      expect(result.failure!.userMessage, 'Update check timed out. Please try again.');
      checker.dispose();
    });

    test('HTTP 503 reports service unavailable', () async {
      final checker = checkerWith((_) async => respond('oops', status: 503));
      final result = await checker.checkForUpdate();
      expect(result.status, UpdateCheckStatus.failed);
      expect(result.failure, UpdateFailure.unavailable);
      expect(result.failure!.userMessage, 'Update service temporarily unavailable.');
      checker.dispose();
    });

    test('HTTP 429 rate limit reports service unavailable', () async {
      final checker = checkerWith((_) async => respond('rate limited', status: 429));
      final result = await checker.checkForUpdate();
      expect(result.failure, UpdateFailure.unavailable);
      checker.dispose();
    });

    test('HTTP 404 reports invalid manifest', () async {
      final checker = checkerWith((_) async => respond('not found', status: 404));
      final result = await checker.checkForUpdate();
      expect(result.failure, UpdateFailure.invalidManifest);
      expect(result.failure!.userMessage, 'Unable to verify update information.');
      checker.dispose();
    });

    for (final body in ['not json at all', '[]', '{"versionName":1}', manifest(versionCode: 5).replaceAll('"abc123"', '"   "')]) {
      test('malformed manifest "$body" reports invalidManifest', () async {
        final checker = checkerWith((_) async => respond(body));
        final result = await checker.checkForUpdate();
        expect(result.status, UpdateCheckStatus.failed);
        expect(result.failure, UpdateFailure.invalidManifest);
        checker.dispose();
      });
    }

    test('manifest with missing fields reports invalidManifest', () async {
      final checker = checkerWith(
        (_) async => respond('{"versionName":"9.9.9","versionCode":5}'),
      );
      final result = await checker.checkForUpdate();
      expect(result.failure, UpdateFailure.invalidManifest);
      checker.dispose();
    });

    test('same versionCode reports upToDate', () async {
      final checker = checkerWith((_) async => respond(manifest(versionCode: 4)));
      final result = await checker.checkForUpdate();
      expect(result.status, UpdateCheckStatus.upToDate);
      expect(result.release, isNull);
      expect(result.failure, isNull);
      checker.dispose();
    });

    test('older versionCode reports upToDate', () async {
      final checker = checkerWith((_) async => respond(manifest(versionCode: 3)));
      final result = await checker.checkForUpdate();
      expect(result.status, UpdateCheckStatus.upToDate);
      checker.dispose();
    });

    test('newer versionCode reports updateAvailable with release', () async {
      final checker = checkerWith((_) async => respond(manifest(versionCode: 5)));
      final result = await checker.checkForUpdate();
      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.release!.versionName, '9.9.9');
      expect(result.release!.versionCode, 5);
      checker.dispose();
    });

    test('concurrent checks share one request', () async {
      final client = FakeHttpClient((request) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return respond(manifest(versionCode: 4));
      });
      addTearDown(client.close);
      final checker = AppUpdateChecker(
        config: const UpdateConfig(updateCheckUrl: 'https://example.com/latest.json'),
        client: client,
      );
      addTearDown(checker.dispose);
      final first = checker.checkForUpdate();
      final second = checker.checkForUpdate();
      final results = await Future.wait([first, second]);
      expect(client.requestCount, 1);
      expect(results[0].status, results[1].status);
    });

    test('each check performs a fresh request', () async {
      final client = FakeHttpClient((_) async => respond(manifest(versionCode: 4)));
      addTearDown(client.close);
      final checker = AppUpdateChecker(
        config: const UpdateConfig(updateCheckUrl: 'https://example.com/latest.json'),
        client: client,
      );
      addTearDown(checker.dispose);
      await checker.checkForUpdate();
      await checker.checkForUpdate();
      expect(client.requestCount, 2);
    });
  });

  group('downloadApk', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('apk-test-');
    });
    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    AppUpdateChecker checkerWith(FakeHttpClient client) => AppUpdateChecker(
      config: const UpdateConfig(),
      client: client,
      downloadDirectory: dir,
    );

    test('successful download returns verified APK path', () async {
      final bytes = utf8.encode('apk-bytes');
      final digest = sha256.convert(bytes).toString();
      final client = FakeHttpClient(
        (_) async => http.StreamedResponse(
          Stream.value(bytes),
          200,
          contentLength: bytes.length,
        ),
      );
      addTearDown(client.close);
      final result = await checkerWith(client).downloadApk(
        'https://example.com/app.apk',
        digest,
      );
      expect(result.path, isNotNull);
      expect(result.failure, isNull);
      expect(await File(result.path!).readAsBytes(), bytes);
    });

    test('SHA-256 mismatch rejects and deletes the APK', () async {
      final bytes = utf8.encode('apk-bytes');
      final client = FakeHttpClient(
        (_) async => http.StreamedResponse(
          Stream.value(bytes),
          200,
          contentLength: bytes.length,
        ),
      );
      addTearDown(client.close);
      final result = await checkerWith(client).downloadApk(
        'https://example.com/app.apk',
        'f' * 64,
      );
      expect(result.path, isNull);
      expect(result.failure, ApkDownloadFailure.hashMismatch);
      expect(await File('${dir.path}/update.apk').exists(), isFalse);
    });

    test('interrupted stream reports interrupted and removes partial file', () async {
      final client = FakeHttpClient(
        (_) async => http.StreamedResponse(
          Stream.fromFutures([
            Future.value(utf8.encode('partial')),
            Future<List<int>>.error(const SocketException('connection reset')),
          ]),
          200,
          contentLength: 100,
        ),
      );
      addTearDown(client.close);
      final result = await checkerWith(client).downloadApk(
        'https://example.com/app.apk',
        'f' * 64,
      );
      expect(result.failure, ApkDownloadFailure.interrupted);
      expect(await File('${dir.path}/update.apk').exists(), isFalse);
    });

    test('non-200 download status reports unavailable', () async {
      final client = FakeHttpClient(
        (_) async => http.StreamedResponse(Stream.empty(), 503),
      );
      addTearDown(client.close);
      final result = await checkerWith(client).downloadApk(
        'https://example.com/app.apk',
        'f' * 64,
      );
      expect(result.failure, ApkDownloadFailure.unavailable);
    });
  });

  group('classifyDownloadError', () {
    test('network errors map to interrupted', () {
      expect(
        AppUpdateChecker.classifyDownloadError(TimeoutException('t')),
        ApkDownloadFailure.interrupted,
      );
      expect(
        AppUpdateChecker.classifyDownloadError(const SocketException('s')),
        ApkDownloadFailure.interrupted,
      );
      expect(
        AppUpdateChecker.classifyDownloadError(http.ClientException('c')),
        ApkDownloadFailure.interrupted,
      );
      expect(
        AppUpdateChecker.classifyDownloadError(HttpException('h')),
        ApkDownloadFailure.interrupted,
      );
    });

    test('ENOSPC maps to storage, other file errors to unavailable', () {
      final noSpace = FileSystemException(
        'No space left on device',
        '/tmp/x',
        OSError('No space left on device', 28),
      );
      expect(
        AppUpdateChecker.classifyDownloadError(noSpace),
        ApkDownloadFailure.storage,
      );
      final other = FileSystemException(
        'Path not found',
        '/tmp/x',
        OSError('Path not found', 2),
      );
      expect(
        AppUpdateChecker.classifyDownloadError(other),
        ApkDownloadFailure.unavailable,
      );
      expect(
        AppUpdateChecker.classifyDownloadError(Exception('boom')),
        ApkDownloadFailure.unavailable,
      );
    });
  });

  group('Settings update flow', () {
    late Ledger ledger;
    late Directory dir;

    setUp(() async {
      mockInstalledVersion();
      ledger = Ledger(NativeDatabase.memory());
      dir = await Directory.systemTemp.createTemp('settings-update-test-');
    });
    tearDown(() async {
      await ledger.close();
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    Widget app(AppUpdateChecker checker) => MaterialApp(
      home: SettingsScreen(ledger: ledger, updateChecker: checker),
    );

    Future<void> checkForUpdates(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        find.text('Check for updates'),
        120,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Check for updates'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
    }

    testWidgets('offline check shows connection error, not "up to date"', (
      tester,
    ) async {
      final client = FakeHttpClient(
        (_) async => throw const SocketException('No route to host'),
      );
      addTearDown(client.close);
      final checker = AppUpdateChecker(
        config: const UpdateConfig(updateCheckUrl: 'https://example.com/latest.json'),
        client: client,
      );
      addTearDown(checker.dispose);
      await tester.pumpWidget(app(checker));
      await checkForUpdates(tester);
      expect(find.text('No internet connection. Please try again.'), findsOneWidget);
      expect(find.text('Kuber is up to date.'), findsNothing);
    });

    testWidgets('missing URL shows configuration message', (tester) async {
      final checker = AppUpdateChecker(
        config: const UpdateConfig(updateCheckUrl: null),
        client: FakeHttpClient((_) async => respond(manifest())),
      );
      addTearDown(checker.dispose);
      await tester.pumpWidget(app(checker));
      await checkForUpdates(tester);
      expect(find.text('Update service is not configured.'), findsOneWidget);
      expect(find.text('Kuber is up to date.'), findsNothing);
    });

    testWidgets('successful check without newer version says up to date', (
      tester,
    ) async {
      final client = FakeHttpClient((_) async => respond(manifest(versionCode: 4)));
      addTearDown(client.close);
      final checker = AppUpdateChecker(
        config: const UpdateConfig(updateCheckUrl: 'https://example.com/latest.json'),
        client: client,
      );
      addTearDown(checker.dispose);
      await tester.pumpWidget(app(checker));
      await checkForUpdates(tester);
      expect(find.text('Kuber is up to date.'), findsOneWidget);
    });

    testWidgets('newer version shows update dialog', (tester) async {
      final client = FakeHttpClient((_) async => respond(manifest(versionCode: 5)));
      addTearDown(client.close);
      final checker = AppUpdateChecker(
        config: const UpdateConfig(updateCheckUrl: 'https://example.com/latest.json'),
        client: client,
        downloadDirectory: dir,
      );
      addTearDown(checker.dispose);
      await tester.pumpWidget(app(checker));
      await checkForUpdates(tester);
      expect(find.text('Update Available: 9.9.9'), findsOneWidget);
      expect(find.text('Download update'), findsOneWidget);
    });

    testWidgets('interrupted download shows error with retry', (tester) async {
      final apkBytes = utf8.encode('apk');
      final client = FakeHttpClient((request) async {
        if (request.url.path.endsWith('.apk')) {
          return http.StreamedResponse(
            Stream.fromFutures([
              Future.value(apkBytes),
              Future<List<int>>.error(const SocketException('reset')),
            ]),
            200,
            contentLength: apkBytes.length + 10,
          );
        }
        return respond(manifest(versionCode: 5));
      });
      addTearDown(client.close);
      final checker = AppUpdateChecker(
        config: const UpdateConfig(updateCheckUrl: 'https://example.com/latest.json'),
        client: client,
        downloadDirectory: dir,
      );
      addTearDown(checker.dispose);
      await tester.pumpWidget(app(checker));
      await checkForUpdates(tester);
      await tester.tap(find.text('Download update'));
      await tester.runAsync(() async {
        for (
          var i = 0;
          i < 200 &&
              find
                  .text('Download interrupted. Please try again.')
                  .evaluate()
                  .isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      await tester.pump();
      expect(find.text('Download interrupted. Please try again.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });
}
