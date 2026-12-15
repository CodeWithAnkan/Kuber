import 'dart:io';

import 'package:drift/native.dart';
import 'package:kuberai_mobile/ledger.dart';
import 'package:kuberai_mobile/receipt_store.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late Ledger ledger;
  late File db, source;
  late ReceiptStore store;
  setUp(() async {
    root = await Directory.systemTemp.createTemp();
    db = File('${root.path}/test.sqlite');
    ledger = Ledger(NativeDatabase(db));
    source = await File('${root.path}/sample').writeAsString('sample bytes');
    store = ReceiptStore(Directory('${root.path}/receipts'));
  });
  tearDown(() async {
    await ledger.close();
    await root.delete(recursive: true);
  });
  test(
    'same bytes prompt, replay is safe, intentional duplicate allowed',
    () async {
      final first = await store.stage(source, true);
      final second = await store.stage(source, true);
      Future<void> add(Attachment a, String key, {bool allow = false}) =>
          ledger.add(
            'Shop',
            1400,
            null,
            invoice: DateTime(2026, 7, 1),
            tags: ['a', 'b'],
            operationId: key,
            attachment: a,
            allowDuplicate: allow,
          );
      await add(first, 'a');
      await add(first, 'a');
      expect(await ledger.imported(second.digest), isTrue);
      await expectLater(add(second, 'b'), throwsA(isA<DuplicateReceipt>()));
      expect((await ledger.bills()).length, 1);
      await add(second, 'b', allow: true);
      await ledger.pay((await ledger.bills()).last.id, DateTime(2026, 7, 2));
      await ledger.close();
      ledger = Ledger(NativeDatabase(db));
      final data = await ledger.overview(DateTime(2026, 7));
      expect(data.spent, 1400);
      expect(data.outstanding, 1400);
      expect(data.bills.first.invoice, '2026-07-01');
      expect(data.bills.first.due, isNull);
      expect(await ledger.attachmentNames(), {first.name, second.name});
    },
  );

  test('copy failure, failed attachment write and interrupted imports leave no partial rows', () async {
    await expectLater(
      store.stage(File('${root.path}/missing'), false),
      throwsA(isA<FileSystemException>()),
    );
    final staged = await store.stage(source, false);
    await ledger.customStatement(
      """CREATE TRIGGER interrupt BEFORE INSERT ON attachments
      BEGIN SELECT RAISE(ABORT, 'injected'); END""",
    );
    await expectLater(
      ledger.add('Shop', 400, null, attachment: staged, operationId: 'a'),
      throwsA(anything),
    );
    expect(await ledger.bills(), isEmpty);
    await ledger.customStatement('DROP TRIGGER interrupt');
    await ledger.add('Shop', 400, null, attachment: staged, operationId: 'a');
    final abandoned = await store.stage(source, false);
    final partial = await store
        .file('${abandoned.name}.part')
        .writeAsString('incomplete');
    await ledger.close();
    ledger = Ledger(NativeDatabase(db));
    await store.reconcile(ledger);
    await store.reconcile(ledger);
    expect(await store.file(staged.name).readAsString(), 'sample bytes');
    expect(await store.file(abandoned.name).exists(), isFalse);
    expect(await partial.exists(), isFalse);
  });
}
