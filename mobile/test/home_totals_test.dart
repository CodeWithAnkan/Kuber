import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/main.dart';
import 'package:kuberai_mobile/planning.dart';
import 'package:material_ui/material_ui.dart';

class _DelayedLedger extends Ledger {
  _DelayedLedger() : super(NativeDatabase.memory());

  Completer<void>? gate;

  @override
  Future<LedgerMonth> overview(DateTime month) async {
    await gate?.future;
    return super.overview(month);
  }
}

void main() {
  const half = Duration(milliseconds: 175);

  Future<_DelayedLedger> openHome(
    WidgetTester tester, {
    bool reduce = false,
    bool empty = false,
    int? initialBill,
  }) async {
    tester.view.physicalSize = const Size(390, 875);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ledger = _DelayedLedger();
    addTearDown(ledger.close);
    if (initialBill != null) {
      await ledger.add('Invoice', initialBill, null);
    } else if (!empty) {
      await ledger.spend('Tea', 1234, DateTime.now());
    }
    ledger.gate = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(highContrast: true, disableAnimations: reduce),
            child: LedgerScreen(ledger: ledger),
          ),
        ),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    ledger.gate!.complete();
    if (initialBill != null) {
      await tester.pump();
      await tester.pump();
    } else {
      await tester.pumpAndSettle();
    }
    return ledger;
  }

  void totals(int outstanding, int spent, {int? today}) {
    expect(
      find.descendant(
        of: find.byKey(const Key('outstanding')),
        matching: find.text(money(outstanding)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('monthly')),
        matching: find.text(money(spent)),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('today')),
        matching: find.text(money(today ?? spent)),
      ),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  }

  Future<void> release(WidgetTester tester, _DelayedLedger ledger) async {
    ledger.gate!.complete();
    await tester.pump();
    await tester.pump();
  }

  for (final reduced in [false, true]) {
    testWidgets(
      'Home slides the filter and reveals rows, reduced motion $reduced',
      (tester) async {
        await openHome(tester, reduce: reduced);
        final pill = find.byKey(const Key('home-filter-pill'));
        final initial = tester.getCenter(pill).dx;
        final target = tester.getCenter(find.text('Expenses')).dx;
        final totalsCard = tester.element(find.byKey(const Key('monthly')));
        await tester.tap(find.text('Expenses'));
        await tester.pump();
        await tester.pump(half);
        final mid = tester.getCenter(pill).dx;
        expect(
          mid,
          reduced ? closeTo(target, 1) : inExclusiveRange(initial, target),
        );
        final fades = tester.widgetList<FadeTransition>(
          find.ancestor(
            of: find.text('Tea'),
            matching: find.byType(FadeTransition),
          ),
        );
        expect(
          fades.any((f) => f.opacity.value > 0 && f.opacity.value < 1),
          !reduced,
        );
        await tester.tap(find.text('Bills'));
        await tester.pump();
        if (!reduced) expect(tester.getCenter(pill).dx, closeTo(mid, .01));
        await tester.pumpAndSettle();
        expect(
          tester.getCenter(pill).dx,
          closeTo(tester.getCenter(find.text('Bills')).dx, 1),
        );
        await tester.ensureVisible(find.text('Paid Bills'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Paid Bills'));
        await tester.pumpAndSettle();
        expect(find.text('Payment history'), findsOneWidget);
        expect(
          tester.element(find.byKey(const Key('monthly'))),
          same(totalsCard),
        );
        totals(0, 1234);
      },
    );
  }

  testWidgets(
    'Calendar keeps its frame and previous data during a delayed month change',
    (tester) async {
      final ledger = await openHome(tester);
      await tester.tap(find.byTooltip('Calendar'));
      await tester.pumpAndSettle();
      final weekdays = tester.element(find.text('Sun'));
      final legend = tester.element(find.text('High Spend'));
      final arrow = tester.element(find.byTooltip('Previous month'));
      final now = DateTime.now();
      final previous = DateTime(now.year, now.month - 1);
      final labels = MaterialLocalizations.of(arrow);
      ledger.gate = Completer<void>();
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pump();
      await tester.pump(half);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text(labels.formatMonthYear(now)), findsOneWidget);
      expect(find.text('Tea'), findsOneWidget);
      await release(tester, ledger);
      await tester.pump(half);
      expect(find.text(labels.formatMonthYear(previous)), findsOneWidget);
      expect(find.text(labels.formatMonthYear(now)), findsOneWidget);
      expect(tester.element(find.text('Sun')), same(weekdays));
      expect(tester.element(find.text('High Spend')), same(legend));
      expect(tester.element(find.byTooltip('Previous month')), same(arrow));
      await tester.pumpAndSettle();
      expect(find.text(labels.formatMonthYear(now)), findsNothing);
      expect(find.text('Tea'), findsNothing);
      expect(find.text('₹0.00 total'), findsOneWidget);
      DateTime selection() =>
          tester.widget<ExpenseCalendar>(find.byType(ExpenseCalendar)).selected;
      expect(selection(), previous);
      final today = DateTime(now.year, now.month, now.day);
      for (final (direction, expected) in [
        ('Next month', today),
        ('Next month', DateTime(now.year, now.month + 1)),
        ('Previous month', today),
      ]) {
        await tester.tap(find.byTooltip(direction));
        await tester.pumpAndSettle();
        expect(selection(), expected);
      }
      expect(find.text('Tea'), findsOneWidget);
    },
  );

  testWidgets('Returning to Home retains three distinct totals', (
    tester,
  ) async {
    final ledger = await openHome(tester);
    final now = DateTime.now();
    final otherDay = DateTime(now.year, now.month, now.day == 1 ? 2 : 1);
    await ledger.spend('Train', 2000, otherDay);
    await ledger.add('Electricity', 45000, null);
    ProviderScope.containerOf(
      tester.element(find.byType(LedgerScreen)),
      listen: false,
    ).invalidate(overviewProvider((ledger, DateTime(now.year, now.month))));
    await tester.pumpAndSettle();
    totals(45000, 3234, today: 1234);
    await tester.tap(find.byTooltip('Calendar'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Home'));
    await tester.pump();
    totals(45000, 3234, today: 1234);
    await tester.pumpAndSettle();
    totals(45000, 3234, today: 1234);
  });

  for (final (label, formTitle) in [
    ('Enter Bill manually', 'Add a bill'),
    ('Add expense', 'Add expense'),
  ]) {
    testWidgets('$label slides over the sheet without moving Home', (
      tester,
    ) async {
      await openHome(tester);
      final heading = find.text('Outstanding bills');
      final card = tester.element(heading);
      final originalBounds = tester.getRect(heading);
      await tester.tap(find.byTooltip('Add bill'));
      await tester.pumpAndSettle();
      final option = find.widgetWithText(ListTile, label);
      final sheet = ModalRoute.of(tester.element(option))!;
      await tester.tap(option);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final title = find.descendant(
        of: find.byType(AppBar),
        matching: find.text(formTitle),
      );
      expect(sheet.animation!.status, AnimationStatus.completed);
      expect(title, findsOneWidget);
      final halfway = tester.getTopLeft(title);
      expect(tester.getRect(heading), originalBounds);
      expect(tester.element(heading), same(card));
      totals(0, 1234);
      await tester.pumpAndSettle();
      expect(option, findsNothing);
      expect(tester.getTopLeft(title).dy, lessThan(halfway.dy));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(option, findsNothing);
      expect(tester.element(heading), same(card));
      totals(0, 1234);
    });
  }

  testWidgets(
    'First save counts up after the editor closes on an empty ledger',
    (tester) async {
      await openHome(tester, empty: true);
      totals(0, 0);
      await tester.tap(find.byTooltip('Add bill'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter Bill manually'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.first, 'Electricity');
      await tester.enterText(fields.at(1), '450');
      await tester.ensureVisible(find.text('Confirm bill'));
      await tester.tap(find.text('Confirm bill'));
      await tester.pump();
      // Finish the reverse route transition without settling the amount animation.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump();
      await tester.pump();
      await tester.pump();
      expect(find.text('Mark paid'), findsOneWidget);
      totals(0, 0);
      await tester.pump(half);
      totals(22500, 0);
      await tester.pump(half);
      totals(45000, 0);
      await tester.tap(find.text('Bills'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All'));
      await tester.pump();
      totals(45000, 0);
    },
  );

  testWidgets('An existing invoice shows its exact value immediately', (
    tester,
  ) async {
    await openHome(tester, initialBill: 45002);
    totals(45002, 0);
    await tester.pump(half);
    totals(45002, 0);
    await tester.pump(half);
    totals(45002, 0);
  });

  testWidgets('Scrolling past the cache never replays a settled total', (
    tester,
  ) async {
    final ledger = await openHome(tester);
    final now = DateTime.now();
    for (var i = 0; i < 16; i++) {
      await ledger.add('Bill $i', 1000, null);
    }
    await ledger.spend('Lunch', 5000, now);
    ProviderScope.containerOf(
      tester.element(find.byType(LedgerScreen)),
      listen: false,
    ).invalidate(overviewProvider((ledger, DateTime(now.year, now.month))));
    await tester.pumpAndSettle();
    totals(16000, 6234);
    final scroll = Scrollable.of(
      tester.element(find.byKey(const Key('monthly'))),
    ).position;
    scroll.jumpTo(1500);
    await tester.pumpAndSettle();
    expect(scroll.pixels, greaterThan(1200));
    scroll.jumpTo(0);
    await tester.pump();
    totals(16000, 6234);
    await tester.pump(half);
    totals(16000, 6234);
  });
  testWidgets('Home retains both totals while adding and paying a ₹450 bill', (
    tester,
  ) async {
    final ledger = await openHome(tester);
    final heading = find.text('Outstanding bills');
    final original = tester.element(heading);
    totals(0, 1234);

    await tester.tap(find.byTooltip('Add bill'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter Bill manually'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, 'Electricity');
    await tester.enterText(fields.at(1), '450');
    ledger.gate = Completer<void>();
    await tester.ensureVisible(find.text('Confirm bill'));
    await tester.tap(find.text('Confirm bill'));
    await tester.pumpAndSettle();
    expect(tester.element(heading), same(original));
    totals(0, 1234);

    await release(tester, ledger);
    totals(0, 1234);
    await tester.pump(half);
    totals(22500, 1234);
    await tester.pump(half);
    totals(45000, 1234);

    ledger.gate = Completer<void>();
    await tester.tap(find.text('Mark paid'));
    await tester.pumpAndSettle();
    expect(tester.element(heading), same(original));
    totals(45000, 1234);
    await release(tester, ledger);
    totals(45000, 1234);
    await tester.pump(half);
    totals(22500, 23734);
    await tester.pump(half);
    totals(0, 46234);
    expect(tester.element(heading), same(original));
  });

  for (final reduce in [false, true]) {
    testWidgets(
      reduce
          ? 'Reduced motion jumps straight to exact paise'
          : 'Mid-count payment reverses from the visible value',
      (tester) async {
        final ledger = await openHome(tester, reduce: reduce);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(LedgerScreen)),
          listen: false,
        );
        final now = DateTime.now();
        await ledger.add('Water', 45001, null);
        container.invalidate(
          overviewProvider((ledger, DateTime(now.year, now.month))),
        );
        await tester.pump();
        await tester.pump();
        if (!reduce) await tester.pump(half);
        final displayed = reduce ? 45001 : 22501;
        totals(displayed, 1234);

        ledger.gate = Completer<void>();
        await tester.tap(find.text('Mark paid'));
        await tester.pump();
        await release(tester, ledger);
        if (!reduce) {
          totals(displayed, 1234);
          await tester.pump(half);
          totals(11251, 23735);
          await tester.pump(half);
        }
        totals(0, 46235);
      },
    );
  }
}
