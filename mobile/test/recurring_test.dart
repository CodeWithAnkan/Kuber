import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  late Directory dir;
  late File file;
  late Ledger ledger;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp();
    file = File('${dir.path}/ledger.sqlite');
    ledger = Ledger(NativeDatabase(file));
  });
  tearDown(() async {
    await ledger.close();
    await dir.delete(recursive: true);
  });
  Future<void> reopen() async {
    await ledger.close();
    ledger = Ledger(NativeDatabase(file));
  }

  final jan = DateTime(2028, 1, 31);
  final monthly = BillSchedule(
    id: 'rent',
    vendor: 'Rent',
    paise: 45000,
    next: jan,
    anchor: 31,
    months: 1,
    tags: ['Home'],
  );
  test(
    'v4 migration keeps linked payments, attachments and category budgets',
    () async {
      await ledger.add(
        'A',
        100,
        jan,
        paidOn: jan,
        attachment: (name: 'a', digest: 'a'),
      );
      await ledger.setBudget(jan, 500);
      await ledger.setLimit(jan, 'home', 200);
      await ledger.customStatement('DROP INDEX bill_occurrence');
      await ledger.customStatement('ALTER TABLE bills DROP COLUMN schedule_id');
      await ledger.customStatement('DROP TABLE schedules');
      await ledger.customStatement('PRAGMA user_version=4');
      await reopen();
      await ledger.saveSchedule(monthly, jan);
      final s = await ledger.overview(jan);
      expect(s.spent, 100);
      expect(s.outstanding, 45000);
      expect(s.expenses.single.billId, s.bills.last.id);
      expect(s.budget, 500);
      expect(s.limits['home']!.paise, 200);
      expect(await ledger.attachmentNames(), {'a'});
    },
  );
  test(
    'catch up after reopening, replay, concurrent generation and month-end',
    () async {
      await ledger.saveSchedule(monthly, DateTime(2028, 1, 23));
      expect(await ledger.bills(), isEmpty);
      await ledger.saveSchedule(monthly, DateTime(2028, 1, 24));
      expect((await ledger.bills()).single.tags, ['home']);
      await reopen();
      final now = DateTime(2028, 4, 23);
      await Future.wait([ledger.generateBills(now), ledger.generateBills(now)]);
      await ledger.saveSchedule(monthly, now);
      expect((await ledger.bills()).map((b) => b.due), [
        '2028-01-31',
        '2028-02-29',
        '2028-03-31',
        '2028-04-30',
      ]);
      await ledger.customStatement(
        "UPDATE schedules SET next_due='2028-01-31'",
      );
      await ledger.generateBills(now);
      expect((await ledger.bills()).length, 4);
    },
  );
  test('leap anniversaries recover after short years', () async {
    final leap = DateTime(2028, 2, 29);
    await ledger.saveSchedule(
      BillSchedule(
        id: 'year',
        vendor: 'Year',
        paise: 10,
        months: 12,
        anchor: 29,
        next: leap,
      ),
      leap,
    );
    await ledger.generateBills(DateTime(2032, 2, 29));
    expect((await ledger.bills()).map((b) => b.due), [
      '2028-02-29',
      '2029-02-28',
      '2030-02-28',
      '2031-02-28',
      '2032-02-29',
    ]);
  });
  test('rollback, edit and cancellation preserve paid history and reject stale edits', () async {
    await ledger.customStatement(
      "CREATE TRIGGER fail BEFORE INSERT ON bills BEGIN SELECT RAISE(ABORT,'test'); END",
    );
    await expectLater(ledger.saveSchedule(monthly, jan), throwsA(anything));
    expect(await ledger.schedules(), isEmpty);
    await ledger.customStatement('DROP TRIGGER fail');
    await ledger.saveSchedule(monthly, jan);
    await ledger.pay((await ledger.bills()).single.id, jan);
    final old = (await ledger.schedules()).single;
    await ledger.saveSchedule(
      BillSchedule(
        id: old.id,
        vendor: 'New',
        paise: 999,
        next: old.next,
        anchor: old.anchor,
        months: 1,
        revision: old.revision,
      ),
      jan,
    );
    await expectLater(
      ledger.cancelSchedule(old),
      throwsA(isA<StaleSchedule>()),
    );
    await ledger.generateBills(DateTime(2028, 2, 29));
    await ledger.cancelSchedule((await ledger.schedules()).single);
    await reopen();
    await ledger.generateBills(DateTime(2029));
    final data = await ledger.overview(jan);
    expect(data.bills.length, 2);
    expect(data.spent, 45000);
    expect(data.outstanding, 999);
    expect(await ledger.schedules(), isEmpty);
  });
  test('Recurring scan replay and duplicate rejection keep one payment and schedule', () async {
    final due = DateTime(2096, 1, 31);
    Future<void> submit(String op) => ledger.add(
      'Power',
      12345,
      due,
      operationId: op,
      repeatMonths: 1,
      invoice: jan,
      tags: ['Power'],
      paidOn: jan,
      attachment: (name: 'scan.pdf', digest: 'same'),
    );
    await submit('first');
    await reopen();
    await submit('first');
    await expectLater(submit('another'), throwsA(isA<DuplicateReceipt>()));
    expect((await ledger.schedules()).single.next, DateTime(2096, 2, 29));
    await ledger.generateBills(DateTime(2096, 2, 22));
    final data = await ledger.overview(jan);
    expect(data.bills.length, 2);
    expect(data.spent, 12345);
    expect(data.outstanding, 12345);
    expect(data.bills.first.paidOn, isNull);
    expect(data.bills.first.invoice, isNull);
    expect(data.bills.first.tags, ['power']);
    expect(await ledger.attachmentNames(), {'scan.pdf'});
    expect(
      firstRepeat(DateTime(2024, 2, 29), 12, DateTime(2027, 3)),
      DateTime(2028, 2, 29),
    );
  });
  test('Bill edits preserve attachments, reject stale changes and protect payments', () async {
    await ledger.add(
      'Power',
      1000,
      jan,
      tags: ['Home'],
      invoice: jan,
      attachment: (name: 'a', digest: 'one'),
    );
    final original = (await ledger.bills()).single;
    Future<void> change(Bill b, int amount) => ledger.updateBill(
      b,
      'Electricity',
      amount,
      tags: ['Utilities'],
      invoice: jan,
      due: null,
    );
    await change(original, 1200);
    await expectLater(change(original, 1300), throwsA(isA<StaleBill>()));
    final edited = (await ledger.bills()).single;
    expect(edited.due, isNull);
    expect(edited.tags, ['utilities']);
    await ledger.pay(edited.id, jan);
    await expectLater(change(edited, 1500), throwsA(isA<StaleBill>()));
    final paid = (await ledger.bills()).single;
    await change(paid, 1600);
    await expectLater(change(paid, 1200), throwsA(isA<StaleBill>()));
    await reopen();
    expect((await ledger.overview(jan)).spent, 1600);
    expect(await ledger.attachmentNames(), {'a'});
  });
  test(
    'converting a paid bill keeps its receipt and creates one schedule',
    () async {
      await ledger.add(
        'Power',
        45000,
        null,
        paidOn: jan,
        attachment: (name: 'receipt', digest: 'sha'),
      );
      final bill = (await ledger.bills()).single;
      Future<void> convert() => ledger.updateBill(
        bill,
        'Power Co',
        45000,
        tags: ['utilities'],
        invoice: jan,
        due: jan,
        repeatMonths: 1,
      );
      await convert();
      await expectLater(convert(), throwsA(isA<StaleBill>()));
      await reopen();
      final current = (await ledger.bills()).single;
      expect(current.id, bill.id);
      expect(current.paidOn, day(jan));
      final schedule = (await ledger.schedules()).single;
      expect(current.scheduleId, schedule.id);
      expect(schedule.vendor, 'Power Co');
      expect(schedule.months, 1);

      expect(await ledger.attachmentNames(), {'receipt'});
      expect((await ledger.overview(jan)).spent, 45000);
    },
  );

  test('delete rejects stale bill and removes the linked payment', () async {
    await ledger.add(
      'Rent',
      45000,
      jan,
      tags: ['housing'],
      attachment: (name: 'receipt', digest: 'sha'),
    );
    final bill = (await ledger.bills()).single;
    await ledger.pay(bill.id, jan);
    await expectLater(ledger.deleteBill(bill), throwsA(isA<StaleBill>()));
    expect(await ledger.attachmentNames(), {'receipt'});
    expect(await ledger.deleteBill((await ledger.bills()).single), 'receipt');
    await reopen();
    expect(await ledger.attachmentNames(), isEmpty);
    final data = await ledger.overview(jan);
    expect(data.bills, isEmpty);
    expect(data.spent, 0);
    expect(data.expenses, isEmpty);
  });

  test(
    'scope changes later unpaid bills and schedule, protects paid occurrences',
    () async {
      await ledger.saveSchedule(monthly, DateTime(2028, 4, 30));
      final bills = await ledger.bills();
      final first = bills.first;
      await ledger.pay(bills[1].id, jan);
      await ledger.updateBill(
        first,
        'New rent',
        50000,
        tags: ['housing'],
        invoice: jan,
        due: DateTime(2028, 1, 25),
        includeFuture: true,
      );
      final after = await ledger.bills();
      expect(after.where((b) => b.paidOn == null).map((b) => b.due), [
        '2028-01-25',
        '2028-03-25',
        '2028-04-25',
      ]);
      expect(
        after.where((b) => b.paidOn == null).every((b) => b.paise == 50000),
        isTrue,
      );
      expect(after.last.paise, 45000);
      expect(after.last.due, '2028-02-29');
      expect((await ledger.schedules()).single.next, DateTime(2028, 5, 25));
      await ledger.deleteBill(after[1]);
      expect(await ledger.schedules(), hasLength(1));
      await ledger.deleteBills(after.first, includeFuture: true);
      expect(await ledger.schedules(), isEmpty);
      expect((await ledger.bills()).single.id, bills[1].id);
      expect((await ledger.overview(jan)).spent, 45000);
    },
  );

  test(
    'corrections move spending across months without duplicating transactions',
    () async {
      final old = DateTime(2020, 1, 5);
      final next = DateTime(2020, 2, 5);
      await ledger.add('Bill', 50000, old, paidOn: old);
      final bill = (await ledger.bills()).single;
      await ledger.updateBill(
        bill,
        'Paid',
        80000,
        tags: ['Food'],
        due: old,
        invoice: null,
        paidOn: next,
      );
      expect((await ledger.overview(old)).spent, 0);
      final updated = await ledger.overview(next);
      expect(updated.spent, 80000);
      expect(updated.expenses.single.category, 'food');
      await ledger.undoPayment(updated.bills.single);
      expect((await ledger.overview(next)).spent, 0);
      expect((await ledger.overview(next)).outstanding, 80000);
      for (var i = 0; i < 2; i++) {
        await ledger.spend('Same', 100, old);
      }
      final entry = (await ledger.standaloneExpenses()).first;
      await ledger.updateExpense(entry, 'Train', 700, next, tags: ['Travel']);
      await expectLater(
        ledger.deleteExpense(entry),
        throwsA(isA<StaleExpense>()),
      );
      expect((await ledger.overview(old)).spent, 100);
      final moved = (await ledger.overview(next)).expenses.single;
      expect(moved.id, entry.id);
      expect(moved.category, 'travel');
      await ledger.deleteExpense(moved);
      await reopen();
      expect((await ledger.standaloneExpenses()).single.label, 'Same');
    },
  );

  testWidgets('Edit bill starts monthly repeats on the same bill', (
    tester,
  ) async {
    final db = Ledger(NativeDatabase.memory());
    addTearDown(db.close);
    await db.add('Rent', 45000, DateTime.now());
    final original = (await db.bills()).single;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: LedgerScreen(ledger: db)),
      ),
    );
    await tester.pumpAndSettle();
    for (final target in [
      find.byTooltip('Actions for Rent'),
      find.text('Edit'),
      find.text('Recurring bill'),
      find.text('Save changes'),
    ]) {
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    final bill = (await db.bills()).single;
    expect(bill.id, original.id);
    expect(bill.scheduleId, (await db.schedules()).single.id);
    expect(find.text('Recurring monthly'), findsOneWidget);
    expect(find.byTooltip('Delete bill'), findsNothing);
    expect(find.byTooltip('Edit schedule'), findsOneWidget);
  });

  testWidgets(
    'Home creates, edits and stops a schedule without deleting the first bill',
    (tester) async {
      final db = Ledger(NativeDatabase.memory());
      addTearDown(db.close);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: LedgerScreen(ledger: db)),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        await tester.tap(find.text(text).last);
        await tester.pumpAndSettle();
      }

      expect(find.byTooltip('Recurring bills'), findsNothing);
      await tester.tap(find.byTooltip('Add bill'));
      await tester.pumpAndSettle();
      expect(find.text('Recurring bills'), findsNothing);
      await tap('Enter Bill manually');
      await tester.enterText(find.byType(TextFormField).first, 'Rent');
      await tester.enterText(find.byType(TextFormField).at(1), '450');
      await tester.ensureVisible(find.text('Add due date (optional)'));
      await tap('Add due date (optional)');
      await tap('OK');
      await tester.ensureVisible(find.text('Recurring bill'));
      await tap('Recurring bill');
      await tester.ensureVisible(find.text('Yearly'));
      await tap('Yearly');
      await tester.ensureVisible(find.text('Confirm bill'));
      await tap('Confirm bill');
      expect((await db.schedules()).single.months, 12);
      expect(find.text('Recurring yearly'), findsOneWidget);
      expect(find.byIcon(Icons.repeat), findsNothing);
      expect((await db.bills()).length, 1);
      expect(find.byTooltip('Edit bill'), findsNothing);
      expect(find.byTooltip('Edit schedule'), findsOneWidget);
      Future<void> scheduleAction(String label) async {
        final icon = find.byTooltip(label);
        await tester.ensureVisible(icon);
        await tester.pumpAndSettle();
        await tester.tap(icon);
        await tester.pumpAndSettle();
      }

      final original = (await db.bills()).single;
      final schedule = (await db.schedules()).single;
      await scheduleAction('Actions for Rent');
      await tap('Edit');
      await tap('This bill only');
      await tester.ensureVisible(find.text('Add invoice date (optional)'));
      await tap('Add invoice date (optional)');
      await tap('OK');
      final dueLabel = 'due date ${original.due}';
      await tester.ensureVisible(find.text(dueLabel));
      await tap(dueLabel);
      final date = DateTime.parse(original.due!);
      final changed = DateTime(date.year, date.month, date.day == 2 ? 3 : 2);
      await tap(changed.day.toString());
      await tap('OK');
      await tester.ensureVisible(find.text('Save changes'));
      await tap('Save changes');
      final edited = (await db.bills()).single;
      expect(edited.id, original.id);
      expect(edited.invoice, original.due);
      expect(edited.due, day(changed));
      expect((await db.schedules()).single.next, schedule.next);
      await scheduleAction('Edit schedule');

      await tester.enterText(find.byType(TextFormField).at(1), '500');
      await tap('Save');
      expect((await db.schedules()).single.paise, 50000);
      expect((await db.bills()).single.due, day(changed));
      expect((await db.bills()).single.paise, 45000);
      await scheduleAction('Delete schedule');
      expect(find.text('Delete schedule for Rent?'), findsOneWidget);
      expect((await db.schedules()).length, 1);
      await tap('Keep');
      expect((await db.schedules()).length, 1);
      await scheduleAction('Delete schedule');
      await tap('Delete schedule');
      expect(await db.schedules(), isEmpty);
      expect(find.byTooltip('Delete schedule'), findsNothing);
      expect(find.byTooltip('Edit schedule'), findsNothing);
      expect(find.byTooltip('Actions for Rent'), findsOneWidget);
      expect(find.text('Rent'), findsOneWidget);
      expect((await db.bills()).single.paise, 45000);
      await scheduleAction('Actions for Rent');
      await tap('Delete');
      await tap('Keep');
      expect((await db.bills()).single.id, original.id);
      await scheduleAction('Actions for Rent');
      await tap('Delete');
      await tap('Delete bill');
      expect(await db.bills(), isEmpty);
      expect(find.text('Rent'), findsNothing);
    },
  );
}
