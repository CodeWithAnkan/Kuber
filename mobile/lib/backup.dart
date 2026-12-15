import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'ledger.dart';
import 'receipt_import.dart';
import 'receipt_store.dart';
import 'reminders.dart';

const backupLimit = 100 * 1024 * 1024;
const _tables = [
  'schedules',
  'bills',
  'expenses',
  'budgets',
  'category_limits',
  'attachments',
];
typedef _Rows = Map<String, List<Map<String, Object?>>>;

// Separate runtime type distinguishes the short-lived validation database
// from the active application connection in Drift diagnostics.
class _ValidationLedger extends Ledger {
  _ValidationLedger() : super(NativeDatabase.memory());
}

class BackupFailure implements Exception {
  const BackupFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

Never _invalid() =>
    throw const BackupFailure('This backup is damaged or incomplete.');

bool _validDay(Object? value) {
  if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value))
    return false;
  final date = DateTime.tryParse(value);
  return date != null && day(date) == value;
}

bool _safeName(String name) =>
    RegExp(r'^[a-f0-9]{32}\.(image|pdf)$').hasMatch(name);

class CheckedBackup {
  CheckedBackup._(this._rows, this._files, this.created);
  final _Rows _rows;
  final Map<String, List<int>> _files;
  final DateTime created;
  int get bills => _rows['bills']!.length;
  int get expenses => _rows['expenses']!.length;
  int get receipts => _files.length;
  int get schedules =>
      _rows['schedules']!.where((r) => r['active'] == 1).length;

  // Files receive fresh names. Before commit they are harmless orphans. After
  // commit every reference already points to a complete, flushed file.
  Future<void> restore(Ledger ledger, ReceiptStore store) async {
    await store.directory.create(recursive: true);
    final rows = {
      for (final entry in _rows.entries)
        entry.key: entry.value
            .map((row) => Map<String, Object?>.from(row))
            .toList(),
    };
    for (final receipt in rows['attachments']!) {
      final old = receipt['name'] as String;
      final name =
          '${newOperationId()}.${old.endsWith(".pdf") ? "pdf" : "image"}';
      final partial = store.file('$name.part');
      await partial.writeAsBytes(_files[old]!, flush: true);
      await partial.rename(store.file(name).path);
      receipt['name'] = name;
    }
    // Failed transactions leave the old ledger and its receipt references
    // intact. Startup reconciliation removes files abandoned by an interruption.
    await ledger.transaction(() async {
      for (final table in _tables.reversed) {
        await ledger.customStatement('DELETE FROM $table');
      }
      await _insert(ledger, rows);
      await _checkLinks(ledger);
    });
  }
}

Future<void> _insert(Ledger db, _Rows rows) async {
  for (final table in _tables) {
    for (final row in rows[table]!) {
      final columns = row.keys.toList();
      await db.customStatement(
        'INSERT INTO $table(${columns.join(",")}) VALUES(${List.filled(columns.length, "?").join(",")})',
        columns.map((c) => row[c]).toList(),
      );
    }
  }
}

Future<void> _checkLinks(Ledger db) async {
  if ((await db.customSelect('PRAGMA foreign_key_check').get()).isNotEmpty)
    _invalid();
  if ((await db.customSelect('PRAGMA integrity_check').getSingle())
          .data
          .values
          .single !=
      'ok')
    _invalid();
  if ((await db
          .customSelect(
            'SELECT 1 FROM bills b JOIN schedules s ON s.id=b.schedule_id WHERE s.active=1 AND b.due IS NULL LIMIT 1',
          )
          .get())
      .isNotEmpty)
    _invalid();
}

