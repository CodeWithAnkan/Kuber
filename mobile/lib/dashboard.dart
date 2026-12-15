import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import 'carbon.dart';
import 'ledger.dart';
import 'spending.dart' show HistoryMonthPicker;

typedef PayBill = void Function(int id, Future<void> Function() showPaid);

class Dashboard extends StatefulWidget {
  const Dashboard({
    super.key,
    required this.summary,
    required this.initial,
    this.liveTotals,
    required this.pay,
    required this.billAction,
    required this.expenseAction,
    required this.manageSchedule,
    required this.history,
    required this.addExpense,
  });
  final LedgerMonth summary;
  final DashboardTotals initial;
  final DashboardTotals? liveTotals;
  final PayBill? pay;
  final void Function(Bill, TransactionAction) billAction;
  final ExpenseAction expenseAction;
  final ScheduleHandler? manageSchedule;
  final VoidCallback history, addExpense;
  @override
  State<Dashboard> createState() => _DashboardState();
}

class DashboardTotals {
  DashboardTotals.from(LedgerMonth summary)
    : outstanding = summary.outstanding,
      spent = summary.spent,
      today = _todayTotal(summary);

  final int outstanding, spent, today;

  static int _todayTotal(LedgerMonth summary) {
    final today = day(DateTime.now());
    return sumOf(summary.expenses.where((e) => e.date == today));
  }
}

