import 'dart:io';

import 'package:drift/native.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:test/test.dart';

void main() {
  final december = DateTime(2026, 12, 31);
  final january = DateTime(2027, 1, 1);
  late Ledger ledger;
  late Directory directory;
  late File file;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp();
    file = File('${directory.path}/test.sqlite');
    ledger = Ledger(NativeDatabase(file));
  });

  tearDown(() async {
    await ledger.close();
    await directory.delete(recursive: true);
  });

  test(
    'v3 upgrade keeps spending and monthly category limits survive reopen',
    () async {
      await ledger.spend('Tea', 500, december, tags: ['Food', 'travel']);
      await ledger.customStatement('DROP INDEX bill_occurrence');
      await ledger.customStatement('ALTER TABLE bills DROP COLUMN schedule_id');
      await ledger.customStatement('DROP TABLE schedules');
      await ledger.customStatement('DROP TABLE category_limits');
      await ledger.customStatement('PRAGMA user_version=3');
      await ledger.close();
      ledger = Ledger(NativeDatabase(file));
      await ledger.setLimit(december, ' Food ', 800);
      await ledger.setLimit(december, 'food', 900, revision: 1);
      await expectLater(
        ledger.setLimit(december, 'food', 1000, revision: 1),
        throwsA(isA<StaleBudget>()),
      );
      await ledger.close();
      ledger = Ledger(NativeDatabase(file));
      final overview = await ledger.overview(december);
      expect(overview.limits['food']!.paise, 900);
      expect(overview.expenses.single.category, 'food');
      expect((await ledger.overview(january)).limits, isEmpty);
      expect(
        (await ledger.expensesBetween(december, january)).single.paise,
        500,
      );
    },
  );

  test(
    'zero clears just one category and month, with stale edit protection',
    () async {
      await ledger.spend('Tea', 500, december, tags: ['food']);
      await ledger.setBudget(december, 9000);
      await ledger.setLimit(december, 'food', 1000);
      await ledger.setLimit(december, 'rent', 5000);
      await ledger.setLimit(january, 'food', 2000);
      await ledger.setLimit(december, 'food', 1200, revision: 1);
      await expectLater(
        ledger.setLimit(december, 'food', 0, revision: 1),
        throwsA(isA<StaleBudget>()),
      );
      await ledger.setLimit(december, ' FOOD ', 0, revision: 2);
      await expectLater(
        ledger.setLimit(december, 'food', 800, revision: 2),
        throwsA(isA<StaleBudget>()),
      );
      await ledger.close();
      ledger = Ledger(NativeDatabase(file));
      final summary = await ledger.overview(december);
      expect(summary.limits.keys, ['rent']);
      expect(summary.spent, 500);
      expect(summary.budget, 9000);
      expect((await ledger.overview(january)).limits['food']!.paise, 2000);
      expect(parsePaise('0.00'), isNull);
      expect(parsePaise('0.00', allowZero: true), 0);
    },
  );

  test('a paid receipt creates one linked payment even on replay', () async {
    for (var i = 0; i < 2; i++) {
      await ledger.add(
        'Market',
        1250,
        null,
        operationId: 'same',
        paidOn: december,
        attachment: (name: 'scan.image', digest: 'test'),
      );
    }
    final data = await ledger.overview(december);
    expect(data.spent, 1250);
    expect(data.outstanding, 0);
    expect(data.expenses.single.billId, data.bills.single.id);
  });

  Future<void> removeCaptureSchema() async {
    await ledger.customStatement('DROP INDEX bill_occurrence');
    await ledger.customStatement('ALTER TABLE bills DROP COLUMN schedule_id');
    await ledger.customStatement('DROP TABLE schedules');
    await ledger.customStatement('DROP TABLE category_limits');
    await ledger.customStatement('DROP TABLE attachments');
    for (final table in ['bills', 'expenses']) {
      await ledger.customStatement('DROP INDEX ${table}_operation');
      await ledger.customStatement(
        'ALTER TABLE $table DROP COLUMN operation_id',
      );
    }
    await ledger.customStatement('ALTER TABLE bills DROP COLUMN invoice_date');
    await ledger.customStatement('ALTER TABLE budgets DROP COLUMN revision');
  }

  test('v2 preserves budgets, tags, dates and expense links', () async {
    await removeCaptureSchema();
    await ledger.customStatement(
      """INSERT INTO bills VALUES(9,'Power',800,'2027-01-01','["home"]')""",
    );
    await ledger.customStatement(
      "INSERT INTO expenses VALUES(5,9,700,'bill','2026-12-31','[]',NULL)",
    );
    await ledger.customStatement("INSERT INTO budgets VALUES('2026-12',1000)");
    await ledger.customStatement('PRAGMA user_version=2');
    await ledger.close();
    ledger = Ledger(NativeDatabase(file));
    final data = await ledger.overview(december);
    expect(data.budget, 1000);
    expect(data.spent, 700);
    expect(data.expenses.single.tags, ['home']);
    expect(data.expenses.single.billId, 9);
    expect(data.bills.single.invoice, isNull);
    expect(data.bills.single.due, '2027-01-01');
    expect(data.bills.single.paise, 800);
    expect(
      (await ledger.customSelect('SELECT id FROM expenses').getSingle())
          .read<int>('id'),
      5,
    );
  });

  test(
    'retries survive reopening, new intentional entries stay distinct',
    () async {
      Future<void> submit(String key) async {
        await ledger.add('Tea', 100, null, operationId: 'bill$key');
        await ledger.spend('Tea', 100, december, operationId: 'expense$key');
      }

      await submit('1');
      await ledger.close();
      ledger = Ledger(NativeDatabase(file));
      await Future.wait([submit('1'), submit('2')]);
      final data = await ledger.overview(december);
      expect(data.spent, 200);
      expect(data.outstanding, 200);
    },
  );

  test('stale budget cannot overwrite a newer edit', () async {
    await ledger.setBudget(december, 500, expectedRevision: 0);
    final old = await ledger.overview(december);
    await ledger.setBudget(december, 600, expectedRevision: old.budgetRevision);
    await expectLater(
      ledger.setBudget(december, 700, expectedRevision: old.budgetRevision),
      throwsA(isA<StaleBudget>()),
    );
    expect((await ledger.overview(december)).budget, 600);
  });

  test(
    'competing writer returns control and can retry after rollback',
    () async {
      await ledger.bills();
      final other = Ledger(NativeDatabase(file));
      try {
        await other.bills();
        await other.customStatement('BEGIN IMMEDIATE');
        final watch = Stopwatch()..start();
        await expectLater(
          ledger.spend('Tea', 100, december, operationId: 'id'),
          throwsA(predicate((e) => e.toString().contains('locked'))),
        );
        expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
        await other.customStatement('ROLLBACK');
        await ledger.spend('Tea', 100, december, operationId: 'id');
        expect((await ledger.overview(december)).spent, 100);
      } finally {
        await other.close();
      }
    },
  );

  test(
    'monthly spending excludes outstanding bills and survives restart',
    () async {
      await ledger.add(
        'Power',
        10001,
        december,
        tags: [' Utilities ', 'utilities'],
      );
      final id = (await ledger.bills()).single.id;
      await ledger.add('Internet', 79900, january);
      await ledger.spend(
        'Dinner',
        12345,
        december,
        tags: [' Food ', 'food', '', 'travel'],
      );
      await ledger.setBudget(december, 80000);
      await ledger.setBudget(DateTime(2026, 12, 1), 90000);
      await ledger.setBudget(january, 20000);
      expect((await ledger.overview(december)).outstanding, 89901);
      await ledger.pay(id, january);
      await ledger.pay(id, january);
      await ledger.close();
      ledger = Ledger(NativeDatabase(file));
      final previous = await ledger.overview(december);
      expect(previous.spent, 12345);
      expect(previous.budget, 90000);
      expect(previous.expenses.single.tags, ['food', 'travel']);
      expect(previous.expenses.single.billId, isNull);
      final current = await ledger.overview(january);
      expect(current.spent, 10001);
      expect(current.outstanding, 79900);
      expect(current.budget, 20000);
      expect(current.expenses.single.billId, id);
      expect(current.expenses.single.tags, ['utilities']);
      expect(current.expenses.single.label, 'Power');
      expect((await ledger.overview(DateTime(2027, 2))).budget, isNull);
    },
  );

  test('invalid entries never change totals', () async {
    expect(() => ledger.add(' ', 1, null), throwsArgumentError);
    expect(() => ledger.spend('Meal', -1, december), throwsArgumentError);
    expect(() => ledger.setBudget(december, 0), throwsArgumentError);
    final data = await ledger.overview(december);
    expect(data.spent, 0);
    expect(data.bills, isEmpty);
    expect(data.budget, isNull);
  });

  test('upgrade from v1 retains old paid and unpaid bills', () async {
    await removeCaptureSchema();
    await ledger.customStatement('DROP TABLE budgets');
    await ledger.customStatement('ALTER TABLE bills DROP COLUMN tags');
    await ledger.customStatement('DROP INDEX expenses_by_day');
    await ledger.customStatement('ALTER TABLE expenses DROP COLUMN tags');
    await ledger.customStatement(
      'ALTER TABLE expenses DROP COLUMN description',
    );
    await ledger.customStatement(
      "INSERT INTO bills VALUES(1,'Music',5900,NULL),(2,'Alphabet',15000,NULL)",
    );
    await ledger.customStatement(
      "INSERT INTO expenses VALUES(1,1,5900,'bill','2026-12-11')",
    );
    await ledger.customStatement('PRAGMA user_version=1');
    await ledger.close();
    ledger = Ledger(NativeDatabase(file));
    final data = await ledger.overview(december);
    expect(data.spent, 5900);
    expect(data.outstanding, 15000);
    expect(data.expenses.single.billId, 1);
    expect(data.expenses.single.tags, isEmpty);
    await ledger.pay(1, december);
    await ledger.pay(2, december);
    await ledger.spend('Tea', 1000, december);
    expect((await ledger.overview(december)).spent, 21900);
  });
}
