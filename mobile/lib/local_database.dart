import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';

import 'ledger.dart';

Ledger openLedger() => Ledger(
  LazyDatabase(() async {
    final dir = await getApplicationDocumentsDirectory();
    return NativeDatabase.createInBackground(File('${dir.path}/ledger.sqlite'));
  }),
);