class _DashboardState extends State<Dashboard>
    with SingleTickerProviderStateMixin {
  late final _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 370),
    value: 1,
  );

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  void _select(String label) {
    if (label == selected) return;
    HapticFeedback.selectionClick();
    setState(() {
      _paidMonth = null;
      selected = label;
    });
    if (MediaQuery.disableAnimationsOf(context)) {
      _reveal.value = 1;
    } else {
      _reveal.forward(from: 0);
    }
  }

  // One clock per filter change. Scrolling or refreshing never replays the entrance.
  Iterable<Widget> _results(List<Widget> children) sync* {
    for (var i = 0; i < children.length; i++) {
      final child = children[i];
      final progress = _reveal.drive(
        CurveTween(
          curve: Interval(i.clamp(0, 6) * .045, 1, curve: Curves.easeOutCubic),
        ),
      );
      yield FadeTransition(
        key: child.key,
        opacity: progress,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, .09),
            end: Offset.zero,
          ).animate(progress),
          child: child,
        ),
      );
    }
  }

  final _rows = PaymentRows();
  String selected = 'All';
  DateTime? _paidMonth;
  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final totals = widget.liveTotals ?? DashboardTotals.from(summary);
    final now = DateTime.now();
    final today = day(now);
    final unpaid = summary.bills.where((b) => b.paidOn == null);
    final choices = {
      'All',
      'Expenses',
      'Bills',
      'Paid Bills',
      ...summary.expenses.map((e) => titleCase(e.category)),
      ...unpaid.expand((b) => b.tags.map(titleCase)),
    };
    final filter = choices.contains(selected) ? selected : 'All';
    final history = filter == 'Paid Bills';
    final month = _paidMonth ?? DateTime(now.year, now.month);
    final period = monthKey(month);
    final bills = history
        ? (summary.bills
              .where((b) => b.paidOn?.startsWith(period) == true)
              .toList()
            ..sort((a, b) {
              final byDate = b.paidOn!.compareTo(a.paidOn!);
              return byDate != 0 ? byDate : b.id.compareTo(a.id);
            }))
        : unpaid.where(
            (b) =>
                filter == 'Bills' ||
                filter == 'All' ||
                (filter != 'Expenses' &&
                    b.tags.map(titleCase).contains(filter)),
          );
    final entries = history || filter == 'Bills' || filter == 'All'
        ? const <Expense>[]
        : summary.expenses.where(
            (e) => switch (filter) {
              'Expenses' => e.billId == null,
              _ => filter == titleCase(e.category),
            },
          );
    final totalPaid = history
        ? bills.fold<int>(0, (total, bill) => total + bill.paise)
        : 0;
    final count = bills.length + entries.length;
    // Keep schedules accessible even if their last bill moved to history.
    final pending = filter == 'Bills'
        ? Map.of(summary.activeSchedules)
        : <String, BillSchedule>{};
    if (pending.isNotEmpty) {
      for (final bill in unpaid) {
        pending.remove(bill.scheduleId);
      }
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 174),
      children: [
        _KeepTotalsAlive(
          child: Glass(
            bright: true,
            padding: 22,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text("Today's Spending", style: caption),
                const SizedBox(height: 5),
                LedgerAmount(
                  key: const Key('today'),
                  initial: widget.initial.today,
                  paise: totals.today,
                  style: const TextStyle(
                    color: ice,
                    fontSize: 38,
                    fontWeight: FontWeight.bold,
                    letterSpacing: -1,
                  ),
                ),
                const Divider(height: 36, color: edge),
                Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        splashFactory: NoSplash.splashFactory,
                        highlightColor: Colors.transparent,
                        onTap: widget.history,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Monthly Total', style: caption),
                            const SizedBox(height: 5),
                            LedgerAmount(
                              key: const Key('monthly'),
                              initial: widget.initial.spent,
                              paise: totals.spent,
                              style: heading,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: InkWell(
                        splashFactory: NoSplash.splashFactory,
                        highlightColor: Colors.transparent,
                        onTap: () => _select('Bills'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            const Text('Outstanding bills', style: caption),
                            const SizedBox(height: 5),
                            LedgerAmount(
                              key: const Key('outstanding'),
                              initial: widget.initial.outstanding,
                              paise: totals.outstanding,
                              style: heading,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        _FilterBar(choices, filter, _select),
        const SizedBox(height: 23),
        ..._results([
          if (history) ...[
            HistoryMonthPicker(
              month: month,
              onMonth: (value) => setState(() => _paidMonth = value),
            ),
            const SizedBox(height: 12),
            Glass(
              bright: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Total paid', style: caption),
                  const SizedBox(height: 6),
                  LedgerAmount(
                    initial: totalPaid,
                    paise: totalPaid,
                    style: heading.copyWith(fontSize: 26),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],
          Row(
            children: [
              Expanded(
                child: Text(switch (filter) {
                  'All' => 'Today & Upcoming',
                  'Bills' => 'Unpaid bills',
                  'Paid Bills' => 'Payment history',
                  'Expenses' => 'Monthly expenses',
                  _ => filter,
                }, style: heading),
              ),
              Text('$count ${count == 1 ? "item" : "items"}', style: caption),
            ],
          ),
          const SizedBox(height: 12),
          if (filter == 'Expenses')
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                AddExpenseButton(onPressed: widget.addExpense),
                TextButton(
                  onPressed: widget.history,
                  child: const Text('History'),
                ),
              ],
            ),
          if (filter == 'Expenses') const SizedBox(height: 10),
          ..._rows.build(
            scope: (filter, history ? period : today),
            summary: summary,
            entries: entries,
            bills: bills,
            expense: (e) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Glass(
                padding: 16,
                child: ExpenseLine(e, onAction: widget.expenseAction),
              ),
            ),
            bill: (b) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: BillLine(
                b,
                onPay: widget.pay,
                onAction: widget.billAction,
                schedule: summary.activeSchedules[b.scheduleId],
                onSchedule: widget.manageSchedule,
              ),
            ),
          ),
          for (final schedule in pending.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Glass(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (schedule.tags.isNotEmpty)
                      Text(
                        tagCaption(schedule.tags, 'Recurring bill'),
                        style: caption,
                      ),
                    Text(
                      schedule.vendor,
                      style: heading,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(money(schedule.paise)),
                    ScheduleRow(schedule, widget.manageSchedule),
                  ],
                ),
              ),
            ),
          if (count == 0 && pending.isEmpty)
            Glass(
              padding: 24,
              child: Column(
                children: [
                  const TileIcon(Icons.receipt_long_outlined),
                  const SizedBox(height: 12),
                  Text(
                    switch (filter) {
                      'Paid Bills' => 'No bills paid this month.',
                      'All' || 'Bills' => 'No outstanding bills.',
                      _ => 'No entries yet',
                    },
                    textAlign: TextAlign.center,
                    style: heading,
                  ),
                ],
              ),
            ),
        ]),
      ],
    );
  }
}

