import 'invoice_keywords.dart';
import 'ledger.dart';

class Suggestions {
  const Suggestions({
    this.vendor = '',
    this.amount = '',
    this.invoice,
    this.due,
  });
  final String vendor, amount;
  final DateTime? invoice, due;
}

DateTime? receiptDate(String raw) {
  final numeric = RegExp(r'^(\d{1,4})[./-](\d{1,2})[./-](\d{1,4})$')
      .firstMatch(raw);
  int y, m, d;
  if (numeric != null) {
    final first = int.parse(numeric[1]!);
    m = int.parse(numeric[2]!);
    final last = int.parse(numeric[3]!);
    if (numeric[1]!.length == 4) {
      y = first;
      d = last;
    } else {
      y = last;
      d = first;
      if (m > 12 && d <= 12) {
        final temp = m;
        m = d;
        d = temp;
      } else if (d <= 12 && d != m) {
        return null;
      }
    }
  } else {
    final named = RegExp(
      r'^(\d{1,2})[\s-]+([a-z]+)[\s,-]+(\d{4})$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (named == null) return null;
    d = int.parse(named[1]!);
    y = int.parse(named[3]!);
    final name = named[2]!.toLowerCase();
    m =
        'january february march april may june july august september october november december'
            .split(' ')
            .indexWhere(
              (month) => name == month || name == month.substring(0, 3),
            ) +
        1;
  }
  if (y < 1900 || y > 2100) return null;
  final date = DateTime(y, m, d);
  return date.month == m && date.day == d ? date : null;
}

// OCR blocks can be ordered by column. Reassemble each page by position.
typedef OcrLine = ({String text, double left, double centerY, double height});

String receiptRows(Iterable<OcrLine> input) {
  final lines = input.where((line) => line.text.trim().isNotEmpty).toList()
    ..sort((a, b) => a.centerY.compareTo(b.centerY));
  final rows = <String>[];
  final row = <OcrLine>[];
  void flush() {
    if (row.isEmpty) return;
    row.sort((a, b) => a.left.compareTo(b.left));
    // Adjacent columns may each contain a complete field (e.g. vendor and date).
    // Keep those separate while joining a label to its unlabeled value.
    var field = '';
    for (final fragment in row) {
      final text = fragment.text.trim();
      final combined = '$field $text'.toLowerCase();
      if (field.isNotEmpty &&
          !_amountKinds.containsKey(combined) &&
          !otherFieldLabels.contains(combined) &&
          (_vendorLabel.hasMatch(text) ||
              _dateLabel.hasMatch(text) ||
              _totalLabel.hasMatch(text) ||
              _otherField.hasMatch(text))) {
        rows.add(field);
        field = '';
      }
      if (field.isEmpty) {
        field = text;
      } else if (_vendorLabel.hasMatch(field) &&
          !field.contains(':') &&
          !text.startsWith(':')) {
        field = '$field: $text';
      } else {
        field = '$field $text';
      }
    }
    rows.add(field);
    row.clear();
  }

  for (final line in lines) {
    if (row.isNotEmpty) {
      final anchor = row.first;
      final gap = line.centerY - anchor.centerY;
      if (gap > 0.45 * anchor.height || gap > 0.45 * line.height) flush();
    }
    row.add(line);
  }
  flush();
  return rows.join('\n');
}

final _dateLabel = RegExp(
  r'^(invoice date|bill date|date of invoice|issued on|due date|payment due(?: date)?|pay by|due by)\b\s*[:\-]?\s*(.*)$',
  caseSensitive: false,
);
// Escape dictionary entries so punctuation stays literal. Match longer labels
// first so "total amount due" is never consumed as just "total".
String _phrases(Iterable<String> labels) {
  final sorted = labels.toList()..sort((a, b) => b.length.compareTo(a.length));
  return sorted.map(RegExp.escape).join('|');
}

final _otherField = RegExp(
  r'^(?:' + _phrases({...otherFieldLabels, ...recipientLabels}) + r')\b',
  caseSensitive: false,
);
final _vendorLabel = RegExp(
  r'^(?:' + _phrases(vendorLabels) + r')(?: name)?\s*(?:[:=–—\-]\s*(.*))?$',
  caseSensitive: false,
);
final _organization = RegExp(
  r"^[a-z0-9][a-z0-9 &.,'’()-]{1,100}\b(?:" +
      _phrases(organizationEndings) +
      r')(?:\s+\([a-z0-9. &-]{2,15}\))?$',
  caseSensitive: false,
);
final _notIssuer = RegExp(
  r'^(?:' +
      _phrases({...nonIssuerLabels, ...recipientLabels}) +
      r')\b|\d{5}|\?|[/\\]|\.pdf\b',
  caseSensitive: false,
);
final _recipient = RegExp(
  r'^(?:' + _phrases(recipientLabels) + r')\s*[:=\-]?$',
  caseSensitive: false,
);
final _wrappedName = RegExp(
  r'\b(?:' +
      _phrases(institutionPrefixes) +
      r')\b|\b(?:' +
      _phrases(continuingEndings) +
      r')$',
  caseSensitive: false,
);

bool _looksLikeName(String value) =>
    value.length <= 110 &&
    RegExp('[a-zA-Z]{3}').hasMatch(value) &&
    !_notIssuer.hasMatch(value) &&
    !_otherField.hasMatch(value) &&
    !_totalLabel.hasMatch(value);

String _issuer(List<String> lines) {
  final explicit = <String>{};
  final headers = <String>{};
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final next = i + 1 < lines.length ? lines[i + 1] : '';
    final label = _vendorLabel.firstMatch(line);
    if (label != null) {
      final name = (label[1] ?? '').isEmpty
          ? next.replaceFirst(RegExp(r'^:\s*'), '')
          : label[1]!;
      if (_looksLikeName(name) && !_vendorLabel.hasMatch(name))
        explicit.add(name);
      continue;
    }
    if (i >= 40 ||
        (i > 0 && _recipient.hasMatch(lines[i - 1])) ||
        !_looksLikeName(line))
      continue;
    // Join a wrapped institutional or company heading only with a plausible ending.
    if (_wrappedName.hasMatch(line) &&
        !_organization.hasMatch(line) &&
        _looksLikeName(next) &&
        _organization.hasMatch('$line $next')) {
      headers.add('$line $next');
      i++;
    } else if (_organization.hasMatch(line)) {
      headers.add(line);
    }
  }
  return (explicit.isEmpty ? headers : explicit).singleOrNull ?? '';
}

