import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/reminders.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('7 and 1 days use local calendar dates and skip expired windows', () {
    const month = LedgerMonth(
      [
        Bill(1, 'Phone', 500, '2028-01-02', null),
        Bill(2, 'Paid', 300, '2028-01-02', '2027-12-12'),
        Bill(3, 'Unknown', 450, null, null),
      ],
      [],
      null,
    );
    ReminderPlan at(DateTime date) => planReminders(month, date);
    expect(at(DateTime(2027, 12, 25)).next, DateTime(2027, 12, 26, 9));
    final week = at(DateTime(2027, 12, 26, 9));
    expect(week.alerts.keys, ['bill:1:2028-01-02:7']);
    expect(week.next, DateTime(2028, 1, 1, 9));
    expect(at(DateTime(2027, 12, 26, 22)).alerts, week.alerts);
    expect(at(DateTime(2027, 12, 27)).alerts, isEmpty);
    final tomorrow = at(DateTime(2028, 1, 1, 10));
    expect(tomorrow.alerts.keys, ['bill:1:2028-01-02:1']);
    expect(tomorrow.next, isNull);
    expect(at(DateTime(2028, 1, 2)).alerts, isEmpty);
  });

  test('projected month-end repeats keep the same key after generation', () {
    final next = DateTime(2028, 1, 31);
    final schedule = BillSchedule(
      id: 'rent',
      vendor: 'Rent',
      paise: 1000,
      next: next,
      anchor: 31,
      months: 1,
    );
    final now = DateTime(2028, 2, 22, 10);
    final projected = planReminders(
      LedgerMonth([], [], null, 0, {}, {'rent': schedule}),
      now,
    );
    final generated = planReminders(
      const LedgerMonth(
        [Bill(9, 'Rent', 1000, '2028-02-29', null, [], null, 'rent')],
        [],
        null,
      ),
      now,
    );
    expect(projected.alerts, generated.alerts);
    expect(projected.alerts.length, 1);
    expect(projected.next, DateTime(2028, 2, 28, 9));
    expect(
      planReminders(
        LedgerMonth([], [], null, 0, {}, {'rent': schedule}),
        DateTime(2028, 2, 28, 10),
      ).next,
      DateTime(2028, 3, 24, 9),
    );
  });

  test(
    'reopening, editing, paying and deleting rebuild the pending alarm',
    () async {
      final directory = await Directory.systemTemp.createTemp();
      final file = File('${directory.path}/bills.sqlite');
      var db = Ledger(NativeDatabase(file));
      addTearDown(() async {
        await db.close();
        await directory.delete(recursive: true);
      });
      final now = DateTime(2028, 3, 1, 10);
      Future<ReminderPlan> read() async =>
          planReminders(await db.overview(now), now);
      await db.add('One', 100, DateTime(2028, 3, 8));
      await db.add('Two', 200, DateTime(2028, 3, 8));
      final original = await read();
      expect(original.alerts.length, 2);
      await db.close();
      db = Ledger(NativeDatabase(file));
      expect((await read()).alerts, original.alerts);
      final bills = await db.bills();
      await db.updateBill(
        bills.first,
        'Moved',
        200,
        tags: [],
        invoice: null,
        due: DateTime(2028, 3, 20),
      );
      expect((await read()).alerts.length, 1);
      await db.pay(bills.last.id, now);
      expect((await read()).alerts, isEmpty);
      expect((await read()).next, DateTime(2028, 3, 13, 9));
      await db.deleteBill((await db.bills()).first);
      expect((await read()).next, isNull);
    },
  );

  testWidgets('reminders are opt-in and blocked permission opens settings', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(reminderChannel, (
      MethodCall call,
    ) async {
      calls.add(call.method);
      return call.method == 'status' ? 'off' : 'blocked';
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(reminderChannel, null),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ReminderSwitch(refresh: () {})),
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, ['status']);
    await tester.tap(find.text('Bill reminders'));
    await tester.pumpAndSettle();
    expect(find.textContaining('blocked'), findsOneWidget);
    await tester.tap(find.text('Bill reminders'));
    await tester.pumpAndSettle();
    expect(calls, ['status', 'enable', 'settings']);
  });
}
