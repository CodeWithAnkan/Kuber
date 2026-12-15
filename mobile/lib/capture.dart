import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import 'ledger.dart';
import 'carbon.dart';
import 'extraction.dart';
import 'receipt_import.dart';

class BillEditor extends StatefulWidget {
  const BillEditor({
    super.key,
    this.expense = false,
    this.original,
    this.originalExpense,
    this.includeFuture = false,
    this.spentOn,
    required this.ledger,
    this.receipt,
    this.fields = const Suggestions(),
    this.duplicate = false,
  });
  final bool expense;
  final Bill? original;
  final Expense? originalExpense;
  final bool includeFuture;
  final DateTime? spentOn;
  final Ledger ledger;
  final Receipt? receipt;
  final Suggestions fields;
  final bool duplicate;
  @override
  State<BillEditor> createState() => _BillEditorState();
}

class _BillEditorState extends State<BillEditor> with WidgetsBindingObserver {
  bool _pickingDate = false;
  Completer<void>? _keyboardClosed;

  @override
  void didChangeMetrics() {
    final closed = _keyboardClosed;
    if (closed != null &&
        !closed.isCompleted &&
        mounted &&
        View.of(context).viewInsets.bottom == 0) {
      closed.complete();
    }
  }

  Future<void> _pickDate(
    DateTime? value,
    ValueChanged<DateTime?> change, {
    bool pastOnly = false,
  }) async {
    if (_pickingDate || saving) return;
    _pickingDate = true;
    try {
      final view = View.of(context);
      FocusScope.of(context).unfocus();
      if (view.viewInsets.bottom > 0) {
        final closed = _keyboardClosed = Completer<void>();
        WidgetsBinding.instance.addObserver(this);
        try {
          // Some keyboards keep a nonzero inset. Never block the picker indefinitely.
          await closed.future.timeout(
            const Duration(milliseconds: 450),
            onTimeout: () {},
          );
        } finally {
          WidgetsBinding.instance.removeObserver(this);
          _keyboardClosed = null;
        }
        await WidgetsBinding.instance.endOfFrame;
      }
      if (!mounted || saving || ModalRoute.isCurrentOf(context) != true) return;
      final selected = await showDatePicker(
        context: context,
        initialDate: pastOnly && value != null && value.isAfter(DateTime.now())
            ? DateTime.now()
            : value ?? DateTime.now(),
        firstDate: DateTime(1900),
        lastDate: pastOnly ? DateTime.now() : DateTime(2100, 12, 31),
      );
      if (mounted && selected != null) setState(() => change(selected));
    } finally {
      _pickingDate = false;
    }
  }