final _amountKinds = {
  for (final kind in AmountKind.values)
    for (final label in kind.labels) label: kind,
};
final _totalLabel = RegExp(
  r'^(' + _phrases(_amountKinds.keys) + r')(?=\s|[:=₹(]|$)\s*[:=]?\s*(.*)$',
  caseSensitive: false,
);
final _price = RegExp(
  r'^(?:\(?\s*(?:₹|rs\.?|inr)\s*\)?\s*[:=]?\s*)?((?:\d+|\d{1,3}(?:,\d{3})+|\d{1,2}(?:,\d{2})+,\d{3})(?:\.\d{1,2})?)\s*(?:inr|/-)?$',
  caseSensitive: false,
);

String _amount(List<String> lines) {
  final totals = <AmountKind, Set<int>>{};
  for (var i = 0; i < lines.length; i++) {
    final match = _totalLabel.firstMatch(lines[i]);
    if (match == null) continue;
    final kind = _amountKinds[match[1]!.toLowerCase()]!;
    var value = match[2]!;
    final split = RegExp(
      r'^(?:\(?(?:₹|inr|rs\.?)\)?:?)?$',
      caseSensitive: false,
    ).hasMatch(value);
    // A standalone "Amount" is often a table heading above item prices.
    if (split && kind == AmountKind.generic) continue;
    if (split && i + 1 < lines.length) {
      final next = lines[i + 1].replaceFirst(RegExp(r'^:\s*'), '');
      value = '$value $next'.trim();
    }
    final number = _price.firstMatch(value)?[1];
    if (number == null) continue;
    // Detached plain numbers are often roll numbers, years or transaction IDs.
    if (RegExp(r'^\d+$').hasMatch(value) && (split || value.length >= 8))
      continue;
    final amount = parsePaise(number.replaceAll(',', ''));
    if (amount == null) continue;
    (totals[kind] ??= <int>{}).add(amount);
  }
  for (final kind in AmountKind.values) {
    final candidates = totals[kind];
    if (candidates == null) continue;
    if (candidates.length != 1) return '';
    return money(candidates.single).substring(1);
  }
  return '';
}

Suggestions extractReceipt(String text) {
  final invoices = <DateTime?>{}, dues = <DateTime?>{};
  final lines = <String>[];
  for (final page in text.split('\f')) {
    if (lines.isNotEmpty) lines.add('');
    lines.addAll(
      page
          .split(RegExp(r'[\r\n]+'))
          .map((s) => s.trim().replaceAll(RegExp(r'\s+'), ' '))
          .where((s) => s.isNotEmpty),
    );
  }
  for (final line in lines) {
    final date = _dateLabel.firstMatch(line);
    if (date != null && !_price.hasMatch(date[2]!)) {
      final due = RegExp('due|pay by', caseSensitive: false).hasMatch(date[1]!);
      (due ? dues : invoices).add(receiptDate(date[2]!));
    }
  }
  return Suggestions(
    vendor: _issuer(lines),
    amount: _amount(lines),
    invoice: invoices.singleOrNull,
    due: dues.singleOrNull,
  );
}

Future<String> pageText(
  String embedded,
  Future<String> Function() recognize,
) async {
  final useful = embedded.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
  if (useful.length >= 12 &&
      !embedded.contains('\uFFFD') &&
      RegExp(r'[A-Za-z]{3}').hasMatch(embedded) &&
      RegExp(r'\d{2}').hasMatch(embedded))
    return embedded;
  final scan = await recognize();
  return scan.trim().isEmpty ? embedded : scan;
}
