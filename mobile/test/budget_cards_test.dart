import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/carbon.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/main.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Budget filters, category creation and zero reset', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ledger = Ledger(NativeDatabase.memory());
    addTearDown(ledger.close);
    final now = DateTime.now();
    await ledger.setBudget(now, 320000);
    for (final (tag, cost, cap) in [
      ('housing', 112000, 120000),
      ('shopping', 16000, 20000),
      ('food', 54000, 70000),
      ('entertainment', 14000, 30000),
      ('transport', 18000, 40000),
    ]) {
      await ledger.spend(tag, cost, now, tags: [tag]);
      await ledger.setLimit(now, tag, cap);
    }
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: carbonTheme(),
          home: LedgerScreen(ledger: ledger),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      if (target.hitTestable().evaluate().isEmpty) {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
      }
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tester.pumpAndSettle();
    await tap(find.byTooltip('Budgets'));
    expect(find.text('5 active limits'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('housing'))).dy,
      tester.getTopLeft(find.byKey(const ValueKey('shopping'))).dy,
    );
    await tap(find.text('Near Limit'));
    expect(find.text('Housing'), findsOneWidget);
    expect(find.text('Shopping'), findsOneWidget);
    expect(find.text('Food'), findsNothing);
    await tap(find.text('On Track'));
    expect(find.text('Food'), findsOneWidget);
    expect(find.text('Housing'), findsNothing);
    await tap(find.text('All'));
    await tap(find.text('Food'));
    await tap(find.text('Reset to ₹0'));
    expect(find.text('0'), findsOneWidget);
    await tap(find.text('Cancel'));
    expect((await ledger.overview(now)).limits['food']!.paise, 70000);
    await tap(find.text('Food'));
    await tester.enterText(find.byType(TextFormField).last, '0.00');
    await tap(find.text('Save'));
    expect((await ledger.overview(now)).limits.containsKey('food'), isFalse);
    expect(find.text('4 active limits'), findsOneWidget);
    expect(find.text('Set limit'), findsOneWidget);
    await tap(find.text('Add Category'));
    expect(find.text('Set category limit'), findsOneWidget);
    await tap(find.text('Cancel'));
    expect(tester.takeException(), isNull);
  });
}