  final form = GlobalKey<FormState>();
  late final vendor = TextEditingController(text: widget.fields.vendor);
  late final amount = TextEditingController(text: widget.fields.amount);
  late final tags = TextEditingController(
    text: (widget.original?.tags ?? widget.originalExpense?.tags)?.join(', '),
  );
  late DateTime? due = widget.expense
      ? widget.spentOn ?? DateTime.now()
      : widget.fields.due;
  late DateTime? paymentDate = DateTime.tryParse(widget.original?.paidOn ?? "");
  late DateTime? invoice = widget.fields.invoice;
  final operation = newOperationId();
  late bool duplicate = widget.duplicate;
  bool confirmed = false, saving = false;
  String? error;
  bool paid = false;
  int? repeatMonths;

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final name = vendor.text.trim();
      final value = parsePaise(amount.text)!;
      final labels = tags.text.split(',');
      final original = widget.original;
      if (original != null) {
        await widget.ledger.updateBill(
          original,
          name,
          value,
          tags: labels,
          invoice: invoice,
          due: due,
          repeatMonths: repeatMonths,
          paidOn: paymentDate,
          includeFuture: widget.includeFuture,
        );
      } else if (widget.originalExpense != null) {
        await widget.ledger.updateExpense(
          widget.originalExpense!,
          name,
          value,
          due!,
          tags: labels,
        );
      } else if (widget.expense) {
        await widget.ledger.spend(
          name,
          value,
          due!,
          tags: labels,
          operationId: operation,
        );
      } else {
        await widget.ledger.add(
          name,
          value,
          due,
          invoice: invoice,
          repeatMonths: repeatMonths,
          tags: labels,
          operationId: operation,
          attachment: widget.receipt?.attachment,
          allowDuplicate: confirmed,
          paidOn: paid ? DateTime.now() : null,
        );
      }
      if (mounted) {
        HapticFeedback.mediumImpact();
        final result = widget.expense ? due! : DateTime.now();
        Navigator.pop(context, result);
      }
    } on StaleExpense {
      if (mounted)
        setState(() {
          saving = false;
          error = 'Expense changed. Close and reopen it to review the latest details.';
        });
    } on StaleBill {
      if (mounted)
        setState(() {
          saving = false;
          error = 'This bill changed. Close and reopen it to see the latest details.';
        });
    } on ExistingOccurrence {
      if (mounted)
        setState(() {
          saving = false;
          error = 'Choose an unused date before the next scheduled bill.';
        });
    } on DuplicateReceipt {
      if (mounted)
        setState(() {
          duplicate = true;
          saving = false;
        });
    } catch (_) {
      if (mounted)
        setState(() {
          saving = false;
          error = 'Could not save. Your changes are here. Try again.';
        });
    }
  }

  Widget dateField(
    String label,
    DateTime? value,
    ValueChanged<DateTime?> change, {
    bool requiredDate = false,
    bool pastOnly = false,
  }) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      value != null
          ? '$label ${day(value)}'
          : requiredDate
          ? 'Add $label (required)'
          : 'Add $label (optional)',
    ),
    leading: const Icon(Icons.event_outlined),
    trailing: value == null || widget.expense || requiredDate
        ? null
        : IconButton(
            tooltip: 'Clear $label',
            icon: const Icon(Icons.clear),
            onPressed: () => setState(() => change(null)),
          ),
    onTap: () => _pickDate(value, change, pastOnly: pastOnly),
  );

  @override
  void dispose() {
    tags.dispose();
    vendor.dispose();
    amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final receipt = widget.receipt;
    final needsDueDate =
        widget.original?.scheduleId != null || repeatMonths != null;
    final content = AbsorbPointer(
      absorbing: saving,
      child: Form(
        key: form,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (receipt != null) ...[
                ScanFrame(
                  child: receipt.pdf
                      ? PdfPreview(receipt)
                      : InteractiveViewer(
                          child: Image.file(
                            receipt.file,
                            height: 248,
                            cacheWidth: 1000,
                            errorBuilder: (_, _, _) =>
                                const Text('Preview unavailable'),
                          ),
                        ),
                ),
                const SizedBox(height: 14),
                Glass(
                  padding: 16,
                  child: Column(
                    children: [
                      const Row(
                        children: [
                          TileIcon(Icons.receipt_long_outlined, size: 34),
                          SizedBox(width: 10),
                          Expanded(
                            child: Text('Auto-Detected Fields', style: heading),
                          ),
                          BadgeText('Review'),
                        ],
                      ),
                      const SizedBox(height: 12),
                      for (final row in [
                        [
                          ('Merchant', widget.fields.vendor),
                          (
                            'Amount',
                            widget.fields.amount.isEmpty
                                ? ''
                                : '₹${widget.fields.amount}',
                          ),
                        ],
                        [
                          (
                            'Invoice date',
                            widget.fields.invoice == null
                                ? ''
                                : day(widget.fields.invoice!),
                          ),
                          (
                            'Due date',
                            widget.fields.due == null
                                ? ''
                                : day(widget.fields.due!),
                          ),
                        ],
                      ])
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final (label, value) in row)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Glass(
                                    padding: 10,
                                    radius: 10,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(label, style: caption),
                                        Text(
                                          value.isEmpty ? '—' : value,
                                          style: heading.copyWith(fontSize: 15),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Glass(
                padding: 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Quick Entry & Adjustments',
                            style: heading,
                          ),
                        ),
                        Text('INR (₹)', style: caption),
                      ],
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      controller: vendor,
                      decoration: InputDecoration(
                        labelText: widget.expense ? 'Description' : 'Vendor',
                      ),
                      validator: (s) => s == null || s.trim().isEmpty
                          ? (widget.expense
                                ? 'Enter a description'
                                : 'Enter the vendor')
                          : null,
                    ),
                    const SizedBox(height: 16),
                    RupeeField(
                      controller: amount,
                      validator: (s) => parsePaise(s ?? '') == null
                          ? 'Enter a positive amount with up to two decimal places'
                          : null,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: tags,
                      decoration: const InputDecoration(
                        labelText: 'Tags (optional)',
                        hintText: 'food, travel',
                      ),
                    ),

                    const SizedBox(height: 14),
                    const Text('Category', style: caption),
                    const SizedBox(height: 8),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: tags,
                      builder: (_, value, _) {
                        final active = value.text
                            .split(',')
                            .first
                            .trim()
                            .toLowerCase();
                        return Wrap(
                          spacing: 7,
                          runSpacing: 8,
                          children: [
                            for (final tag in categories.take(5))
                              InkWell(
                                splashFactory: NoSplash.splashFactory,
                                highlightColor: Colors.transparent,
                                onTap: () {
                                  final others = value.text
                                      .split(',')
                                      .map((t) => t.trim())
                                      .skip(categories.contains(active) ? 1 : 0)
                                      .where(
                                        (t) =>
                                            t.isNotEmpty &&
                                            t.toLowerCase() != tag,
                                      );
                                  tags.text = [
                                    if (active != tag) tag,
                                    ...others,
                                  ].join(', ');
                                },
                                child: BadgeText(
                                  titleCase(tag),
                                  active: active == tag,
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 6),
                    if (!widget.expense)
                      dateField('invoice date', invoice, (v) => invoice = v),
                    dateField(
                      widget.expense ? 'Spent on' : 'due date',
                      due,
                      (v) => due = v,
                      requiredDate: needsDueDate,
                      pastOnly: widget.expense,
                    ),
                    if (paymentDate != null)
                      dateField(
                        'Paid on',
                        paymentDate,
                        (v) => paymentDate = v,
                        requiredDate: true,
                        pastOnly: true,
                      ),
                    if (widget.includeFuture)
                      const Text(
                        'Changes to vendor, amount, tags and due date also apply to later unpaid bills and the schedule. Other paid bills keep their details.',
                        style: caption,
                      ),
                    if (!widget.expense &&
                        widget.original?.scheduleId == null) ...[
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Recurring bill'),
                        value: repeatMonths != null,
                        onChanged: (enabled) =>
                            setState(() => repeatMonths = enabled ? 1 : null),
                      ),
                      if (repeatMonths != null) ...[
                        Segments(
                          const ['Monthly', 'Yearly'],
                          repeatMonths == 1 ? 0 : 1,
                          (i) => setState(() => repeatMonths = i == 0 ? 1 : 12),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          due == null
                              ? 'Add a due date to schedule this bill.'
                              : 'Next due ${day(firstRepeat(due!, repeatMonths!, DateTime.now()))}. Future bills start unpaid.',
                          style: caption,
                        ),
                      ],
                    ],
                    if (duplicate)
                      CheckboxListTile(
                        title: const Text(
                          'This exact file was already imported. Save another bill?',
                        ),
                        value: confirmed,
                        onChanged: (v) =>
                            setState(() => confirmed = v ?? false),
                      ),
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),

                    if (receipt != null)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Already paid'),
                        subtitle: const Text(
                          'Record a payment today',
                          style: caption,
                        ),
                        value: paid,
                        onChanged: (v) => setState(() => paid = v),
                      ),
                    const SizedBox(height: 12),
                    FormActions(
                      saving: saving,
                      showCancel: !widget.expense,
                      onSave:
                          (needsDueDate && due == null) ||
                              (duplicate && !confirmed)
                          ? null
                          : save,
                      label: widget.expense
                          ? 'Save expense'
                          : widget.original != null
                          ? 'Save changes'
                          : 'Confirm bill',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          centerTitle: true,
          title: Text(
            widget.expense
                ? (widget.originalExpense == null
                      ? 'Add expense'
                      : 'Edit expense')
                : widget.original != null
                ? 'Edit bill'
                : receipt == null
                ? 'Add a bill'
                : 'Review scan',
          ),
        ),
        body: SafeArea(child: content),
      ),
    );
  }
}

class ScanFrame extends StatelessWidget {
  const ScanFrame({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(15),
    child: Stack(
      alignment: Alignment.center,
      children: [
        Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 275),
          alignment: Alignment.center,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xff282a2d), Color(0xff52565b), Color(0xff202124)],
            ),
          ),
          child: child,
        ),
        for (final (x, y) in [(-1, -1), (1, -1), (-1, 1), (1, 1)])
          Positioned(
            left: x < 0 ? 18 : null,
            right: x > 0 ? 18 : null,
            top: y < 0 ? 18 : null,
            bottom: y > 0 ? 18 : null,
            child: IgnorePointer(
              child: RotatedBox(
                quarterTurns: y < 0 ? (x < 0 ? 0 : 1) : (x < 0 ? 3 : 2),
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: const BoxDecoration(
                    border: Border(
                      top: BorderSide(color: ice, width: 2),
                      left: BorderSide(color: ice, width: 2),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _CaptureCard extends StatelessWidget {
  const _CaptureCard({required this.onCapture});

  final ValueChanged<ReceiptSource>? onCapture;

  VoidCallback? action(ReceiptSource source) =>
      onCapture == null ? null : () => onCapture!(source);

  @override
  Widget build(BuildContext context) => Glass(
    padding: 14,
    radius: 12,
    child: LayoutBuilder(
      builder: (context, bounds) {
        final stacked =
            bounds.maxWidth < 280 ||
            MediaQuery.textScalerOf(context).scale(14) > 16;
        final openCamera = FilledButton(
          onPressed: action(ReceiptSource.camera),
          style: FilledButton.styleFrom(
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: Theme.of(context).textTheme.labelLarge
                ?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          child: const Text('Open Camera'),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: Colors.white10,
                    shape: BoxShape.circle,
                    border: Border.all(color: edge),
                  ),
                  child: const Icon(
                    Icons.camera_alt_outlined,
                    size: 21,
                    color: ice,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Scan Receipt with Camera',
                        style: heading.copyWith(fontSize: 16, height: 1.2),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        onCapture == null
                            ? 'Reading receipt…'
                            : 'Take a photo or upload an invoice',
                        style: caption.copyWith(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (!stacked) ...[const SizedBox(width: 10), openCamera],
              ],
            ),
            if (stacked) ...[const SizedBox(height: 10), openCamera],
            const SizedBox(height: 12),
            Row(
              children: [
                for (final (source, icon, label) in [
                  (
                    ReceiptSource.gallery,
                    Icons.photo_library_outlined,
                    'Gallery',
                  ),
                  (ReceiptSource.pdf, Icons.picture_as_pdf_outlined, 'PDF'),
                ]) ...[
                  if (source == ReceiptSource.pdf) const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: action(source),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: ice,
                        side: const BorderSide(color: Colors.white24),
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                      ),
                      icon: Icon(icon, size: 18),
                      label: Text(label),
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    ),
  );
}

class ScanPage extends StatelessWidget {
  const ScanPage({super.key, required this.capture, required this.busy});

  final ValueChanged<ReceiptSource> capture;
  final bool busy;

  @override
  Widget build(BuildContext context) => ListView(
    padding: inset,
    children: [
      _CaptureCard(onCapture: busy ? null : capture),
      const SizedBox(height: 16),

      Glass(
        padding: 16,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                TileIcon(Icons.receipt_long_outlined, size: 36),
                SizedBox(width: 10),
                Expanded(child: Text('Auto-Detected Fields', style: heading)),
              ],
            ),
            const SizedBox(height: 12),
            for (final labels in const [
              ['Merchant', 'Amount'],
              ['Invoice date', 'Due date'],
            ])
              Row(
                children: [
                  for (final label in labels)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Glass(
                          padding: 10,
                          radius: 10,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(label, style: caption),
                              const Text('—', style: heading),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            const SizedBox(height: 10),
            const Text(
              'Choose a receipt to fill these fields.',
              style: caption,
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
    ],
  );
}

// Render on demand so a text PDF needs no bitmaps during extraction.
class PdfPreview extends StatefulWidget {
  const PdfPreview(this.receipt, {super.key});
  final Receipt receipt;
  @override
  State<PdfPreview> createState() => _PdfPreviewState();
}

class _PdfPreviewState extends State<PdfPreview> {
  int index = 0;
  late Future<Uint8List> image = loadPage();
  Future<Uint8List> loadPage() async {
    final path = await documents.invokeMethod<String>('render', {
      'path': widget.receipt.file.path,
      'page': index,
    });
    final file = File(path!);
    try {
      return await file.readAsBytes();
    } finally {
      if (await file.exists()) await file.delete();
    }
  }

  void move(int offset) => setState(() {
    index += offset;
    image = loadPage();
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: image,
    builder: (context, snapshot) {
      final ready = snapshot.connectionState == ConnectionState.done;
      return Column(
        children: [
          SizedBox(
            height: 260,
            child: !ready
                ? const Center(child: CircularProgressIndicator())
                : snapshot.hasError
                ? const Center(child: Text('Preview unavailable'))
                : InteractiveViewer(
                    key: ValueKey(index),
                    maxScale: 6,
                    child: Image.memory(snapshot.requireData),
                  ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Previous page',
                onPressed: ready && index > 0 ? () => move(-1) : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('Page ${index + 1} of ${widget.receipt.pageCount}'),
              IconButton(
                tooltip: 'Next page',
                onPressed: ready && index + 1 < widget.receipt.pageCount
                    ? () => move(1)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ],
      );
    },
  );
}
