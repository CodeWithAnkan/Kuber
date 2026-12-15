import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import 'ledger.dart';
import 'carbon.dart';

Future<void> showScheduleEditor(
  BuildContext context,
  Ledger ledger,
  BillSchedule item,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ScheduleEditor(ledger, item),
);

Future<bool> confirmScheduleDeletion(
  BuildContext context,
  BillSchedule item,
) async {
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => LedgerDialog(
          title: 'Delete schedule for ${item.vendor}?',
          content: const Text(
            'Future bills will stop. Existing bills and payments will stay in your ledger.',
          ),
          actions: FormActions(
            cancelLabel: 'Keep',
            label: 'Delete schedule',
            onSave: () => Navigator.pop(ctx, true),
          ),
        ),
      ) ??
      false;
}

class _ScheduleEditor extends StatefulWidget {
  const _ScheduleEditor(this.ledger, this.item);
  final Ledger ledger;
  final BillSchedule item;
  @override
  State<_ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends State<_ScheduleEditor> {
  final form = GlobalKey<FormState>();
  late final id = widget.item.id;
  late String vendor = widget.item.vendor;
  late String amount = money(widget.item.paise).substring(1);
  late String tags = widget.item.tags.join(', ');
  late int months = widget.item.months;
  late DateTime next = widget.item.next;
  late int anchor = widget.item.anchor;
  bool saving = false;
  String? error;

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    setState(() => saving = true);
    try {
      await widget.ledger.saveSchedule(
        BillSchedule(
          id: id,
          vendor: vendor,
          paise: parsePaise(amount)!,
          tags: tags.split(','),
          next: next,
          anchor: anchor,
          months: months,
          revision: widget.item.revision,
        ),
        DateTime.now(),
      );
      if (mounted) {
        HapticFeedback.mediumImpact();
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted)
        setState(() {
          saving = false;
          error = e is ExistingOccurrence
              ? 'A bill already exists for this date. Choose another date.'
              : e is StaleSchedule
              ? 'Schedule changed. Close and reopen it to review.'
              : 'Could not save. Please try again.';
        });
    }
  }

  Future<void> chooseDate() async {
    FocusScope.of(context).unfocus();
    final today = DateUtils.dateOnly(DateTime.now());
    final chosen = await showDatePicker(
      context: context,
      initialDate: next.isBefore(today) ? today : next,
      firstDate: today,
      lastDate: DateTime(2100, 12, 31),
    );
    if (mounted && chosen != null)
      setState(() {
        next = chosen;
        anchor = chosen.day;
      });
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: LedgerDialog(
      title: 'Edit schedule',
      content: AbsorbPointer(
        absorbing: saving,
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                initialValue: vendor,
                decoration: const InputDecoration(labelText: 'Vendor'),
                onChanged: (v) => vendor = v,
                validator: (v) =>
                    vendor.trim().isEmpty ? 'Enter a vendor' : null,
              ),
              const SizedBox(height: 16),
              RupeeField(
                initialValue: amount,
                onChanged: (v) => amount = v,
                validator: (v) => parsePaise(amount) == null
                    ? 'Enter a positive amount'
                    : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                initialValue: tags,
                decoration: const InputDecoration(labelText: 'Tags (optional)'),
                onChanged: (v) => tags = v,
              ),
              const SizedBox(height: 16),
              const Text('Repeat', style: caption),
              const SizedBox(height: 8),
              Segments(
                const ['Monthly', 'Yearly'],
                months == 1 ? 0 : 1,
                (i) => setState(() => months = i == 0 ? 1 : 12),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.event_outlined),
                onTap: chooseDate,
                title: Text('Next due ${day(next)}'),
              ),
              if (anchor > 28)
                Text(
                  'Uses day $anchor, or the last day of shorter months.',
                  style: caption,
                ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: FormActions(saving: saving, onSave: save),
    ),
  );
}
