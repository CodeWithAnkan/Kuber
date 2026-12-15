import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/carbon.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/main.dart';
import 'package:kuberai_mobile/spending_share.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Analytics shares all categories in the period and respects cancellation',
    (tester) async {
      const channel = MethodChannel('kuberai/documents');
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final ledger = Ledger(NativeDatabase.memory());
      addTearDown(ledger.close);
      final now = DateTime.now();
      await ledger.spend('Train', 2200, now, tags: ['travel']);
      await ledger.spend('Tea', 1500, now, tags: ['food']);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: carbonTheme(),
            home: LedgerScreen(ledger: ledger),
          ),
        ),
      );
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tester.pumpAndSettle();
      await tap(find.byTooltip('Analytics'));
      final share = find.byTooltip('Share spending summary');
      await tap(share);
      expect(find.text('Share as Image'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tap(share);
      await tap(find.text('Share as Text'));
      expect(calls.single.method, 'shareSummary');
      expect(calls.single.arguments, contains('Travel: ₹22.00'));
      expect(calls.single.arguments, contains('Food: ₹15.00'));
      expect(calls.single.arguments, contains('Spent: ₹37.00'));
      await tap(share);
      await tap(find.text('Share as Image'));
      for (var i = 0; i < 50 && calls.length < 2; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      expect(calls, hasLength(2));
      expect(calls.last.method, 'shareSummary');
      final png = calls.last.arguments as Uint8List;
      expect(png.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(find.byKey(const Key('spending-ring')), findsOneWidget);
    },
  );

  test('chart groups beyond the fourth category', () {
    final groups = ringGroups(const [
      MapEntry('housing', 40000),
      MapEntry('dining', 30000),
      MapEntry('travel', 20000),
      MapEntry('music', 6000),
      MapEntry('games', 4000),
    ]);
    expect(groups.last.key, 'other');
    expect(groups.last.value, 10000);
  });
}
