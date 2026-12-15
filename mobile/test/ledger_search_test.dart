import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/ledger_search.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test(
    'all-time search combines names and tags without duplicating paid bills',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      final db = Ledger(NativeDatabase(File('${dir.path}/search.sqlite')));
      addTearDown(() async {
        await db.close();
        await dir.delete(recursive: true);
      });
      await db.add(
        'Electric Co',
        12005,
        DateTime(2026, 3, 1),
        tags: ['Utilities', 'Home'],
        repeatMonths: 1,
        attachment: (name: 'receipt.pdf', digest: 'sha'),
        paidOn: DateTime(2026, 2, 28),
      );
      await db.add('Phone', 400, null, tags: ['utilities']);
      await db.spend('Paper', 123, DateTime(2024, 2, 29), tags: ['work']);
      final rows = await readLedgerRows(db);
      expect(rows.length, 3);
      final filters = LedgerFilters()
        ..repeat = 'Monthly'
        ..receipt = 'PDF'
        ..min = 12005
        ..max = 12005
        ..tags.add('home')
        ..names.add('Electric Co')
        ..field = DateField.payment
        ..range = DateTimeRange(
          start: DateTime(2026, 2, 28),
          end: DateTime(2026, 2, 28),
        );
      expect(
        filterLedger(rows, 'co', filters: filters).single.kind,
        'Bill paid',
      );
      filters.field = DateField.due;
      expect(filterLedger(rows, '', filters: filters), isEmpty);
      expect(filterLedger(rows, '  UTILI  '), hasLength(2));
      expect(filterLedger(rows, 'co HOME').single.kind, 'Bill paid');
      expect(filterLedger(rows, 'WORK').single.name, 'Paper');
      expect(filterLedger(rows, 'missing'), isEmpty);
      expect(ledgerCsv(rows), contains('120.05,,2026-03-01,2026-02-28'));
    },
  );

  test('CSV handles quotes, commas, newlines, non-ASCII and formulas', () {
    final csv = ledgerCsv(const [
      LedgerRow('A, "B"\nC', 101, ['café', 'one,two']),
      LedgerRow('=1+1', 3, ['@name']),
    ]);
    expect(csv, contains('"A, ""B""\nC",1.01,,,,"café, one,two"\r\n'));
    expect(csv, contains("'=1+1"));
    expect(csv, contains("'@name"));
  });

  testWidgets('Search amounts align with the right edge of the divider', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LedgerSearch([
          LedgerRow('Electricity Bill', 290000, ['utilities']),
          LedgerRow('Coffee', 100, ['food']),
        ]),
      ),
    );
    final right = tester.getTopRight(find.byType(Divider)).dx;
    for (final amount in ['₹2900.00', '₹1.00']) {
      expect(tester.getTopRight(find.text(amount)).dx, closeTo(right, .01));
    }
  });

  testWidgets(
    'the export picker receives only visible matches and cancellation is silent',
    (tester) async {
      const channel = MethodChannel('kuberai/documents');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? saved;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'saveCsv');
        saved = call.arguments as String;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await tester.pumpWidget(
        const MaterialApp(
          home: LedgerSearch([
            LedgerRow('Phone', 300, ['utilities']),
            LedgerRow('Coffee', 100, ['food']),
          ]),
        ),
      );
      await tester.enterText(find.byType(TextField), 'food');
      await tester.pumpAndSettle();
      expect(find.text('1 result'), findsOneWidget);
      await tester.tap(find.text('Export CSV'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Matching results'));
      await tester.pumpAndSettle();
      expect(saved, contains('Coffee'));
      expect(saved, isNot(contains('Phone')));
      expect(find.byType(SnackBar), findsNothing);
    },
  );
  test('upcoming window crosses years and excludes payments and expenses', () {
    final f = LedgerFilters()..due = 'Next 7 days';
    final rows = filterLedger(
      const [
        LedgerRow('Today', 100, [], due: '2026-12-31'),
        LedgerRow('Seven', 100, [], due: '2027-01-07'),
        LedgerRow('Eight', 100, [], due: '2027-01-08'),
        LedgerRow('Paid', 100, [], due: '2027-01-01', paid: '2026-12-30'),
        LedgerRow('Expense', 100, [], expense: true),
      ],
      '',
      filters: f,
      now: DateTime(2026, 12, 31),
    );
    expect(rows.single.name, 'Seven');
  });

  testWidgets('filters preview and entire ledger export retain the saved URI', (
    tester,
  ) async {
    const channel = MethodChannel('kuberai/documents');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const uri = 'content://documents/file/42';
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'viewCsv') throw PlatformException(code: 'no_viewer');
      return uri;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      const MaterialApp(
        home: LedgerSearch([
          LedgerRow('Phone', 300, ['utilities']),
          LedgerRow('Coffee', 100, ['food'], expense: true),
        ]),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tap(find.byTooltip('Filters'));
    await tap(find.text('Unpaid bill'));
    await tap(find.text('Show 1 result'));
    expect(find.text('Coffee'), findsNothing);
    await tap(find.text('Export CSV'));
    await tap(find.text('Entire ledger'));
    expect(calls.single.arguments, contains('Coffee'));
    expect(calls.single.arguments, contains('Phone'));
    await tap(find.text('View'));
    expect(calls.last.method, 'viewCsv');
    expect(calls.last.arguments, uri);
    expect(find.textContaining('Install a CSV viewer'), findsOneWidget);
  });
}