Future<CheckedBackup> checkBackup(File file) async {
  if (await file.length() > backupLimit)
    throw const BackupFailure('Backups must be smaller than 100 MB.');
  try {
    final raw = await file.readAsString();
    final envelope = jsonDecode(raw);
    if (envelope is! Map || envelope['format'] != 'kuberai-backup') _invalid();
    if (envelope['version'] != 1 || envelope['schema'] != 5) {
      throw const BackupFailure(
        'This backup version is not supported by this app.',
      );
    }
    final payload = envelope['payload'];
    if (payload is! Map ||
        sha256.convert(utf8.encode(jsonEncode(payload))).toString() !=
            envelope['sha256'])
      _invalid();
    final created = DateTime.tryParse(payload['created'] as String);
    // v1 writes canonical UTC timestamps. tryParse alone normalizes overflow.
    if (created == null ||
        !created.isUtc ||
        created.toIso8601String() != payload['created'])
      _invalid();
    final data = payload['tables'];
    final files = payload['files'];
    if (data is! Map || files is! Map || data.length != _tables.length)
      _invalid();
    final rows = <String, List<Map<String, Object?>>>{};
    final bytes = <String, List<int>>{};
    final check = _ValidationLedger();
    try {
      for (final table in _tables) {
        final source = data[table];
        if (source is! List || source.length > 100000) _invalid();
        final schema = await check
            .customSelect('PRAGMA table_info($table)')
            .get();
        final columns = schema.map((r) => r.read<String>('name')).toSet();
        rows[table] = [];
        for (final item in source) {
          if (item is! Map ||
              item.length != columns.length ||
              !item.keys.every(columns.contains))
            _invalid();
          final row = Map<String, Object?>.from(item);
          for (final column in schema) {
            final value = row[column.read<String>('name')];
            if (value == null) {
              if (column.read<int>('notnull') == 1) _invalid();
            } else if (column.read<String>('type') == 'TEXT'
                ? value is! String
                : value is! int) {
              _invalid();
            }
          }
          _validateRow(table, row);
          rows[table]!.add(row);
        }
      }
      final attached = rows['attachments']!;
      if (attached.length != files.length) _invalid();
      for (final receipt in attached) {
        final name = receipt['name'] as String;
        if (!_safeName(name) || files[name] is! String) _invalid();
        final decoded = base64Decode(files[name] as String);
        if (decoded.isEmpty ||
            sha256.convert(decoded).toString() != receipt['digest'])
          _invalid();
        bytes[name] = decoded;
      }
      await check.transaction(() async {
        await _insert(check, rows);
        await _checkLinks(check);
      });
    } finally {
      await check.close();
    }
    return CheckedBackup._(rows, bytes, created);
  } on BackupFailure {
    rethrow;
  } catch (_) {
    _invalid();
  }
}

void _validateRow(String table, Map<String, Object?> row) {
  for (final entry in row.entries) {
    final key = entry.key;
    final value = entry.value;
    if (value != null && value is! String && value is! int) _invalid();
    if (['vendor', 'category', 'description'].contains(key) &&
        value is String &&
        value.trim().isEmpty)
      _invalid();
    if ([
          'paise',
          'months',
          'anchor',
          'revision',
          'active',
          'bill_id',
        ].contains(key) ||
        key == 'id' && table != 'schedules') {
      if (value == null && key == 'bill_id' && table == 'expenses') continue;
      if (value is! int ||
          value < 0 ||
          (['paise', 'id', 'bill_id'].contains(key) && value == 0))
        _invalid();
    }
    if (['due', 'invoice_date', 'spent_on', 'next_due'].contains(key) &&
        value != null &&
        !_validDay(value))
      _invalid();
    if (key == 'month' && !_validDay('$value-01')) _invalid();
    if (key == 'tags') {
      if (value is! String) _invalid();
      final tags = jsonDecode(value);
      if (tags is! List ||
          !tags.every((s) => s is String && s.trim().isNotEmpty))
        _invalid();
    }
  }
  if (table == 'expenses' &&
      (row['source'] != (row['bill_id'] == null ? 'manual' : 'bill') ||
          !_validDay(row['spent_on']) ||
          row['bill_id'] == null && row['description'] is! String))
    _invalid();
  if (table == 'schedules' &&
      (!_validDay(row['next_due']) || ![0, 1].contains(row['active'])))
    _invalid();
}

