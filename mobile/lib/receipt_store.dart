import 'dart:io';

import 'package:crypto/crypto.dart';

import 'ledger.dart';

class ReceiptStore {
  ReceiptStore(this.directory);
  final Directory directory;

  File file(String name) => File('${directory.path}/$name');

  Future<Attachment> stage(File source, bool pdf) async {
    await directory.create(recursive: true);
    final name = '${newOperationId()}.${pdf ? "pdf" : "image"}';
    final partial = file('$name.part');
    try {
      await source.copy(partial.path);
      if (await partial.length() == 0)
        throw const FormatException('Empty file');
      final digest = await sha256.bind(partial.openRead()).first;
      await partial.rename(file(name).path);
      return (name: name, digest: digest.toString());
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<void> remove(String name) async {
    if (RegExp(r'^[a-f0-9]{32}\.(image|pdf)$').hasMatch(name)) {
      await file(name).delete();
    }
  }

  // Run before accepting any imports. Never touch files outside our naming scheme.
  Future<void> reconcile(Ledger ledger) async {
    if (!await directory.exists()) return;
    final keep = await ledger.attachmentNames();
    await for (final entry in directory.list(followLinks: false)) {
      final name = entry.uri.pathSegments.last;
      if (entry is File &&
          RegExp(r'^[a-f0-9]{32}\.(image|pdf)(\.part)?$').hasMatch(name) &&
          !keep.contains(name)) {
        await entry.delete();
      }
    }
  }
}