// The indicator shares the scrollable coordinate system with all the chips.
class _FilterBar extends StatelessWidget {
  const _FilterBar(this.labels, this.selected, this.onSelect);
  final Set<String> labels;
  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    final style = Theme.of(context).textTheme.labelLarge!;
    final bounds = <String, Rect>{};
    var x = 0.0;
    for (final label in labels) {
      final text = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: direction,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final width = (text.width.ceilToDouble() + 36).clamp(
        64.0,
        double.infinity,
      );
      text.dispose();
      bounds[label] = Rect.fromLTWH(x, 0, width, 39);
      x += width + 8;
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: TweenAnimationBuilder<Rect?>(
        tween: RectTween(end: bounds[selected]),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 310),
        curve: Curves.easeInOutCubic,
        builder: (context, rect, _) {
          final pill = rect!;
          return SizedBox(
            width: x,
            height: 39,
            child: Stack(
              children: [
                for (final box in bounds.values)
                  PositionedDirectional(
                    start: box.left,
                    width: box.width,
                    top: 0,
                    bottom: 0,
                    child: const DecoratedBox(
                      decoration: ShapeDecoration(
                        color: Color(0xff1a1b1d),
                        shape: StadiumBorder(side: BorderSide(color: edge)),
                      ),
                    ),
                  ),
                PositionedDirectional(
                  start: pill.left,
                  width: pill.width,
                  top: 0,
                  bottom: 0,
                  child: const DecoratedBox(
                    key: Key('home-filter-pill'),
                    decoration: ShapeDecoration(
                      color: ice,
                      shape: StadiumBorder(),
                    ),
                  ),
                ),
                for (final MapEntry(key: label, value: box) in bounds.entries)
                  PositionedDirectional(
                    start: box.left,
                    width: box.width,
                    top: 0,
                    bottom: 0,
                    child: Semantics(
                      selected: label == selected,
                      child: TextButton(
                        onPressed: () => onSelect(label),
                        style: TextButton.styleFrom(
                          animationDuration: Duration.zero,
                          padding: EdgeInsets.zero,
                          foregroundColor: pill.contains(box.center)
                              ? coal
                              : silver,
                          overlayColor: Colors.transparent,
                        ),
                        child: Text(label, maxLines: 1),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

enum ScheduleAction { edit, delete }

typedef ScheduleHandler = void Function(
  BillSchedule schedule,
  ScheduleAction action,
);

class ScheduleRow extends StatelessWidget {
  const ScheduleRow(this.schedule, this.onAction, {super.key});
  final BillSchedule schedule;
  final ScheduleHandler? onAction;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              schedule.months == 1 ? 'Recurring monthly' : 'Recurring yearly',
              style: caption.copyWith(color: ice),
            ),
            Text('Next due ${day(schedule.next)}', style: caption),
          ],
        ),
      ),
      if (onAction != null)
        IconButton(
          tooltip: 'Edit schedule',
          icon: const Icon(Icons.edit_outlined, size: 19, color: silver),
          onPressed: onAction == null
              ? null
              : () => onAction!(schedule, ScheduleAction.edit),
        ),
      if (onAction != null)
        IconButton(
          tooltip: 'Delete schedule',
          icon: Icon(
            Icons.delete_outline,
            size: 20,
            color: Theme.of(context).colorScheme.error,
          ),
          onPressed: onAction == null
              ? null
              : () => onAction!(schedule, ScheduleAction.delete),
        ),
    ],
  );
}

class BillLine extends StatelessWidget {
  const BillLine(
    this.bill, {
    super.key,
    this.onPay,
    this.onAction,
    this.schedule,
    this.onSchedule,
  });
  final Bill bill;
  final PayBill? onPay;
  final void Function(Bill, TransactionAction)? onAction;
  final BillSchedule? schedule;
  final ScheduleHandler? onSchedule;
  @override
  Widget build(BuildContext context) {
    final b = bill;
    final tag = b.tags.firstOrNull;
    final now = DateTime.now();
    String displayDate(String value) {
      final date = DateTime.parse(value);
      return '${shortDate(date)}, ${date.year}';
    }

    final when = b.paidOn != null
        ? 'Paid ${displayDate(b.paidOn!)}'
        : b.due == null
        ? 'No due date'
        : b.due == day(now)
        ? 'Due today'
        : b.due == day(DateTime(now.year, now.month, now.day + 1))
        ? 'Due tomorrow'
        : 'Due ${displayDate(b.due!)}';
    return Glass(
      padding: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TileIcon(iconForTags(b.tags)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (tag != null) ...[
                      Text(
                        tagCaption(
                          b.tags,
                          b.paidOn != null ? 'Bill paid' : 'Unpaid bill',
                        ),
                        style: caption,
                      ),
                      const SizedBox(height: 3),
                    ],
                    Text(
                      b.vendor,
                      style: heading.copyWith(fontSize: 16),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (onAction != null)
                TransactionMenu(
                  name: b.vendor,
                  paidBill: b.paidOn != null,
                  onAction: (action) => onAction!(b, action),
                ),
            ],
          ),
          if (b.paidOn == null)
            Row(
              children: [
                const Expanded(child: Divider(color: edge)),
                Expanded(
                  flex: 2,
                  child: _PaymentButton(
                    key: ValueKey(b.id),
                    id: b.id,
                    onPay: onPay,
                  ),
                ),
                const Expanded(child: Divider(color: edge)),
              ],
            )
          else
            const Divider(color: edge, height: 26),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (b.paidOn != null) ...[
                          const Icon(
                            Icons.check_circle_outline,
                            size: 15,
                            color: ice,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            when,
                            style: caption.copyWith(color: ice),
                          ),
                        ),
                      ],
                    ),
                    if (b.invoice != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Invoice ${displayDate(b.invoice!)}',
                        style: caption,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 112),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(money(b.paise), style: heading),
                ),
              ),
            ],
          ),
          if (schedule != null) ...[
            const Divider(color: edge, height: 20),
            ScheduleRow(schedule!, onSchedule),
          ],
        ],
      ),
    );
  }
}

