import 'dart:io';

import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'extraction.dart';
import 'ledger.dart';
import 'receipt_store.dart';

const documents = MethodChannel('kuberai/documents');

enum ReceiptSource { camera, gallery, pdf }

Future<ReceiptStore> receiptStore() async => ReceiptStore(
  Directory('${(await getApplicationDocumentsDirectory()).path}/receipts'),
);

Future<void> clearImportCache() async {
  try {
    await documents.invokeMethod<bool>('clear');
  } catch (_) {
    // The next startup will retry clearing temporary files.
  }
}

Future<void> recoverReceipts(Ledger ledger) async {
  await clearImportCache();
  try {
    await (await receiptStore()).reconcile(ledger);
  } catch (_) {
    // A failed ledger read must never cause reference deletion or block startup.
  }
}

class Receipt {
  Receipt(this.attachment, this.file, this.text, this.pdf, this.pageCount);
  final Attachment attachment;
  final File file;
  final String text;
  final bool pdf;
  final int pageCount;
}

Future<Receipt?> capture(ReceiptSource source) async {
  final pdf = source == ReceiptSource.pdf;
  final store = await receiptStore();
  File? staged;
  final reader = TextRecognizer();
  Future<String> ocr(String path) async {
    final result = await reader.processImage(InputImage.fromFilePath(path));
    final rows = receiptRows([
      for (final block in result.blocks)
        for (final line in block.lines)
          (
            text: line.text,
            left: line.boundingBox.left,
            centerY: line.boundingBox.center.dy,
            height: line.boundingBox.height,
          ),
    ]);
    return rows.isEmpty ? result.text : rows;
  }

  try {
    final path = source == ReceiptSource.camera
        ? (await ImagePicker().pickImage(source: ImageSource.camera))?.path
        : await documents.invokeMethod<String>('pick', source.name);
    if (path == null) return null;
    final attachment = await store.stage(File(path), pdf);
    final file = staged = store.file(attachment.name);
    final text = StringBuffer();
    var count = 1;
    if (pdf) {
      final pages = await documents.invokeListMethod<String>(
        'pages',
        file.path,
      );
      if (pages == null || pages.isEmpty) throw const FormatException();
      count = pages.length;
      for (var i = 0; i < pages.length; i++) {
        if (i > 0) text.write('\f');
        text.writeln(
          await pageText(pages[i], () async {
            final rendered = await documents.invokeMethod<String>('render', {
              'path': file.path,
              'page': i,
            });
            return ocr(rendered!);
          }),
        );
      }
    } else {
      text.write(await ocr(file.path));
    }
    return Receipt(attachment, file, text.toString(), pdf, count);
  } catch (_) {
    if (staged != null && await staged.exists()) await staged.delete();
    rethrow;
  } finally {
    await clearImportCache();
    await reader.close();
  }
}
