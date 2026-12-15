import 'package:material_ui/material_ui.dart';

import 'carbon.dart';
import 'ledger.dart';

Future<int?> askBudget(BuildContext context, int? current) {
  final form = GlobalKey<FormState>();
  int? amount;
  return showDialog<int>(
    context: context,
    builder: (dialog) => LedgerDialog(
      title: 'Monthly budget',
      content: Form(
        key: form,
        child: RupeeField(
          label: 'Budget',
          initialValue: current == null ? '' : money(current).substring(1),
          autofocus: true,
          validator: (value) {
            amount = parsePaise(value ?? '');
            return amount == null ? 'Enter a positive amount in rupees' : null;
          },
        ),
      ),
      actions: FormActions(
        onSave: () {
          if (form.currentState!.validate()) Navigator.pop(dialog, amount);
        },
      ),
    ),
  );
}

class HistoryMonthPicker extends StatelessWidget {
  const HistoryMonthPicker({
    super.key,
    required this.month,
    required this.onMonth,
  });
  final DateTime month;
  final ValueChanged<DateTime> onMonth;

  @override
  Widget build(BuildContext context) {
    final next = DateTime(month.year, month.month + 1);
    return Row(
      children: [
        IconButton(
          tooltip: 'Previous month',
          onPressed: () => onMonth(DateTime(month.year, month.month - 1)),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: Text(
            MaterialLocalizations.of(context).formatMonthYear(month),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        IconButton(
          tooltip: 'Next month',
          onPressed: next.isAfter(DateTime.now()) ? null : () => onMonth(next),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}

class Spending extends StatefulWidget {
  const Spending({
    super.key,
    required this.month,
    required this.summary,
    this.onAction,
    required this.onMonth,
  });
  final DateTime month;
  final ExpenseAction? onAction;
  final LedgerMonth summary;
  final ValueChanged<DateTime> onMonth;

  @override
  State<Spending> createState() => _SpendingState();
}

class _SpendingState extends State<Spending> {
  final _rows = PaymentRows();

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final month = widget.month;
    final theme = Theme.of(context);
    final budget = summary.budget;
    final spent = summary.spent;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 144),
      children: [
        HistoryMonthPicker(month: month, onMonth: widget.onMonth),
        const SizedBox(height: 12),
        Glass(
          bright: true,
          padding: 20,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Total spent', style: caption),
              const SizedBox(height: 8),
              LedgerAmount(
                initial: spent,
                paise: spent,
                style: heading.copyWith(fontSize: 32),
              ),
              if (budget != null) ...[
                const SizedBox(height: 16),
                Meter(
                  spent / budget,
                  color: spent > budget ? theme.colorScheme.error : ice,
                ),
                const SizedBox(height: 10),
                Text(
                  '${money((budget - spent).abs())} ${spent > budget ? "over budget" : "left"} · ${money(budget)} budget',
                  style: caption,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 24),
        Text('Payment history', style: theme.textTheme.titleLarge),
        const SizedBox(height: 12),
        if (summary.expenses.isEmpty)
          const Text('No spending recorded this month.'),
        ..._rows.build(
          scope: month,
          summary: summary,
          entries: summary.expenses,
          expense: (entry) => ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              entry.label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${entry.date}  ·  ${expenseCaption(entry)}',
              style: caption,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .28,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      money(entry.paise),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
                if (widget.onAction != null)
                  TransactionMenu(
                    name: entry.label,
                    paidBill: entry.billId != null,
                    onAction: (action) => widget.onAction!(entry, action),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
