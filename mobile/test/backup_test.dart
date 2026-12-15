import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kuberai_mobile/backup.dart';
import 'package:kuberai_mobile/backup_screen.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/receipt_store.dart';

void main() {
  late Directory dir;
  late Ledger db;
  late ReceiptStore store;
  late File backup;
  late Attachment attachment;
  final date = DateTime(2026, 12, 14);
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('backup-test-');
    db = Ledger(NativeDatabase(File('${dir.path}/ledger.sqlite')));
    store = ReceiptStore(Directory('${dir.path}/receipts'));
    final source = await File('${dir.path}/photo').writeAsBytes([1, 2, 3, 4]);
    attachment = await store.stage(source, false);
    backup = File('${dir.path}/saved.kuber');
    await db.add(
      'Rent',
      45000,
      date,
      invoice: date,
      tags: ['housing'],
      repeatMonths: 1,
      attachment: attachment,
      paidOn: date,
    );
    await db.add('Power', 10001, null, tags: ['utilities']);
    await db.spend('Tea', 1500, date, tags: ['food']);
    await db.setBudget(date, 100000);
    await db.setLimit(date, 'food', 10000);
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });

  Future<void> reopen() async {
    await db.close();
    db = Ledger(NativeDatabase(File('${dir.path}/ledger.sqlite')));
  }

  Future<void> mutate(
    void Function(Map<String, dynamic>) edit, {
    bool sign = true,
  }) async {
    final data =
        jsonDecode(await backup.readAsString()) as Map<String, dynamic>;
    edit(data);
    if (sign)
      data['sha256'] = sha256
          .convert(utf8.encode(jsonEncode(data['payload'])))
          .toString();
    await backup.writeAsString(jsonEncode(data));
  }

  test('round trip restores IDs links totals schedules budgets tags and receipt bytes', () async {
    await createBackup(db, store, backup);
    final checked = await checkBackup(backup);
    expect(checked.bills, 2);
    expect(checked.expenses, 2);
    expect(checked.receipts, 1);
    expect(checked.schedules, 1);
    final original = await db.bills();
    await db.add('Extra', 999, null);
    await checked.restore(db, store);
    await reopen();
    final restored = await db.overview(date);
    expect(restored.bills.map((b) => b.id), original.map((b) => b.id));
    expect(restored.spent, 46500);
    expect(restored.outstanding, 10001);
    expect(restored.budget, 100000);
    expect(restored.limits['food']!.paise, 10000);
    final paid = restored.bills.singleWhere((b) => b.paidOn != null);
    expect(paid.invoice, day(date));
    expect(paid.tags, ['housing']);
    expect(paid.scheduleId, restored.activeSchedules.keys.single);
    final name = (await db.attachmentNames()).single;
    expect(name, isNot(attachment.name));
    expect(await store.file(name).readAsBytes(), [1, 2, 3, 4]);
    await checked.restore(db, store);
    expect((await db.bills()).length, 2);
    expect((await db.overview(date)).spent, 46500);
    await store.reconcile(db);
    expect((await store.directory.list().toList()).length, 1);
  });

  test(
    'mid-restore failure rolls back and reopening cleans orphan receipts',
    () async {
      await createBackup(db, store, backup);
      final checked = await checkBackup(backup);
      await db.add('Keep', 99, null);
      await db.customStatement(
        "CREATE TRIGGER fail_restore BEFORE INSERT ON expenses BEGIN SELECT RAISE(ABORT,'injected'); END",
      );
      await expectLater(checked.restore(db, store), throwsA(anything));
      await reopen();
      expect((await db.bills()).length, 3);
      expect(await db.attachmentNames(), {attachment.name});
      await store.reconcile(db);
      expect(await store.file(attachment.name).readAsBytes(), [1, 2, 3, 4]);
      expect((await store.directory.list().toList()).length, 1);
      expect((await db.overview(date)).spent, 46500);
    },
  );

  test('receipt staging failure cannot replace current records', () async {
    await createBackup(db, store, backup);
    final checked = await checkBackup(backup);
    final blocked = await File('${dir.path}/blocked').writeAsString('file');
    await expectLater(
      checked.restore(db, ReceiptStore(Directory(blocked.path))),
      throwsA(anything),
    );
    expect((await db.bills()).length, 2);
    expect(await db.attachmentNames(), {attachment.name});
  });

  for (final corruption in [
    'checksum',
    'version',
    'foreign key',
    'path',
    'receipt',
    'date',
    'timestamp',
    'blank vendor',
    'blank description',
    'blank category',
    'type',
    'duplicate',
    'table',
  ]) {
    test('rejects $corruption before changing the ledger', () async {
      await createBackup(db, store, backup);
      await mutate((data) {
        final payload = data['payload'] as Map;
        final tables = payload['tables'] as Map;
        switch (corruption) {
          case 'checksum':
            data['sha256'] = 'wrong';
          case 'version':
            data['version'] = 42;
          case 'foreign key':
            tables['expenses'][0]['bill_id'] = 123456;
          case 'path':
            final name = tables['attachments'][0]['name'];
            tables['attachments'][0]['name'] = '../escape';
            payload['files']['../escape'] = payload['files'].remove(name);
          case 'receipt':
            payload['files'][attachment.name] = 'AQI=';
          case 'date':
            tables['bills'][0]['due'] = '2026-02-30';
          case 'timestamp':
            payload['created'] = '2026-02-30T00:00:00.000Z';
          case 'blank vendor':
            tables['bills'][0]['vendor'] = ' ';
          case 'blank description':
            tables['expenses'].firstWhere(
              (e) => e['bill_id'] == null,
            )['description'] = '';
          case 'blank category':
            tables['category_limits'][0]['category'] = ' ';
          case 'type':
            tables['bills'][0]['vendor'] = 42;
          case 'duplicate':
            tables['bills'].add(tables['bills'][0]);
          case 'table':
            tables['unknown'] = tables.remove('bills');
        }
      }, sign: corruption != 'checksum');
      await expectLater(checkBackup(backup), throwsA(isA<BackupFailure>()));
      expect((await db.overview(date)).spent, 46500);
      expect(await db.attachmentNames(), {attachment.name});
    });
  }

  test(
    'missing or changed source receipts cannot produce a successful backup',
    () async {
      await store.file(attachment.name).writeAsBytes([9]);
      await expectLater(
        createBackup(db, store, backup),
        throwsA(isA<BackupFailure>()),
      );
      expect(await backup.exists(), false);
    },
  );

  test('invalid UTF-8 is reported as a damaged backup', () async {
    await backup.writeAsBytes([255, 255]);
    await expectLater(checkBackup(backup), throwsA(isA<BackupFailure>()));
  });

  test('truncated JSON cannot be restored', () async {
    await backup.writeAsString('{"format":');
    await expectLater(checkBackup(backup), throwsA(isA<BackupFailure>()));
    expect((await db.bills()).length, 2);
  });

  test('an empty backup clears records and a cancelled schedule can retain an undated bill', () async {
    final schedule = (await db.schedules()).single;
    await db.cancelSchedule(schedule);
    final bill = (await db.bills()).singleWhere((b) => b.paidOn != null);
    await db.updateBill(
      bill,
      bill.vendor,
      bill.paise,
      tags: bill.tags,
      invoice: null,
      due: null,
    );
    await createBackup(db, store, backup);
    await (await checkBackup(backup)).restore(db, store);
    expect(await db.schedules(), isEmpty);
    final empty = Ledger(NativeDatabase.memory());
    try {
      await createBackup(empty, store, backup);
    } finally {
      await empty.close();
    }
    await (await checkBackup(backup)).restore(db, store);
    await reopen();
    expect(await db.bills(), isEmpty);
    expect(await db.attachmentNames(), isEmpty);
    final overview = await db.overview(date);
    expect(overview.expenses, isEmpty);
    expect(overview.budget, isNull);
    expect(overview.limits, isEmpty);
  });

  testWidgets(
    'restore preview can be cancelled and successful restore rebuilds reminders',
    (tester) async {
      late CheckedBackup checked;
      await tester.runAsync(() async {
        await createBackup(db, store, backup);
        checked = await checkBackup(backup);
        await db.add('Keep unless confirmed', 100, null);
      });
      const documents = MethodChannel('kuberai/documents');
      const reminders = MethodChannel('kuberai/reminders');
      final calls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(documents, (call) async {
        calls.add(call.method);
        return call.method == 'pickBackup' ? backup.path : null;
      });
      messenger.setMockMethodCallHandler(reminders, (call) async {
        calls.add(call.method);
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(documents, null);
        messenger.setMockMethodCallHandler(reminders, null);
      });
      var restored = false;
      await tester.pumpWidget(
        MaterialApp(
          home: BackupScreen(
            ledger: db,
            receipts: store,
            restored: () => restored = true,
          ),
        ),
      );
      Future<void> choose() async {
        await tester.ensureVisible(find.text('Choose backup'));
        await tester.runAsync(() async {
          await tester.tap(find.text('Choose backup'));
          // Wait for the filesystem validation before pumping the dialog.
          for (
            var i = 0;
            i < 100 && !find.text('Replace this ledger?').evaluate().isNotEmpty;
            i++
          ) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
            await tester.pump();
          }
        });
        await tester.pump(const Duration(milliseconds: 400));
      }

      await choose();
      expect(find.text('Replace this ledger?'), findsOneWidget);
      await tester.tap(find.text('Keep current data'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      expect((await db.bills()).length, 3);
      expect(restored, false);
      await choose();
      await tester.runAsync(() async {
        await tester.tap(find.text('Replace ledger'));
        for (var i = 0; i < 100 && !restored; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      expect(restored, true);
      expect((await db.bills()).length, checked.bills);
      expect(
        calls,
        containsAllInOrder([
          'pickBackup',
          'clearBackup',
          'pickBackup',
          'reset',
          'sync',
          'clearBackup',
        ]),
      );
    },
  );
}
