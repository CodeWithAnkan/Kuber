import 'package:kuberai_mobile/analytics.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/main.dart';
import 'package:kuberai_mobile/carbon.dart';
import 'package:kuberai_mobile/dashboard.dart';
import 'package:kuberai_mobile/spending.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('bill icons match phrases, whole words and secondary tags', () {
    expect(categoryIcon('  HEALTH-insurance '), Icons.security_outlined);
    expect(categoryIcon('Data recharge'), Icons.phone_android_outlined);
    expect(categoryIcon('Educational'), Icons.school_outlined);
    expect(categoryIcon('Entertainment'), Icons.subscriptions_outlined);
    expect(iconForTags(['custom', 'Petrol']), Icons.local_gas_station_outlined);
    expect(iconForTags(['Rent', 'Coffee']), Icons.home_outlined);
    expect(categoryIcon('Parent'), Icons.receipt_long_outlined);
    expect(iconForTags([]), Icons.receipt_long_outlined);
  });

  for (final reduced in [false, true]) {
    testWidgets(
      'Ring shows all category labels and respects reduced motion ${reduced}',
      (tester) async {
        tester.view.physicalSize = const Size(360, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final ledger = Ledger(NativeDatabase.memory());
        addTearDown(ledger.close);
        final now = DateTime.now();
        for (final (name, amount) in [
          ('housing', 81320),
          ('dining', 59920),
          ('transport', 42800),
          ('education', 29960),
        ]) {
          await ledger.spend(name, amount, now, tags: [name]);
        }
        final summary = await ledger.overview(now);
        await tester.pumpWidget(
          MaterialApp(
            theme: carbonTheme(),
            home: MediaQuery(
              data: MediaQueryData(disableAnimations: reduced),
              child: Scaffold(
                body: Analytics(ledger: ledger, summary: summary),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        final ring = find.byKey(const Key('spending-ring'));
        await tester.ensureVisible(ring);
        await tester.pump(const Duration(milliseconds: 100));
        final label = find.byKey(const ValueKey('ring-label-housing'));
        final opacity = tester
            .widget<Opacity>(
              find.ancestor(of: label, matching: find.byType(Opacity)).first,
            )
            .opacity;
        expect(opacity, reduced ? 1 : lessThan(1));
        await tester.pumpAndSettle();
        for (final name in ['housing', 'dining', 'transport', 'education']) {
          expect(find.byKey(ValueKey('ring-label-$name')), findsOneWidget);
        }
        expect(tester.getSize(ring).height, greaterThan(300));
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('Geist loads offline for app text and headers', (tester) async {
    final theme = carbonTheme();
    expect(theme.textTheme.bodyMedium?.fontFamily, 'Geist');
    expect(theme.textTheme.labelLarge?.fontFamily, 'Geist');
    expect(theme.appBarTheme.titleTextStyle?.fontFamily, 'Geist');
    await tester.runAsync(() async {
      final loader = FontLoader('Geist')
        ..addFont(rootBundle.load('assets/fonts/geist/Geist-Variable.ttf'));
      await loader.load();
      final license = await rootBundle.loadString('assets/fonts/geist/OFL.txt');
      expect(license, contains('SIL OPEN FONT LICENSE'));
    });
  });

  testWidgets('Long bill titles and spending summaries fit a narrow phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const vendor = 'KALINGA INSTITUTE OF INDUSTRIAL TECHNOLOGY (KIIT)';
    const bill = Bill(1, vendor, 100000, null, '2026-12-12', [
      'educational',
    ], '2026-10-10');
    Future<void> show(Widget child) => tester.pumpWidget(
      MaterialApp(
        theme: carbonTheme(),
        home: Scaffold(body: child),
      ),
    );
    await show(
      const Padding(padding: EdgeInsets.all(20), child: BillLine(bill)),
    );
    final vendorText = tester.widget<Text>(find.text(vendor));
    expect(vendorText.maxLines, 2);
    expect(vendorText.overflow, TextOverflow.ellipsis);
    expect(
      tester.getBottomLeft(find.text(vendor)).dy,
      lessThan(tester.getTopLeft(find.text(money(100000))).dy),
    );
    expect(find.text('Educational  ·  Bill paid'), findsOneWidget);
    expect(find.text('Invoice Oct 10, 2026'), findsOneWidget);
    expect(find.text('Paid Dec 12, 2026'), findsOneWidget);
    await show(
      Spending(
        month: DateTime(2026, 12),
        summary: const LedgerMonth(
          [bill],
          [
            Expense(1, vendor, 100000, '2026-12-12', ['educational']),
          ],
          150000,
        ),
        onMonth: (_) {},
      ),
    );
    final panel = find.ancestor(
      of: find.text('Total spent'),
      matching: find.byType(Glass),
    );
    expect(tester.widget<Glass>(panel).bright, isTrue);
    expect(
      find.descendant(of: panel, matching: find.text(money(100000))),
      findsOneWidget,
    );
    expect(find.text('Edit budget'), findsNothing);
    expect(find.textContaining('500.00 left'), findsOneWidget);
  });
  testWidgets('Five destinations use the same ledger and category limits', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final l = Ledger(NativeDatabase.memory());
    addTearDown(l.close);
    final now = DateTime.now();
    await l.spend('Train', 2200, now, tags: ['travel', 'work']);
    await l.setBudget(now, 100000);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: carbonTheme(),
          home: LedgerScreen(ledger: l),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    expect(find.text('Train'), findsNothing);
    expect(find.text('No outstanding bills.'), findsOneWidget);
    expect(find.text('0 items'), findsOneWidget);
    await tap(find.text('Expenses'));
    expect(find.text('Train'), findsOneWidget);
    await tap(find.text('All'));
    expect(find.text('Train'), findsNothing);
    await tester.tap(find.byTooltip('Calendar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final page = find.byKey(const ValueKey<int>(1));
    final fade = tester.widget<FadeTransition>(
      find.ancestor(of: page, matching: find.byType(FadeTransition)).first,
    );
    expect(fade.opacity.value, inExclusiveRange(0, 1));
    expect(tester.getTopLeft(page).dy, greaterThan(60));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<int>(0)), findsNothing);
    expect(find.textContaining('₹22.00 total'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Calendar View')).dx, 20);
    expect(find.text('1 transaction logged'), findsOneWidget);
    final log = find.widgetWithText(FilledButton, '+  Log');
    final total = find.textContaining('22.00 total');
    expect(
      tester.getTopLeft(log).dx - tester.getTopRight(total).dx,
      greaterThanOrEqualTo(15.9),
    );
    final selection = find.byKey(const Key('calendar-selection'));
    await tap(find.text('1'));
    final start = tester.getCenter(selection);
    final border =
        tester.widget<Container>(selection).decoration as BoxDecoration;
    expect(border.color, isNull);
    expect(border.boxShadow!.single.blurStyle, BlurStyle.outer);
    await tester.tap(find.text('15'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final midway = tester.getCenter(selection);
    expect(midway.dy, inExclusiveRange(start.dy, start.dy + 100));
    await tester.tap(find.text('2'));
    await tester.pump();
    expect(tester.getCenter(selection), midway);
    await tester.pumpAndSettle();
    expect(tester.getCenter(selection).dy, closeTo(start.dy, .01));
    expect(
      tester.getCenter(selection).dx,
      closeTo(tester.getCenter(find.text('2')).dx, .01),
    );
    await tap(find.byTooltip('Previous month'));
    expect(find.text('Train'), findsNothing);
    await tap(find.byTooltip('Scan'));
    expect(find.text('Auto-Detected Fields'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Open Camera')).dx,
      greaterThan(tester.getTopLeft(find.text('Scan Receipt with Camera')).dx),
    );
    expect(find.text('Quick Entry & Adjustments'), findsNothing);
    expect(find.byType(TextFormField), findsNothing);
    expect(find.text('Scan your bills'), findsOneWidget);
    expect(find.text('Manual Entry'), findsNothing);
    expect(find.text('Scan Invoice'), findsNothing);
    expect(find.byTooltip('Quick camera scan'), findsNothing);
    expect(find.byTooltip('Close'), findsNothing);
    expect(find.text('Gallery'), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget);
    expect(await l.bills(), isEmpty);
    await tap(find.byTooltip('Budgets'));
    await tap(find.text('Set new category limit'));
    await tester.enterText(find.byType(TextFormField).at(0), 'Travel');
    await tester.enterText(find.byType(TextFormField).at(1), '100');
    await tap(find.text('Save'));
    expect(find.text('₹78.00 left'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    await tap(find.text('Set new category limit'));
    await tester.enterText(find.byType(TextFormField).first, ' TRAVEL ');
    await tester.enterText(find.byType(TextFormField).last, '200');
    await tap(find.text('Save'));
    final limits = (await l.overview(now)).limits;
    expect(limits.keys, ['travel']);
    expect(limits['travel']!.paise, 20000);
    await tap(find.text('Travel'));
    expect(find.text('Edit limit'), findsOneWidget);
    await tap(find.text('Cancel'));
    await tester.tap(find.byTooltip('Analytics'));
    await tester.pump();
    final header = find.widgetWithText(AppBar, 'Analytics');
    final firstPosition = tester.getTopLeft(
      find.descendant(of: header, matching: find.text('Analytics')),
    );
    expect(header, findsOneWidget);
    final oldTab = find.descendant(
      of: find.byTooltip('Budgets'),
      matching: find.byType(InkWell),
    );
    final ink = tester.widget<InkWell>(oldTab);
    expect(ink.splashFactory, NoSplash.splashFactory);
    final pill = ink.child! as Container;
    expect((pill.decoration! as BoxDecoration).boxShadow, isEmpty);
    await tester.pump(const Duration(milliseconds: 90));
    expect(
      tester.getTopLeft(
        find.descendant(of: header, matching: find.text('Analytics')),
      ),
      firstPosition,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(
        find.descendant(of: header, matching: find.text('Analytics')),
      ),
      firstPosition,
    );
    expect(find.byTooltip('Filter by category'), findsNothing);
    expect(find.byTooltip('Share spending summary'), findsOneWidget);
    expect(find.text('Total Monthly Spending'), findsOneWidget);
    await tap(find.text('Year'));
    expect(find.text('Total Yearly Spending'), findsOneWidget);
    await tap(find.text('Week'));
    expect(find.text('Total Weekly Spending'), findsOneWidget);
    await tap(find.byTooltip('Home'));
    expect(find.text('Train'), findsNothing);
    await tap(find.text('Expenses'));
    expect(find.text('Train'), findsOneWidget);
    await tester.tap(find.byTooltip('Analytics'));
    await tester.pump();
    final label = find.byKey(const ValueKey('ring-label-travel'));
    for (var i = 0; i < 20 && label.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(label, findsOneWidget);
    final opacity = find.ancestor(of: label, matching: find.byType(Opacity));
    expect(tester.widget<Opacity>(opacity.first).opacity, 1);
    await tester.pumpAndSettle();
  });
}
