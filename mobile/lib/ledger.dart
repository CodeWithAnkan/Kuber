import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';

String newOperationId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

class DuplicateReceipt implements Exception {}

class StaleBudget implements Exception {}

typedef Attachment = ({String name, String digest});

class StaleExpense implements Exception {}

class StaleBill implements Exception {}

class StaleSchedule implements Exception {}

class ExistingOccurrence implements Exception {}

DateTime nextBillDate(DateTime due, int months, int anchor) {
  final next = DateTime(due.year, due.month + months);
  final last = DateTime(next.year, next.month + 1, 0).day;
  return DateTime(next.year, next.month, min(anchor, last));
}

DateTime firstRepeat(DateTime due, int months, DateTime today) {
  if (months != 1 && months != 12) throw ArgumentError.value(months);
  final elapsed = (today.year - due.year) * 12 + today.month - due.month;
  final offset = max(months, (elapsed ~/ months) * months);
  final candidate = nextBillDate(due, offset, due.day);
  return candidate.isAfter(today)
      ? candidate
      : nextBillDate(candidate, months, due.day);
}

class BillSchedule {
  const BillSchedule({
    required this.id,
    required this.vendor,
    required this.paise,
    required this.next,
    required this.anchor,
    required this.months,
    this.tags = const [],
    this.revision = 0,
  });
  final String id, vendor;
  final int paise, anchor, months, revision;
  final DateTime next;
  final List<String> tags;
}