Future<void> createBackup(
  Ledger ledger,
  ReceiptStore store,
  File output,
) async {
  final rows = await ledger.transaction(
    () async => {
      for (final table in _tables)
        table: (await ledger.customSelect('SELECT * FROM $table').get())
            .map((r) => Map<String, Object?>.from(r.data))
            .toList(),
    },
  );
  final files = <String, String>{};
  var size = 0;
  for (final receipt in rows['attachments']!) {
    final name = receipt['name'] as String;
    if (!_safeName(name)) _invalid();
    final file = store.file(name);
    size += await file.length();
    if (size > 70 * 1024 * 1024)
      throw const BackupFailure('Receipts exceed the 100 MB backup limit.');
    final bytes = await file.readAsBytes();
    if (sha256.convert(bytes).toString() != receipt['digest']) {
      throw const BackupFailure(
        'A receipt is missing or damaged. Backup was not saved.',
      );
    }
    files[name] = base64Encode(bytes);
  }
  final payload = {
    'created': DateTime.now().toUtc().toIso8601String(),
    'tables': rows,
    'files': files,
  };
  final encoded = utf8.encode(
    jsonEncode({
      'format': 'kuberai-backup',
      'version': 1,
      'schema': ledger.schemaVersion,
      'sha256': sha256.convert(utf8.encode(jsonEncode(payload))).toString(),
      'payload': payload,
    }),
  );
  if (encoded.length > backupLimit)
    throw const BackupFailure('Backups must be smaller than 100 MB.');
  await output.writeAsBytes(encoded, flush: true);
  // Validate our export too, before offering the destination picker.
  await checkBackup(output);
}

enum BackupOutcome { saved, restored, cancelled, failed }

class BackupReport {
  const BackupReport(this.outcome, {this.error, this.committed = false});
  final BackupOutcome outcome;
  final Object? error;
  // True when the ledger transaction committed but a later step failed, so
  // callers must not claim the old data is still active.
  final bool committed;
}

// Single implementation of the pick/validate/commit flow shared by every UI
// entry point. UI concerns (confirmation dialog, progress text, snackbars)
// stay with the caller through [confirmRestore] and [onProgress].
Future<BackupReport> runBackupOperation({
  required Ledger ledger,
  required bool restore,
  ReceiptStore? receipts,
  Future<bool?> Function(CheckedBackup checked)? confirmRestore,
  void Function(String stage)? onProgress,
}) async {
  Directory? work;
  String? imported;
  var committed = false;
  try {
    final store = receipts ?? await receiptStore();
    if (restore) {
      onProgress?.call('Choose a backup');
      imported = await documents.invokeMethod<String>('pickBackup');
      if (imported == null) return const BackupReport(BackupOutcome.cancelled);
      onProgress?.call('Checking backup');
      final checked = await checkBackup(File(imported));
      if (await confirmRestore?.call(checked) != true) {
        return const BackupReport(BackupOutcome.cancelled);
      }
      onProgress?.call('Restoring ledger');
      await checked.restore(ledger, store);
      committed = true;
      // The ledger is committed. Reminder failure must not report that the
      // restore failed or suggest the old data is still active.
      try {
        await reminderChannel.invokeMethod<void>('reset');
        await syncReminders(await ledger.overview(DateTime.now()));
      } on PlatformException {
        /* Reconciled on resume. */
      } on MissingPluginException {
        /* Desktop tests. */
      }
      return const BackupReport(BackupOutcome.restored);
    }
    onProgress?.call('Preparing backup');
    work = await (await getTemporaryDirectory()).createTemp('kuber-backup-');
    final file = File('${work.path}/ledger.kuber');
    await createBackup(ledger, store, file);
    onProgress?.call('Choose where to save');
    final saved = await documents.invokeMethod<String>('saveBackup', file.path);
    return BackupReport(
      saved == null ? BackupOutcome.cancelled : BackupOutcome.saved,
    );
  } catch (e) {
    return BackupReport(BackupOutcome.failed, error: e, committed: committed);
  } finally {
    // Only remove the files created for this operation.
    try {
      if (work != null && await work.exists()) await work.delete(recursive: true);
    } catch (_) {}
    if (imported != null) {
      try {
        await documents.invokeMethod<void>('clearBackup');
      } catch (_) {}
    }
  }
}
