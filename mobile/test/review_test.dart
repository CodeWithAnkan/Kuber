import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuberai_mobile/capture.dart';
import 'package:kuberai_mobile/extraction.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/receipt_import.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'Invoice and due dates wait for the keyboard and ignore repeat taps',
    (tester) async {
      final ledger = Ledger(NativeDatabase.memory());
      addTearDown(ledger.close);
      tester.view.physicalSize = const Size(390, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpWidget(MaterialApp(home: BillEditor(ledger: ledger)));
      for (final label in ['invoice date', 'due date']) {
        await tester.enterText(find.byType(TextFormField).first, 'Power');
        tester.view.viewInsets = const FakeViewPadding(bottom: 280);
        await tester.pumpAndSettle();
        final field = find.text('Add $label (optional)');
        await tester.ensureVisible(field);
        await tester.tap(field);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(field);
        await tester.pump();
        expect(find.byType(DatePickerDialog), findsNothing);
        tester.view.resetViewInsets();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 250));
        expect(find.byType(DatePickerDialog), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.byType(DatePickerDialog), findsNothing);
        expect(find.text('$label ${day(DateTime.now())}'), findsOneWidget);
        expect(find.text('Power'), findsOneWidget);
      }
    },
  );
  testWidgets(
    'Compact capture card routes each source and blocks repeat taps',
    (tester) async {
      tester.view.physicalSize = const Size(320, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final captured = <ReceiptSource>[];
      Future<void> show(bool busy) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScanPage(capture: captured.add, busy: busy),
          ),
        ),
      );
      for (final busy in [false, true]) {
        await show(busy);
        for (final label in ['Open Camera', 'Gallery', 'PDF']) {
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
        }
        expect(captured, [
          ReceiptSource.camera,
          ReceiptSource.gallery,
          ReceiptSource.pdf,
        ]);
      }
    },
  );
  testWidgets('Cancel scan review without exposing raw text or saving a bill', (
    tester,
  ) async {
    final ledger = Ledger(NativeDatabase.memory());
    addTearDown(ledger.close);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(documents, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(documents, null));
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<DateTime>(
                  builder: (_) => BillEditor(
                    ledger: ledger,
                    receipt: Receipt(
                      (name: 'test.pdf', digest: 'test'),
                      File('test.pdf'),
                      'raw text',
                      true,
                      1,
                    ),
                    fields: const Suggestions(
                      vendor: 'Sample',
                      amount: '12.00',
                    ),
                  ),
                ),
              ),
              child: const Text('Open scan'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open scan'));
    await tester.pumpAndSettle();
    expect(find.text('Preview unavailable'), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.text('raw text'), findsNothing);
    final repeat = find.text('Recurring bill');
    await tester.ensureVisible(repeat);
    await tester.tap(repeat);
    await tester.pumpAndSettle();
    expect(find.text('Monthly'), findsOneWidget);
    expect(find.text('Yearly'), findsOneWidget);
    final cancel = find.text('Cancel');
    await tester.ensureVisible(cancel);
    expect(
      tester.getCenter(cancel).dx,
      lessThan(tester.getCenter(find.text('Confirm bill')).dx),
    );
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.text('Open scan'), findsOneWidget);
    expect(await ledger.bills(), isEmpty);
    expect(await ledger.attachmentNames(), isEmpty);
  });
  testWidgets(
    'review allows corrections, clearing dates, duplicate confirmation and retry',
    (tester) async {
      final ledger = Ledger(NativeDatabase.memory());
      addTearDown(ledger.close);
      await ledger.customStatement(
        """CREATE TRIGGER interrupt BEFORE INSERT ON bills
      BEGIN SELECT RAISE(ABORT, 'injected'); END""",
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => BillEditor(
                      ledger: ledger,
                      duplicate: true,
                      fields: Suggestions(
                        vendor: 'Light',
                        amount: '10.00',
                        invoice: DateTime(2026, 1, 1),
                        due: DateTime(2026, 1, 15),
                      ),
                    ),
                  ),
                ),
                child: const Text('Review'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Review'));
      await tester.enterText(find.byType(TextFormField).at(1), '12.30');
      await tap(find.byTooltip('Clear due date'));
      final button = find.text('Confirm bill');
      await tester.ensureVisible(button);
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tap(find.byType(CheckboxListTile));
      await tap(button);
      expect(find.textContaining('Could not save'), findsOneWidget);
      expect(await ledger.bills(), isEmpty);
      await ledger.customStatement('DROP TRIGGER interrupt');
      await tap(button);
      final bill = (await ledger.bills()).single;
      expect(bill.paise, 1230);
      expect(bill.invoice, '2026-01-01');
      expect(bill.due, isNull);
    },
  );
}
