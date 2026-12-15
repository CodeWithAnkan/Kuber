import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Home and history correct spending, cancel deletion and reopen bills',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = Ledger(NativeDatabase.memory());
      addTearDown(db.close);
      final now = DateTime.now();
      await db.add('Power', 50000, now, paidOn: now);
      await db.spend('Train', 10000, now);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: LedgerScreen(ledger: db)),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await press(find.text('Expenses'));
      await press(find.byTooltip('Actions for Train'));
      await press(find.text('Edit'));
      expect(find.text('Edit expense'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(1), '200');
      await press(find.text('Save expense'));
      expect((await db.overview(now)).spent, 70000);
      await press(find.text('History'));
      await press(find.byTooltip('Actions for Power'));
      await press(find.text('Edit'));
      expect(find.text('Paid on ${day(now)}'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).at(1), '800');
      await press(find.text('Save changes'));
      expect(find.text(money(100000)), findsOneWidget);
      await press(find.byTooltip('Actions for Power'));
      await press(find.text('Undo payment'));
      await press(find.text('Undo payment'));
      expect((await db.overview(now)).outstanding, 80000);
      expect(find.text('Power'), findsNothing);
      await press(find.byTooltip('Actions for Train'));
      await press(find.text('Delete'));
      await press(find.text('Keep'));
      expect(find.text('Train'), findsOneWidget);
      await press(find.byTooltip('Actions for Train'));
      await press(find.text('Delete'));
      await press(find.text('Delete expense'));
      expect(find.text('No spending recorded this month.'), findsOneWidget);
      expect((await db.overview(now)).spent, 0);
    },
  );

  testWidgets('Home opens Settings with Backup & restore options', (tester) async {
    final ledger = Ledger(NativeDatabase.memory());
    addTearDown(ledger.close);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(home: LedgerScreen(ledger: ledger)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.settings), findsOneWidget);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Backup & Restore'), findsOneWidget);
    expect(find.text('Create backup'), findsOneWidget);
    expect(find.text('Restore backup'), findsOneWidget);
    expect(find.text('Save backup'), findsOneWidget);
    expect(find.text('Choose backup'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Settings'), findsOneWidget);
  });

  testWidgets('add, pay, log spending and update budget across tabs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ledger = Ledger(NativeDatabase.memory());
    addTearDown(ledger.close);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              disableAnimations: true,
              size: Size(360, 780),
            ),
            child: LedgerScreen(ledger: ledger),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> tap(String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
    }

    Future<void> fill(String label, String amount, String tags) async {
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), label);
      await tester.enterText(fields.at(1), amount);
      await tester.enterText(fields.at(2), tags);
    }

    await tester.tap(find.byTooltip('Add bill'));
    await tester.pumpAndSettle();
    await tap('Enter Bill manually');
    await fill('Power', '100.50', 'Utilities');
    await tap('Confirm bill');
    expect(
      find.descendant(
        of: find.byKey(const Key('outstanding')),
        matching: find.text('₹100.50'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Actions for Power'));
    await tester.pumpAndSettle();
    await tap('Edit');
    await tester.pumpAndSettle();
    expect(find.text('Power'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Power Co');
    expect(find.text('Recurring bill'), findsOneWidget);
    await tester.ensureVisible(find.text('Save changes'));
    await tap('Save changes');
    expect(find.text('Power Co'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Mark paid'), findsOneWidget);
    await tap('Mark paid');
    expect(find.text('Mark paid'), findsNothing);
    await tap('Expenses');
    expect(find.text('Power Co'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Add expense'), findsOneWidget);
    await tap('Monthly Total');
    expect(find.widgetWithText(FilledButton, 'Add expense'), findsOneWidget);
    expect(find.text('Power Co'), findsOneWidget);
    expect(find.textContaining('Utilities  ·  Bill paid'), findsOneWidget);
    await tap('Add expense');
    expect(find.text('Recurring bill'), findsNothing);
    await fill('Tea', '12', 'Food');
    await tap('Save expense');
    expect(find.text('₹112.50'), findsOneWidget);
    expect(find.text('Set budget'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Monthly Overview'), findsOneWidget);
    await tap('Set budget');
    await tester.enterText(find.byType(TextFormField), '100');
    await tap('Save');
    expect(find.textContaining('₹12.50 over budget'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Payment history'),
      200,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tap('Payment history');
    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    expect(find.text('No spending recorded this month.'), findsOneWidget);
    await tester.tap(find.byTooltip('Next month'));
    await tester.pumpAndSettle();
    expect(find.text('Tea'), findsOneWidget);
    expect(find.text('Power Co'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Monthly Overview'), findsOneWidget);
    await tester.tap(find.byTooltip('Home'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('monthly')),
        matching: find.text('₹112.50'),
      ),
      findsOneWidget,
    );
  });
}