// Preserve the three in-flight tweens when the list discards offscreen rows.
class _KeepTotalsAlive extends StatefulWidget {
  const _KeepTotalsAlive({required this.child});
  final Widget child;

  @override
  State<_KeepTotalsAlive> createState() => _KeepTotalsAliveState();
}

class _KeepTotalsAliveState extends State<_KeepTotalsAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _PaymentButton extends StatefulWidget {
  const _PaymentButton({super.key, required this.id, required this.onPay});

  final int id;
  final PayBill? onPay;

  @override
  State<_PaymentButton> createState() => _PaymentButtonState();
}

class _PaymentButtonState extends State<_PaymentButton>
    with TickerProviderStateMixin {
  static const mint = Color(0xffa7e8cd);
  late final _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 440),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _entrance.value = 1;
    }
    if (!_entrance.isDismissed || _entrance.isAnimating) return;

    // A lazy list can recreate this button after scrolling away and back.
    final bucket = PageStorage.maybeOf(context);
    final key = ('mark-paid', widget.id);
    if (bucket?.readState(context, identifier: key) == true) {
      _entrance.value = 1;
    } else {
      bucket?.writeState(context, true, identifier: key);
      _entrance.forward();
    }
  }

  Future<void> _showPaid() async {
    if (!mounted || MediaQuery.disableAnimationsOf(context)) return;
    final animation = _motion.forward(from: 0);
    setState(() {});
    try {
      await animation.orCancel;
    } on TickerCanceled {
      // The user left this card while the ledger was refreshing.
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_motion.isDismissed) {
      return Semantics(
        liveRegion: true,
        child: AnimatedBuilder(
          animation: _motion,
          builder: (context, child) {
            final t = _motion.value;
            final pop = const Interval(
              0,
              .46,
              curve: Curves.easeOutBack,
            ).transform(t);
            final wave = const Interval(
              0,
              .7,
              curve: Curves.easeOut,
            ).transform(t);
            return SizedBox(
              height: 48,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      Transform.scale(
                        scale: 1 + wave,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: mint.withValues(alpha: 1 - wave),
                            ),
                          ),
                          child: const SizedBox.square(dimension: 22),
                        ),
                      ),
                      Transform.scale(
                        scale: .65 + .35 * pop,
                        child: const Icon(
                          Icons.check_circle,
                          color: mint,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Transform.translate(
                      offset: Offset(0, 6 * (1 - pop)),
                      child: child,
                    ),
                  ),
                ],
              ),
            );
          },
          child: const Text(
            'Paid',
            style: TextStyle(color: mint, fontWeight: FontWeight.w600),
          ),
        ),
      );
    }
    return FadeTransition(
      opacity: _entrance.drive(CurveTween(curve: Curves.easeOutCubic)),
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: Colors.transparent,
          disabledBackgroundColor: Colors.transparent,
          foregroundColor: mint,
          disabledForegroundColor: mint,
          iconColor: mint,
          disabledIconColor: mint,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 44),
          shape: const StadiumBorder(),
        ),
        onPressed: widget.onPay == null || _motion.isAnimating
            ? null
            : () => widget.onPay!(widget.id, _showPaid),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.task_alt_rounded, size: 18),
            SizedBox(width: 6),
            Flexible(
              child: Text(
                'Mark paid',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
