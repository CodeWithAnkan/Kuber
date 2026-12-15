import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/analytics.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:material_ui/material_ui.dart';

class _DelayedLedger extends Ledger {
  _DelayedLedger() : super(NativeDatabase.memory());
  final requests = <Completer<List<Expense>>>[];

  @override
  Future<List<Expense>> expensesBetween(DateTime start, DateTime end) {
    final request = Completer<List<Expense>>();
    requests.add(request);
    return request.future;
  }
}

void main() {
  testWidgets('Top five categories retain the full spending total', (
    tester,
  ) async {
    final ledger = _DelayedLedger();
    addTearDown(ledger.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Analytics(
            ledger: ledger,
            summary: const LedgerMonth([], [], null),
          ),
        ),
      ),
    );
    final date = day(DateTime.now());
    ledger.requests.single.complete([
      for (final amount in [1, 4, 2, 5, 3, 6])
        Expense(null, 'Item', amount * 100, date, ['tag$amount']),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('5 of 6'), findsOneWidget);
    expect(find.text('Tag1'), findsNothing);
    for (var i = 2; i <= 6; i++) {
      expect(find.text('Tag$i'), findsOneWidget);
    }
    expect(
      find.descendant(
        of: find.byKey(const Key('analytics-total')),
        matching: find.text('₹21.00'),
      ),
      findsOneWidget,
    );
    expect(find.text('29% of total'), findsOneWidget);
    Future<void> toggle(String name) async {
      await tester.ensureVisible(find.text(name));
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }

    await toggle('Tag6');
    expect(find.text('Item'), findsOneWidget);
    expect(find.text(money(600)), findsNWidgets(2));
    expect(find.byIcon(Icons.more_vert), findsNothing);
    await toggle('Tag5');
    expect(find.text('Item'), findsOneWidget);
    await toggle('Tag5');
    expect(find.text('Item'), findsNothing);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'Category details use only current payments and reset on period change, reduced motion $reduced',
      (tester) async {
        final ledger = _DelayedLedger();
        addTearDown(ledger.close);
        final now = DateTime.now();
        final today = day(now);
        final old = day(DateTime(now.year, now.month, 0));
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(
                disableAnimations: reduced,
                size: const Size(360, 780),
              ),
              child: Scaffold(
                body: Analytics(
                  ledger: ledger,
                  summary: const LedgerMonth([], [], null),
                ),
              ),
            ),
          ),
        );
        final entries = [
          Expense(1, 'Meter bill', 1000, today, ['utilities']),
          Expense(null, 'Fuel', 2000, today, ['utilities', 'travel']),
          Expense(null, 'Previous charge', 4000, old, ['utilities']),
        ];
        ledger.requests.single.complete(entries);
        await tester.pumpAndSettle();
        final category = find.text('Utilities').last;
        await tester.ensureVisible(category);
        await tester.tap(category);
        await tester.pumpAndSettle();
        expect(find.text('Meter bill'), findsOneWidget);
        expect(find.text('Fuel'), findsOneWidget);
        expect(find.text('Previous charge'), findsNothing);
        expect(find.textContaining('Paid bill'), findsOneWidget);
        expect(find.byIcon(Icons.more_vert), findsNothing);
        await tester.ensureVisible(find.text('Week'));
        await tester.tap(find.text('Week'));
        await tester.pump();
        ledger.requests.last.complete(entries.take(2).toList());
        await tester.pumpAndSettle();
        expect(find.text('Meter bill'), findsNothing);
        expect(find.text('Fuel'), findsNothing);
      },
    );

    testWidgets(
      'Analytics retargets charts without remounting, reduced motion $reduced',
      (tester) async {
        final ledger = _DelayedLedger();
        addTearDown(ledger.close);
        final date = day(DateTime.now());
        Expense entry(String name, int amount) =>
            Expense(null, name, amount, date, [name]);
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Scaffold(
                body: Analytics(
                  ledger: ledger,
                  summary: const LedgerMonth([], [], null),
                ),
              ),
            ),
          ),
        );
        ledger.requests.single.complete([
          entry('food', 7500),
          entry('travel', 2500),
        ]);
        await tester.pumpAndSettle();
        final ring = find.byKey(const Key('spending-ring'));
        final line = find.byKey(const Key('analytics-trend'));
        final pill = find.byKey(const Key('analytics-period-pill'));
        final ringElement = tester.element(ring);
        final lineElement = tester.element(line);
        final x = tester.getCenter(pill).dx;
        final weekX = tester.getCenter(find.text('Week')).dx;
        final food = find.byKey(const Key('ring-label-food'));
        final foodElement = tester.element(food);
        await tester.tap(find.text('Week'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));
        expect(
          tester.getCenter(pill).dx,
          reduced ? closeTo(weekX, 1) : inExclusiveRange(weekX, x),
        );
        expect(find.byType(CircularProgressIndicator), findsNothing);
        String total() => tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(const Key('analytics-total')),
                matching: find.byType(Text),
              ),
            )
            .data!;
        expect(total(), '₹100.00');
        ledger.requests.last.complete([
          entry('food', 1000),
          entry('books', 4000),
        ]);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 210));
        expect(tester.element(ring), same(ringElement));
        expect(tester.element(line), same(lineElement));
        expect(tester.element(food), same(foodElement));
        if (!reduced) {
          expect(find.byKey(const Key('ring-label-travel')), findsOneWidget);
          expect(find.byKey(const Key('ring-label-books')), findsOneWidget);
          expect(total(), isNot(anyOf('₹100.00', '₹50.00')));
          final label = tester
              .widget<Text>(
                find.descendant(of: food, matching: find.textContaining('%')),
              )
              .data!;
          expect(int.parse(label.split('%').first), inExclusiveRange(20, 75));
        }
        await tester.pumpAndSettle();
        expect(total(), '₹50.00');
        expect(find.text('20% · ₹10.00'), findsOneWidget);
        expect(find.byKey(const Key('ring-label-travel')), findsNothing);
        await tester.tap(find.text('Year'));
        await tester.pump();
        final stale = ledger.requests.last;
        await tester.tap(find.text('Month'));
        await tester.pump();
        ledger.requests.last.complete([entry('travel', 12000)]);
        await tester.pumpAndSettle();
        stale.complete([entry('books', 99000)]);
        await tester.pumpAndSettle();
        expect(find.text('Total Monthly Spending'), findsOneWidget);
        expect(total(), '₹120.00');
        expect(find.text('₹990.00'), findsNothing);
        expect(tester.element(ring), same(ringElement));
      },
    );
  }
}
