import 'package:kuberai_mobile/extraction.dart';
import 'package:kuberai_mobile/invoice_keywords.dart';
import 'package:test/test.dart';

void main() {
  test('every issuer alias is connected to extraction', () {
    for (final label in vendorLabels) {
      expect(
        extractReceipt('$label: Blue Lake').vendor,
        'Blue Lake',
        reason: label,
      );
    }
  });
  test('each amount label has one priority and accepts an INR value', () {
    final seen = <String>{};
    for (final kind in AmountKind.values) {
      for (final label in kind.labels) {
        expect(seen.add(label), isTrue, reason: label);
        expect(
          extractReceipt('$label: ₹1,250.09').amount,
          '1250.09',
          reason: label,
        );
      }
    }
  });
  test('school fees exclude student and amount already paid', () {
    final result = extractReceipt('''Name of the institution
River Academy
Student name: Sample Student
Total fees: 15,000.00
Amount paid: 5,000.00
Total fees payable: ₹10,000.00''');
    expect(result.vendor, 'River Academy');
    expect(result.amount, '10000.00');
  });
  test(
    'subscription invoice prefers balance over invoice and item amounts',
    () {
      final result = extractReceipt('''CLOUD SERVICE PROVIDER — Alpine Hosting
Bill to: Client LLC
Amount: 12.00
Total incl. tax: 1,000
Credit: 200
Outstanding balance: INR 800.50''');
      expect(result.vendor, 'Alpine Hosting');
      expect(result.amount, '800.50');
    },
  );
  test('a receipt can use different labels from a bill', () {
    final result = extractReceipt(
      'Paid to: Green Clinic\nFees collected: Rs. 450/-',
    );
    expect(result.vendor, 'Green Clinic');
    expect(result.amount, '450.00');
    expect(extractReceipt('Amount: ₹450.01').amount, '450.01');
  });
  test('recipient headings, item columns, taxes and IDs are excluded', () {
    final result = extractReceipt('''Licensee:
Blue Software
Customer ID: 12345678
Amount
₹450.00
Taxable amount: 450
Total tax: 81
Unit price: 450
Total in words: five hundred thirty one''');
    expect(result.vendor, isEmpty);
    expect(result.amount, isEmpty);
  });
  test('payment due may be an amount alongside an actual date', () {
    final result = extractReceipt('Payment due: ₹520.01\nDue date: 18/12/2026');
    expect(result.amount, '520.01');
    expect(result.due, DateTime(2026, 12, 18));
  });
  test(
    'conflicting high priority aliases do not fall back to weaker totals',
    () {
      final result = extractReceipt(
        'Invoice from: Alpha\nLicensor: Beta\nNet payable: 75\nBalance due: 100\nTotal: 200',
      );
      expect(result.vendor, isEmpty);
      expect(result.amount, isEmpty);
    },
  );

  test('OCR split headings keep taxes and subtotals out of amounts', () {
    OcrLine box(String text, double x) =>
        (text: text, left: x, centerY: 12.0, height: 14.0);
    for (final pair in [
      ('Tax', 'Amount'),
      ('Sub', 'Total'),
      ('Discount', 'Amount'),
    ]) {
      final text = receiptRows([
        box(pair.$1, 0),
        box(pair.$2, 50),
        box('₹999', 150),
      ]);
      expect(extractReceipt(text).amount, isEmpty, reason: text);
    }
    expect(extractReceipt('Total Amt.: Rs. 79.05').amount, '79.05');
  });
}
