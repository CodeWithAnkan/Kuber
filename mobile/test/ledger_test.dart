import 'dart:io';

import 'package:drift/native.dart';
import 'package:test/test.dart';
import 'package:kuberai_mobile/ledger.dart';

void main() {
  test('amount input preserves paise', () {
    expect(parsePaise('450.05'), 45005);
    expect(parsePaise('0'), isNull);
    expect(parsePaise('1.234'), isNull);
  });
  test(
    'payment survives reopening and repeated taps create one expense',
    () async {
      final dir = await Directory.systemTemp.createTemp();
      final file = File('${dir.path}/test.sqlite');
      var ledger = Ledger(NativeDatabase(file));
      try {
        await ledger.add('Electricity', 45678, DateTime(2026, 12, 20));
        final id = (await ledger.bills()).single.id;
        await Future.wait([
          ledger.pay(id, DateTime(2026, 12, 11)),
          ledger.pay(id, DateTime(2026, 12, 12)),
        ]);
        await ledger.close();
        ledger = Ledger(NativeDatabase(file));
        final bill = (await ledger.bills()).single;
        expect(bill.paise, 45678);
        expect(bill.paidOn, '2026-12-11');
        expect(bill.due, '2026-12-20');
        expect(
          (await ledger
                  .customSelect('SELECT COUNT(*) AS n FROM expenses')
                  .getSingle())
              .read<int>('n'),
          1,
        );
      } finally {
        await ledger.close();
        await dir.delete(recursive: true);
      }
    },
  );
}
