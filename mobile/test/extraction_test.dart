import 'package:kuberai_mobile/extraction.dart';
import 'package:test/test.dart';

void main() {
  test(
    'labeled electricity bill prefers payable over subtotal, tax and total',
    () {
      final draft = extractReceipt('''Metro Electricity
Bill date: 18/12/2026
Subtotal 120000
Tax 3456
Amount payable: ₹1,23,456.70
Grand Total Rs 99.00
Total 50
Due date: 7 Jan 2027''');
      expect(draft.vendor, 'Metro Electricity');
      expect(draft.amount, '123456.70');
      expect(draft.invoice, DateTime(2026, 12, 18));
      expect(draft.due, DateTime(2027, 1, 7));
    },
  );
  test(
    'faint text, conflicting candidates and ambiguous dates remain blank',
    () {
      for (final raw in [
        'TAX INVOICE\nT0tal Rs 5O.00\nDue date: 31/02/2026',
        'Vendor: Aaa\nVendor: Bbb\nGrand total 100\nGrand total 120\nInvoice date: 04/05/2026',
        'Total tax: 50\nSubtotal 800\nCash: 900\nDue date: 02/03/2026',
        'Total -12.00\nInvoice date: 2026-02-29',
      ]) {
        final draft = extractReceipt(raw);
        expect(draft.vendor, '');
        expect(draft.amount, '');
        expect(draft.invoice, isNull);
        expect(draft.due, isNull);
      }
    },
  );
  test(
    'mixed PDF uses embedded text then OCR on only the scanned pages',
    () async {
      var calls = 0;
      final pages = <String>[];
      for (final embedded in [
        'Vendor: City Shop\nInvoice date: 2024-02-29\nTotal: 1200',
        '',
        '�',
      ]) {
        pages.add(
          await pageText(
            embedded,
            () async =>
                ++calls == 1 ? 'Taxes: 40' : 'Grand total: INR 1,240.50',
          ),
        );
      }
      final draft = extractReceipt(pages.join('\n'));
      expect(calls, 2);
      expect(draft.vendor, 'City Shop');
      expect(draft.amount, '1240.50');
      expect(draft.invoice, DateTime(2024, 2, 29));
      expect(draft.due, isNull);
    },
  );

  test('university receipt ignores viewer text, student and payment IDs', () {
    final result = extractReceipt('''Downloads/Example_Receipt-123456789.pdf
Name
Roll No
Ref.No: ABC/1234567890
Batch
1/1 100% Summarize
KALINGA INSTITUTE OF INDUSTRIAL
TECHNOLOGY (KIIT)
DEEMED TO BE UNIVERSITY
SCHOOL OF COMPUTER SCIENCE &
ENGINEERING
MONEY RECEIPT
1234567890
Total
: SAMPLE PERSON
: 12345678
: 2023
CHQ/DD/UTR No.
123456789012
Examination Fee''');
    expect(result.vendor, 'KALINGA INSTITUTE OF INDUSTRIAL TECHNOLOGY (KIIT)');
    expect(result.amount, isEmpty);
  });

  test('OCR pairs columns by row even when blocks arrive out of order', () {
    OcrLine box(String text, double x, double y) =>
        (text: text, left: x, centerY: y, height: 20);
    final rows = receiptRows([
      box('City Hospital', 100, 20),
      box('Roll No', 10, 60),
      box('Subtotal', 10, 90),
      box('Total', 10, 120),
      box('UTR No.', 10, 150),
      box('10001234', 300, 60),
      box('800.00', 300, 89),
      box('1,120.50', 300, 122),
      box('₹', 260, 120),
      box('123456789012', 300, 151),
    ]);
    final result = extractReceipt(rows);
    expect(result.vendor, 'City Hospital');
    expect(result.amount, '1120.50');
  });

  test('explicit seller wins over headings and customer names', () {
    final draft = extractReceipt(
      'TAX INVOICE\nNorth Hospital\nSold by:\nGreen Valley\nBill to:\nWest Enterprises\nNet amount (Rs.)\n12,500/-',
    );
    expect(draft.vendor, 'Green Valley');
    expect(draft.amount, '12500.00');
    expect(
      extractReceipt('Bill to:\nNorth Hospital\nTotal: 500').vendor,
      isEmpty,
    );
    expect(extractReceipt('East Clinic\nWest Pharmacy').vendor, isEmpty);
  });

  test('different receipt and utility labels retain exact paise', () {
    for (final label in [
      'Amount received',
      'Total paid',
      'Net payable',
      'Grand Total',
      'Bill Total',
    ]) {
      final result = extractReceipt(
        'Invoice\nLake Retail Private\nLimited\nSubtotal: 12\n$label:\nINR 1,00,000.05',
      );
      expect(result.vendor, 'Lake Retail Private Limited');
      expect(result.amount, '100000.05');
    }
  });

  test('unsafe matches remain empty including across page boundaries', () {
    for (final input in [
      'Total\n12345678',
      'Total: 1234567890',
      'Total\n2023',
      'Total\nUTR 98989999999\n₹450.00',
      'Total tax: ₹55',
      'Grand total\n₹10.00\nGrand total 20',
      'Total\n\f₹450.00',
      'Total\n-450.00',
      'Subtotal 500\nGST 90',
    ]) {
      expect(extractReceipt(input).amount, isEmpty, reason: input);
    }
  });
  test('adjacent labeled columns stay separate on a shared row', () {
    OcrLine cell(String text, double x) =>
        (text: text, left: x, centerY: 20.0, height: 16.0);
    final result = extractReceipt(
      receiptRows([
        cell('Vendor', 0),
        cell('Sunrise', 60),
        cell('Invoice date: 2026-12-18', 200),
        cell('Total', 500),
        cell('₹450.05', 620),
      ]),
    );
    expect(result.vendor, 'Sunrise');
    expect(result.invoice, DateTime(2026, 12, 18));
    expect(result.amount, '450.05');
  });
}