class Ledger extends GeneratedDatabase {
  Ledger(super.executor);
  @override
  int get schemaVersion => 5;
  @override
  Iterable<TableInfo<Table, dynamic>> get allTables => const [];
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement(
        'CREATE TABLE bills (id INTEGER PRIMARY KEY, vendor TEXT NOT NULL, paise INTEGER NOT NULL CHECK(paise > 0), due TEXT)',
      );
      await customStatement(
        "CREATE TABLE expenses (id INTEGER PRIMARY KEY, bill_id INTEGER UNIQUE REFERENCES bills(id), paise INTEGER NOT NULL CHECK(paise > 0), source TEXT NOT NULL, spent_on TEXT NOT NULL)",
      );
      await _addSpendingFields();
      await _addCaptureFields();
      await _addLimits();
      await _addSchedules();
    },
    onUpgrade: (_, from, to) async {
      await transaction(() async {
        if (from < 2) await _addSpendingFields();
        if (from < 3) await _addCaptureFields();
        if (from < 4) await _addLimits();
        if (from < 5) await _addSchedules();
      });
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA busy_timeout = 350');
    },
  );

  Future<void> _addSchedules() async {
    await customStatement(
      '''CREATE TABLE schedules(
      id TEXT PRIMARY KEY NOT NULL, vendor TEXT NOT NULL,
      paise INTEGER NOT NULL CHECK(paise>0), tags TEXT NOT NULL,
      next_due TEXT NOT NULL, anchor INTEGER NOT NULL CHECK(anchor BETWEEN 1 AND 31),
      months INTEGER NOT NULL CHECK(months IN (1,12)),
      revision INTEGER NOT NULL DEFAULT 1, active INTEGER NOT NULL DEFAULT 1)''',
    );
    await customStatement(
      'ALTER TABLE bills ADD COLUMN schedule_id TEXT REFERENCES schedules(id)',
    );
    await customStatement(
      'CREATE UNIQUE INDEX bill_occurrence ON bills(schedule_id,due)',
    );
  }

  Future<List<BillSchedule>> schedules() async {
    final rows = await customSelect(
      'SELECT * FROM schedules WHERE active=1 ORDER BY next_due,vendor',
    ).get();
    return [
      for (final r in rows)
        BillSchedule(
          id: r.read<String>('id'),
          vendor: r.read<String>('vendor'),
          paise: r.read<int>('paise'),
          tags: _readTags(r),
          next: DateTime.parse(r.read<String>('next_due')),
          anchor: r.read<int>('anchor'),
          months: r.read<int>('months'),
          revision: r.read<int>('revision'),
        ),
    ];
  }

  Future<void> saveSchedule(BillSchedule s, DateTime today) {
    _validateEntry(s.vendor, s.paise);
    if (s.id.isEmpty ||
        ![1, 12].contains(s.months) ||
        s.anchor < 1 ||
        s.anchor > 31 ||
        s.next.day !=
            min(s.anchor, DateTime(s.next.year, s.next.month + 1, 0).day)) {
      throw ArgumentError('Invalid schedule');
    }
    return transaction(() async {
      final values = [
        s.vendor.trim(),
        s.paise,
        _encodeTags(s.tags),
        day(s.next),
        s.anchor,
        s.months,
        s.id,
      ];
      if (s.revision == 0) {
        await customStatement(
          '''INSERT INTO schedules(vendor,paise,tags,next_due,anchor,months,id)
          VALUES(?,?,?,?,?,?,?) ON CONFLICT(id) DO NOTHING''',
          values,
        );
      } else {
        await customStatement(
          '''UPDATE schedules SET vendor=?,paise=?,tags=?,next_due=?,anchor=?,months=?,revision=revision+1
          WHERE id=? AND revision=? AND active=1''',
          [...values, s.revision],
        );
        await _requireScheduleChange();
        final existing = await customSelect(
          'SELECT 1 FROM bills WHERE schedule_id=? AND due=?',
          variables: [
            Variable.withString(s.id),
            Variable.withString(day(s.next)),
          ],
        ).get();
        if (existing.isNotEmpty) throw ExistingOccurrence();
      }
      await generateBills(today);
    });
  }

  Future<void> cancelSchedule(BillSchedule s) => transaction(() async {
    await customStatement(
      'UPDATE schedules SET active=0,revision=revision+1 WHERE id=? AND revision=? AND active=1',
      [s.id, s.revision],
    );
    await _requireScheduleChange();
  });

  Future<void> _requireScheduleChange() async {
    if ((await customSelect(
          'SELECT changes() AS n',
        ).getSingle()).read<int>('n') !=
        1)
      throw StaleSchedule();
  }

  Future<void> generateBills(DateTime today) => transaction(() async {
    final through = DateTime(today.year, today.month, today.day + 7);
    for (final schedule in await schedules()) {
      var due = schedule.next;
      if (due.isAfter(through)) continue;
      while (!due.isAfter(through)) {
        await customStatement(
          '''INSERT INTO bills(vendor,paise,due,tags,schedule_id)
          VALUES(?,?,?,?,?) ON CONFLICT(schedule_id,due) DO NOTHING''',
          [
            schedule.vendor,
            schedule.paise,
            day(due),
            _encodeTags(schedule.tags),
            schedule.id,
          ],
        );
        due = nextBillDate(due, schedule.months, schedule.anchor);
      }
      await customStatement(
        'UPDATE schedules SET next_due=?, revision=revision+1 WHERE id=? AND revision=? AND active=1',
        [day(due), schedule.id, schedule.revision],
      );
      await _requireScheduleChange();
    }
  });

  Future<void> _addSpendingFields() async {
    await customStatement(
      "ALTER TABLE bills ADD COLUMN tags TEXT NOT NULL DEFAULT '[]'",
    );
    await customStatement(
      "ALTER TABLE expenses ADD COLUMN tags TEXT NOT NULL DEFAULT '[]'",
    );
    await customStatement('ALTER TABLE expenses ADD COLUMN description TEXT');
    await customStatement('CREATE INDEX expenses_by_day ON expenses(spent_on)');
    await customStatement(
      'CREATE TABLE budgets (month TEXT PRIMARY KEY, paise INTEGER NOT NULL CHECK(paise > 0))',
    );
  }

  Future<void> _addCaptureFields() async {
    for (final table in ['bills', 'expenses']) {
      await customStatement('ALTER TABLE $table ADD COLUMN operation_id TEXT');
      await customStatement(
        'CREATE UNIQUE INDEX ${table}_operation ON $table(operation_id)',
      );
    }
    await customStatement('ALTER TABLE bills ADD COLUMN invoice_date TEXT');
    await customStatement(
      'ALTER TABLE budgets ADD COLUMN revision INTEGER NOT NULL DEFAULT 1',
    );
    await customStatement('''CREATE TABLE attachments (
      bill_id INTEGER PRIMARY KEY REFERENCES bills(id),
      name TEXT NOT NULL UNIQUE, digest TEXT NOT NULL
    )''');
    await customStatement(
      'CREATE INDEX attachments_digest ON attachments(digest)',
    );
  }

  Future<Set<String>> attachmentNames() async => (await customSelect(
    'SELECT name FROM attachments',
  ).get()).map((r) => r.read<String>('name')).toSet();

  Future<bool> imported(String digest) async => (await customSelect(
    'SELECT 1 FROM attachments WHERE digest=? LIMIT 1',
    variables: [Variable.withString(digest)],
  ).get()).isNotEmpty;

  Future<void> add(
    String vendor,
    int paise,
    DateTime? due, {
    List<String> tags = const [],
    String? operationId,
    DateTime? invoice,
    Attachment? attachment,
    bool allowDuplicate = false,
    DateTime? paidOn,
    int? repeatMonths,
  }) {
    _validateEntry(vendor, paise);
    if (repeatMonths != null && due == null)
      throw ArgumentError('A recurring bill needs a due date.');
    final op = operationId ?? newOperationId();
    return transaction(() async {
      await customStatement(
        'INSERT INTO bills(vendor,paise,due,tags,operation_id,invoice_date) VALUES(?,?,?,?,?,?) ON CONFLICT(operation_id) DO NOTHING',
        [
          vendor.trim(),
          paise,
          due == null ? null : day(due),
          _encodeTags(tags),
          op,
          invoice == null ? null : day(invoice),
        ],
      );
      if (attachment == null && paidOn == null && repeatMonths == null) return;
      final result = await customSelect(
        'SELECT changes() AS inserted, last_insert_rowid() AS id',
      ).getSingle();
      if (result.read<int>('inserted') == 0) return;
      if (repeatMonths != null && due != null) {
        await _startSchedule(result.read<int>('id'), op, due, repeatMonths);
      }
      if (attachment != null) {
        if (!allowDuplicate && await imported(attachment.digest))
          throw DuplicateReceipt();
        await customStatement(
          'INSERT INTO attachments(bill_id,name,digest) VALUES(?,?,?)',
          [result.read<int>('id'), attachment.name, attachment.digest],
        );
      }
      if (paidOn != null) await pay(result.read<int>('id'), paidOn);
    });
  }

  Future<void> spend(
    String description,
    int paise,
    DateTime date, {
    List<String> tags = const [],
    String? operationId,
  }) {
    _validateEntry(description, paise);
    return customStatement(
      "INSERT INTO expenses(description,paise,spent_on,tags,source,operation_id) VALUES(?,?,?,?,'manual',?) ON CONFLICT(operation_id) DO NOTHING",
      [
        description.trim(),
        paise,
        day(date),
        _encodeTags(tags),
        operationId ?? newOperationId(),
      ],
    );
  }

  Future<void> setBudget(DateTime month, int paise, {int? expectedRevision}) {
    if (paise <= 0) throw ArgumentError.value(paise);
    return transaction(() async {
      await customStatement(
        '''INSERT INTO budgets(month,paise) VALUES(?,?) ON CONFLICT(month)
        DO UPDATE SET paise=excluded.paise, revision=revision+1
        WHERE ? IS NULL OR revision=?''',
        [monthKey(month), paise, expectedRevision, expectedRevision],
      );
      if ((await customSelect(
            'SELECT changes() AS n',
          ).getSingle()).read<int>('n') ==
          0)
        throw StaleBudget();
    });
  }

  Future<LedgerMonth> overview(DateTime month) => transaction(() async {
    final budget = await customSelect(
      'SELECT paise,revision FROM budgets WHERE month=?',
      variables: [Variable.withString(monthKey(month))],
    ).getSingleOrNull();
    final limits = await customSelect(
      'SELECT * FROM category_limits WHERE month=? ORDER BY category',
      variables: [Variable.withString(monthKey(month))],
    ).get();
    return LedgerMonth(
      await bills(),
      await expensesBetween(
        DateTime(month.year, month.month),
        DateTime(month.year, month.month + 1),
      ),
      budget?.read<int>('paise'),
      budget?.read<int>('revision') ?? 0,
      {
        for (final row in limits)
          row.read<String>('category'): (
            paise: row.read<int>('paise'),
            revision: row.read<int>('revision'),
          ),
      },
      {for (final schedule in await schedules()) schedule.id: schedule},
    );
  });

  Future<void> _addLimits() => customStatement('''CREATE TABLE category_limits(
    month TEXT NOT NULL, category TEXT NOT NULL, paise INTEGER NOT NULL CHECK(paise>0),
    revision INTEGER NOT NULL DEFAULT 1, PRIMARY KEY(month,category))''');

  Future<void> setLimit(
    DateTime month,
    String category,
    int paise, {
    int revision = 0,
  }) {
    final name = category.trim().toLowerCase();
    if (name.isEmpty || paise < 0)
      throw ArgumentError('Invalid category limit');
    final key = [monthKey(month), name];
    return transaction(() async {
      // Zero clears only the monthly cap. A stale edit must not recreate it.
      if (paise == 0) {
        await customStatement(
          'DELETE FROM category_limits WHERE month=? AND category=? AND revision=?',
          [...key, revision],
        );
      } else if (revision == 0) {
        await customStatement(
          'INSERT INTO category_limits(month,category,paise) VALUES(?,?,?) ON CONFLICT(month,category) DO NOTHING',
          [...key, paise],
        );
      } else {
        await customStatement(
          'UPDATE category_limits SET paise=?, revision=revision+1 WHERE month=? AND category=? AND revision=?',
          [paise, ...key, revision],
        );
      }
      if ((await customSelect(
            'SELECT changes() AS n',
          ).getSingle()).read<int>('n') ==
          0)
        throw StaleBudget();
    });
  }

  Future<List<Expense>> standaloneExpenses() async {
    final rows = await customSelect(
      'SELECT id,operation_id,description,paise,spent_on,tags FROM expenses WHERE bill_id IS NULL ORDER BY spent_on DESC,id DESC',
    ).get();
    return [
      for (final row in rows)
        Expense(
          null,
          row.read<String>('description'),
          row.read<int>('paise'),
          row.read<String>('spent_on'),
          _readTags(row),
          id: row.read<int>('id'),
          operationId: row.readNullable<String>('operation_id'),
        ),
    ];
  }

  Future<List<Expense>> expensesBetween(DateTime start, DateTime end) async {
    final rows = await customSelect(
      '''
      SELECT e.id, e.operation_id, e.bill_id, e.paise, e.spent_on, COALESCE(b.vendor,e.description) AS label,
             COALESCE(b.tags,e.tags) AS tags
      FROM expenses e LEFT JOIN bills b ON b.id=e.bill_id
      WHERE e.spent_on >= ? AND e.spent_on < ?
      ORDER BY e.spent_on DESC, e.id DESC
    ''',
      variables: [
        Variable.withString(day(start)),
        Variable.withString(day(end)),
      ],
    ).get();

    return [
      for (final row in rows)
        Expense(
          row.readNullable<int>('bill_id'),
          row.read<String>('label'),
          row.read<int>('paise'),
          row.read<String>('spent_on'),
          _readTags(row),
          id: row.read<int>('id'),
          operationId: row.readNullable<String>('operation_id'),
        ),
    ];
  }

  Future<void> _requireExpense(Expense original) async {
    if (original.id == null || original.billId != null) throw StaleExpense();
    final match = await customSelect(
      '''SELECT 1 FROM expenses WHERE id=? AND bill_id IS NULL
         AND operation_id IS ? AND description=? AND paise=? AND spent_on=? AND tags=?''',
      variables: [
        Variable.withInt(original.id!),
        Variable<String>(original.operationId),
        Variable.withString(original.label),
        Variable.withInt(original.paise),
        Variable.withString(original.date),
        Variable.withString(jsonEncode(original.tags)),
      ],
    ).getSingleOrNull();
    if (match == null) throw StaleExpense();
  }

  Future<void> updateExpense(
    Expense original,
    String description,
    int paise,
    DateTime date, {
    required List<String> tags,
  }) => transaction(() async {
    _validateEntry(description, paise);
    if (day(date).compareTo(day(DateTime.now())) > 0 &&
        day(date) != original.date)
      throw ArgumentError('Future expense');
    await _requireExpense(original);
    await customStatement(
      'UPDATE expenses SET description=?, paise=?, spent_on=?, tags=? WHERE id=?',
      [description.trim(), paise, day(date), _encodeTags(tags), original.id],
    );
  });

  Future<void> deleteExpense(Expense original) => transaction(() async {
    await _requireExpense(original);
    await customStatement('DELETE FROM expenses WHERE id=?', [original.id]);
  });

  Future<void> undoPayment(Bill original) => transaction(() async {
    if (original.paidOn == null) throw StaleBill();
    await _requireCurrentBill(original);
    await customStatement('DELETE FROM expenses WHERE bill_id=?', [
      original.id,
    ]);
  });

  Future<void> pay(int id, DateTime when) => customStatement(
    "INSERT INTO expenses(bill_id,paise,source,spent_on) SELECT id,paise,'bill',? FROM bills WHERE id=? ON CONFLICT(bill_id) DO NOTHING",
    [day(when), id],
  );

  Future<void> updateBill(
    Bill original,
    String vendor,
    int paise, {
    required List<String> tags,
    required DateTime? invoice,
    required DateTime? due,
    DateTime? paidOn,
    bool includeFuture = false,
    int? repeatMonths,
  }) {
    _validateEntry(vendor, paise);
    if (includeFuture && original.scheduleId == null) throw StaleSchedule();
    if (original.scheduleId != null && due == null) {
      throw ArgumentError('A recurring bill needs a due date.');
    }
    if (repeatMonths != null && (original.scheduleId != null || due == null)) {
      throw ArgumentError('Choose a one-time bill with a due date.');
    }
    if (paidOn != null &&
        (original.paidOn == null ||
            (day(paidOn) != original.paidOn &&
                day(paidOn).compareTo(day(DateTime.now())) > 0))) {
      throw ArgumentError('Invalid payment date');
    }
    return transaction(() async {
      await _requireCurrentBill(original);
      final date = due == null ? null : day(due);
      if (original.scheduleId != null && date != original.due && date != null) {
        final conflicts = await customSelect(
          '''SELECT 1 FROM schedules s WHERE s.id=? AND
             (s.next_due <= ? OR EXISTS(SELECT 1 FROM bills WHERE schedule_id=s.id AND due=? AND id<>?))''',
          variables: [
            Variable.withString(original.scheduleId!),
            Variable.withString(date),
            Variable.withString(date),
            Variable.withInt(original.id),
          ],
        ).get();
        if (conflicts.isNotEmpty) throw ExistingOccurrence();
      }
      await customStatement(
        '''UPDATE bills SET vendor=?,paise=?,tags=?,invoice_date=?,due=?
           WHERE id=?''',
        [
          vendor.trim(),
          paise,
          _encodeTags(tags),
          invoice == null ? null : day(invoice),
          date,
          original.id,
        ],
      );
      if (original.paidOn != null) {
        await customStatement(
          'UPDATE expenses SET paise=?, spent_on=? WHERE bill_id=?',
          [paise, paidOn == null ? original.paidOn : day(paidOn), original.id],
        );
      }
      if (includeFuture) {
        await _updateFuture(
          original,
          vendor.trim(),
          paise,
          _encodeTags(tags),
          due!,
        );
      }
      if (repeatMonths != null) {
        await _startSchedule(original.id, newOperationId(), due!, repeatMonths);
      }
    });
  }

  // Only changed fields propagate. A one-off exception on another bill survives.
  Future<void> _updateFuture(
    Bill original,
    String vendor,
    int paise,
    String tags,
    DateTime due,
  ) async {
    final schedule = (await schedules())
        .where((s) => s.id == original.scheduleId)
        .singleOrNull;
    if (schedule == null) throw StaleSchedule();
    final previous = DateTime.parse(original.due!);
    final move = day(due) != original.due;
    DateTime shifted(DateTime date) {
      if (!move) return date;
      final distance =
          (date.year - previous.year) * 12 + date.month - previous.month;
      return nextBillDate(due, distance, due.day);
    }

    final next = shifted(schedule.next);
    final later = await customSelect(
      '''SELECT b.id,b.due FROM bills b WHERE schedule_id=? AND due>? AND b.id<>?
         AND NOT EXISTS(SELECT 1 FROM expenses WHERE bill_id=b.id) ORDER BY due''',
      variables: [
        Variable.withString(schedule.id),
        Variable.withString(original.due!),
        Variable.withInt(original.id),
      ],
    ).get();
    final changes = <String, Object>{
      if (vendor != original.vendor) 'vendor': vendor,
      if (paise != original.paise) 'paise': paise,
      if (tags != jsonEncode(original.tags)) 'tags': tags,
    };
    final fields = changes.keys.map((key) => '$key=?,').join();
    final rows = due.isAfter(previous) ? later.reversed : later;
    for (final row in rows) {
      final id = row.read<int>('id');
      final date = shifted(DateTime.parse(row.read<String>('due')));
      if (!date.isAfter(due) || !date.isBefore(next))
        throw ExistingOccurrence();
      if (move) {
        final conflict = await customSelect(
          'SELECT 1 FROM bills WHERE schedule_id=? AND due=? AND id<>?',
          variables: [
            Variable.withString(schedule.id),
            Variable.withString(day(date)),
            Variable.withInt(id),
          ],
        ).getSingleOrNull();
        if (conflict != null) throw ExistingOccurrence();
      }
      await customStatement('UPDATE bills SET ${fields}due=? WHERE id=?', [
        ...changes.values,
        day(date),
        id,
      ]);
    }
    if (!next.isAfter(due)) throw ExistingOccurrence();
    if (move) {
      final overlap = await customSelect(
        'SELECT 1 FROM bills WHERE schedule_id=? AND due>=? LIMIT 1',
        variables: [
          Variable.withString(schedule.id),
          Variable.withString(day(next)),
        ],
      ).getSingleOrNull();
      if (overlap != null) throw ExistingOccurrence();
    }
    await customStatement(
      'UPDATE schedules SET ${fields}next_due=?,anchor=?,revision=revision+1 WHERE id=? AND revision=? AND active=1',
      [
        ...changes.values,
        day(next),
        move ? due.day : schedule.anchor,
        schedule.id,
        schedule.revision,
      ],
    );
    await _requireScheduleChange();
  }

  Future<void> _startSchedule(
    int billId,
    String id,
    DateTime due,
    int months,
  ) async {
    final next = firstRepeat(due, months, DateTime.now());
    await customStatement(
      '''INSERT INTO schedules(id,vendor,paise,tags,next_due,anchor,months)
         SELECT ?,vendor,paise,tags,?,?,? FROM bills WHERE id=?''',
      [id, day(next), due.day, months, billId],
    );
    await customStatement('UPDATE bills SET schedule_id=? WHERE id=?', [
      id,
      billId,
    ]);
  }

  // Check the displayed fields, payment and schedule in the same transaction
  // as the edit or deletion, before changing any dependent rows.
  Future<void> _requireCurrentBill(Bill original) async {
    final match = await customSelect(
      '''SELECT 1 FROM bills WHERE id=? AND vendor=? AND paise=? AND tags=? AND invoice_date IS ? AND due IS ?
           AND operation_id IS ? AND (SELECT spent_on FROM expenses WHERE bill_id=bills.id) IS ?
           AND (SELECT revision FROM schedules WHERE id=bills.schedule_id AND active=1) IS ?
           AND (SELECT id FROM schedules WHERE id=bills.schedule_id AND active=1) IS ?''',
      variables: [
        Variable.withInt(original.id),
        Variable.withString(original.vendor),
        Variable.withInt(original.paise),
        Variable.withString(jsonEncode(original.tags)),
        Variable<String>(original.invoice),
        Variable<String>(original.due),
        Variable<String>(original.operationId),
        Variable<String>(original.paidOn),
        Variable<int>(original.scheduleRevision),
        Variable<String>(original.scheduleId),
      ],
    ).getSingleOrNull();
    if (match == null) throw StaleBill();
  }

  Future<String?> deleteBill(Bill original) async {
    final names = await deleteBills(original, includeFuture: false);
    return names.singleOrNull;
  }

  Future<List<String>> deleteBills(
    Bill original, {
    required bool includeFuture,
  }) => transaction(() async {
    await _requireCurrentBill(original);
    final ids = [original.id];
    if (includeFuture) {
      if (original.scheduleId == null) throw StaleSchedule();
      final later = await customSelect(
        '''SELECT id FROM bills WHERE schedule_id=? AND due>?
        AND NOT EXISTS(SELECT 1 FROM expenses WHERE bill_id=bills.id)''',
        variables: [
          Variable.withString(original.scheduleId!),
          Variable.withString(original.due!),
        ],
      ).get();
      ids.addAll(later.map((row) => row.read<int>('id')));
      await customStatement(
        'UPDATE schedules SET active=0,revision=revision+1 WHERE id=? AND active=1',
        [original.scheduleId],
      );
      await _requireScheduleChange();
    }
    final names = <String>[];
    for (final id in ids) {
      final receipt = await customSelect(
        'SELECT name FROM attachments WHERE bill_id=?',
        variables: [Variable.withInt(id)],
      ).getSingleOrNull();
      if (receipt != null) names.add(receipt.read<String>('name'));
      await customStatement('DELETE FROM expenses WHERE bill_id=?', [id]);
      await customStatement('DELETE FROM attachments WHERE bill_id=?', [id]);
      await customStatement('DELETE FROM bills WHERE id=?', [id]);
    }
    return names;
  });

  Future<List<Bill>> bills() async =>
      (await customSelect(
            'SELECT b.*, e.spent_on, s.id AS active_schedule, s.revision AS schedule_revision FROM bills b LEFT JOIN expenses e ON e.bill_id=b.id LEFT JOIN schedules s ON s.id=b.schedule_id AND s.active=1 ORDER BY e.id IS NOT NULL, b.due IS NULL, b.due, b.id DESC',
          ).get())
          .map(
            (r) => Bill(
              r.read<int>('id'),
              r.read<String>('vendor'),
              r.read<int>('paise'),
              r.readNullable<String>('due'),
              r.readNullable<String>('spent_on'),
              _readTags(r),
              r.readNullable<String>('invoice_date'),
              r.readNullable<String>('active_schedule'),
              r.readNullable<int>('schedule_revision'),
              r.readNullable<String>('operation_id'),
            ),
          )
          .toList();
}

class Bill {
  const Bill(
    this.id,
    this.vendor,
    this.paise,
    this.due,
    this.paidOn, [
    this.tags = const [],
    this.invoice,
    this.scheduleId,
    this.scheduleRevision,
    this.operationId,
  ]);
  final int? scheduleRevision;
  final String? operationId;
  final List<String> tags;
  final int id, paise;
  final String vendor;
  final String? due, paidOn, invoice, scheduleId;
}

class Expense {
  const Expense(
    this.billId,
    this.label,
    this.paise,
    this.date,
    this.tags, {
    this.id,
    this.operationId,
  });
  final int? id;
  final String? operationId;
  // A single primary tag keeps category totals additive.
  String get category => tags.firstOrNull ?? 'uncategorized';
  final int? billId;
  final String label, date;
  final int paise;
  final List<String> tags;
}

class LedgerMonth {
  const LedgerMonth(
    this.bills,
    this.expenses,
    this.budget, [
    this.budgetRevision = 0,
    this.limits = const {},
    this.activeSchedules = const {},
  ]);
  final Map<String, ({int paise, int revision})> limits;
  final Map<String, BillSchedule> activeSchedules;
  final int budgetRevision;
  final List<Bill> bills;
  final List<Expense> expenses;
  final int? budget;
  int get spent => expenses.fold(0, (sum, e) => sum + e.paise);
  int get outstanding =>
      bills.where((b) => b.paidOn == null).fold(0, (sum, b) => sum + b.paise);
}

void _validateEntry(String label, int paise) {
  if (label.trim().isEmpty || paise <= 0)
    throw ArgumentError('Enter a name and a positive amount.');
}

String _encodeTags(List<String> tags) => jsonEncode(
  tags
      .map((t) => t.trim().toLowerCase())
      .where((t) => t.isNotEmpty)
      .toSet()
      .toList(),
);

List<String> _readTags(QueryRow row) =>
    (jsonDecode(row.read<String>('tags')) as List).cast<String>();

String monthKey(DateTime date) => day(date).substring(0, 7);

String day(DateTime date) => date.toIso8601String().substring(0, 10);
int? parsePaise(String value, {bool allowZero = false}) {
  final match = RegExp(r'^(\d{1,10})(?:\.(\d{1,2}))?$')
      .firstMatch(value.trim());
  if (match == null) return null;
  final result =
      int.parse(match[1]!) * 100 + int.parse((match[2] ?? '').padRight(2, '0'));
  return result > 0 || allowZero ? result : null;
}

String money(int paise) =>
    '₹${paise ~/ 100}.${(paise % 100).toString().padLeft(2, '0')}';
