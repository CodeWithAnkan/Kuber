import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import 'carbon.dart';
import 'ledger.dart';
import 'dashboard.dart';

class ExpenseCalendar extends StatefulWidget {
  const ExpenseCalendar({
    super.key,
    required this.selected,
    required this.requested,
    this.retry,
    required this.summary,
    required this.change,
    required this.log,
    required this.pay,
  });
  final DateTime selected, requested;
  final VoidCallback? retry;
  final LedgerMonth summary;
  final ValueChanged<DateTime> change;
  final VoidCallback log;
  final PayBill? pay;

  @override
  State<ExpenseCalendar> createState() => _ExpenseCalendarState();
}

class _ExpenseCalendarState extends State<ExpenseCalendar> {
  final _rows = PaymentRows();
  double _direction = 1;

  @override
  void didUpdateWidget(ExpenseCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected) {
      _direction = widget.selected.isAfter(oldWidget.selected) ? 1 : -1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    final summary = widget.summary;
    final change = widget.change;
    final requested = widget.requested;
    void moveMonth(int offset) {
      final target = DateTime(requested.year, requested.month + offset);
      final today = DateTime.now();
      change(
        DateUtils.isSameMonth(target, today)
            ? DateUtils.dateOnly(today)
            : target,
      );
    }

    final waiting = requested != selected;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 350);
    Widget transition(Object value, Widget child) =>
        _CalendarTransition(value: value, direction: _direction, child: child);
    final month = DateTime(selected.year, selected.month);
    final first = month.weekday % 7;
    final days = DateTime(month.year, month.month + 1, 0).day;
    final weeks = (first + days + 6) ~/ 7;
    final slot = first + selected.day - 1;
    final daily = <String, int>{};
    for (final expense in summary.expenses) {
      daily[expense.date] = (daily[expense.date] ?? 0) + expense.paise;
    }
    final pendingDates = {
      for (final bill in summary.bills)
        if (bill.paidOn == null && bill.due != null) bill.due!,
    };
    final totals = List.generate(
      days,
      (i) => daily[day(DateTime(month.year, month.month, i + 1))] ?? 0,
    );
    final peak = totals.reduce((a, b) => a > b ? a : b);
    final selectedDay = day(selected);
    final entries = summary.expenses
        .where((e) => e.date == selectedDay)
        .toList();
    final dayTotal = sumOf(entries);
    final due = summary.bills.where(
      (b) => b.paidOn == null && b.due == selectedDay,
    );
    final canLog = !selected.isAfter(DateTime.now());
    Widget dot(Color color) => Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
        boxShadow: glow,
      ),
    );
    return ListView(
      padding: inset,
      children: [
        Glass(
          radius: 40,
          padding: 0,
          child: Row(
            children: [
              IconButton(
                tooltip: 'Previous month',
                onPressed: () => moveMonth(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: transition(
                  month,
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      MaterialLocalizations.of(context).formatMonthYear(month),
                      style: heading.copyWith(fontSize: 22),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 90,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: TweenAnimationBuilder<int>(
                    tween: IntTween(begin: summary.spent, end: summary.spent),
                    duration: duration,
                    builder: (_, amount, _) => BadgeText(money(amount)),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Next month',
                onPressed: () => moveMonth(1),
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Glass(
          padding: 12,
          child: Column(
            children: [
              Row(
                children: [
                  for (final d in [
                    'Sun',
                    'Mon',
                    'Tue',
                    'Wed',
                    'Thu',
                    'Fri',
                    'Sat',
                  ])
                    Expanded(
                      child: Center(child: Text(d, style: caption)),
                    ),
                ],
              ),
              const SizedBox(height: 9),
              transition(
                month,
                IgnorePointer(
                  ignoring: waiting,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: IgnorePointer(
                          child: AnimatedAlign(
                            duration: MediaQuery.disableAnimationsOf(context)
                                ? Duration.zero
                                : const Duration(milliseconds: 240),
                            curve: Curves.easeOutCubic,
                            alignment: AlignmentDirectional(
                              (slot % 7) / 3 - 1,
                              2 * (slot ~/ 7) / (weeks - 1) - 1,
                            ),
                            child: FractionallySizedBox(
                              widthFactor: 1 / 7,
                              child: Container(
                                key: const Key('calendar-selection'),
                                height: 46,
                                margin: const EdgeInsets.symmetric(
                                  vertical: 2,
                                  horizontal: 1,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(color: Colors.white54),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x42ffffff),
                                      blurRadius: 12,
                                      blurStyle: BlurStyle.outer,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Column(
                        children: [
                          for (var w = 0; w < weeks; w++)
                            Row(
                              children: [
                                for (var j = 0; j < 7; j++)
                                  Expanded(
                                    child: Builder(
                                      builder: (context) {
                                        final i = w * 7 + j - first;
                                        if (i < 0 || i >= days)
                                          return const SizedBox(height: 49);
                                        final active = i + 1 == selected.day;
                                        final ratio = peak == 0
                                            ? 0
                                            : totals[i] / peak;
                                        final date = DateTime(
                                          month.year,
                                          month.month,
                                          i + 1,
                                        );
                                        final pending = pendingDates.contains(
                                          day(date),
                                        );
                                        return Semantics(
                                          selected: active,
                                          button: true,
                                          label: MaterialLocalizations.of(
                                            context,
                                          ).formatFullDate(date),
                                          child: InkWell(
                                            onTap: () => change(date),
                                            borderRadius: BorderRadius.circular(
                                              11,
                                            ),
                                            splashFactory:
                                                NoSplash.splashFactory,
                                            highlightColor: Colors.transparent,
                                            child: SizedBox(
                                              height: 50,
                                              child: Column(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  Text(
                                                    '${i + 1}',
                                                    style: const TextStyle(
                                                      color: ice,
                                                      fontSize: 15,
                                                    ),
                                                  ),
                                                  const SizedBox(height: 4),
                                                  SizedBox(
                                                    height: 7,
                                                    child: Row(
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      children: [
                                                        if (ratio > 0)
                                                          dot(
                                                            ratio > .66
                                                                ? ice
                                                                : ratio > .33
                                                                ? Colors.white70
                                                                : silver,
                                                          ),
                                                        if (pending)
                                                          const Icon(
                                                            Icons
                                                                .circle_outlined,
                                                            size: 8,
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(color: edge, height: 26),
              Wrap(
                alignment: WrapAlignment.spaceAround,
                spacing: 10,
                runSpacing: 8,
                children: [
                  for (final (color, label) in [
                    (silver, 'Low'),
                    (Colors.white70, 'Moderate'),
                    (ice, 'High Spend'),
                  ])
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        dot(color),
                        const SizedBox(width: 6),
                        Text(label, style: caption),
                      ],
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (widget.retry != null)
          TextButton(
            onPressed: widget.retry,
            child: const Text('Retry loading month'),
          ),
        IgnorePointer(
          ignoring: waiting,
          child: Glass(
            padding: 16,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: TweenAnimationBuilder<int>(
                                duration: duration,
                                tween: IntTween(begin: dayTotal, end: dayTotal),
                                builder: (_, amount, _) => Text(
                                  '${money(amount)} total',
                                  style: heading.copyWith(
                                    fontSize: 22,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 5),
                            DefaultTextStyle(
                              style: caption.copyWith(
                                fontSize: 12,
                                height: 1.35,
                              ),
                              child: Wrap(
                                spacing: 5,
                                children: [
                                  Text(
                                    shortDate(selected),
                                    style: const TextStyle(color: ice),
                                  ),
                                  const Text('·'),
                                  Text(
                                    '${entries.length} ${entries.length == 1 ? 'transaction' : 'transactions'} logged',
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (canLog) ...[
                        const SizedBox(width: 16),
                        FilledButton(
                          onPressed: widget.log,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(72, 48),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(15),
                            ),
                            textStyle: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: const Text('+  Log'),
                        ),
                      ],
                    ],
                  ),
                ),
                transition(
                  selected,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (entries.isNotEmpty) const SizedBox(height: 16),
                      ..._rows.build(
                        scope: day(selected),
                        summary: summary,
                        entries: entries,
                        bills: due,
                        expense: (entry) => _DayTransaction(entry),
                        bill: (bill) => Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: BillLine(
                            bill,
                            onPay: widget.pay,
                            schedule: summary.activeSchedules[bill.scheduleId],
                          ),
                        ),
                      ),
                      if (entries.isEmpty && due.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 20),
                          child: Text(
                            'No expenses or bills due on this day.',
                            style: caption,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CalendarTransition extends StatelessWidget {
  const _CalendarTransition({
    required this.value,
    required this.direction,
    required this.child,
  });
  final Object value;
  final double direction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    const duration = Duration(milliseconds: 320);
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeInOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeInOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          clipBehavior: Clip.none,
          children: [
            for (final old in previous)
              Positioned(
                key: old.key,
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(child: ExcludeSemantics(child: old)),
              ),
            ?current,
          ],
        ),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: AnimatedBuilder(
            animation: animation,
            child: child,
            builder: (_, content) => FractionalTranslation(
              translation: Offset(
                (animation.status == AnimationStatus.reverse ? -1 : 1) *
                    direction *
                    .12 *
                    (1 - animation.value),
                0,
              ),
              child: content,
            ),
          ),
        ),
        child: KeyedSubtree(key: ValueKey(value), child: child),
      ),
    );
  }
}

class _DayTransaction extends StatelessWidget {
  const _DayTransaction(this.entry);

  final Expense entry;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const Divider(height: 1, color: edge),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(
            children: [
              TileIcon(iconForTags(entry.tags), size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: Text(
                            entry.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: heading.copyWith(fontSize: 15),
                          ),
                        ),
                        const SizedBox(width: 14),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 104),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '-${money(entry.paise)}',
                              style: heading.copyWith(fontSize: 15),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(expenseCaption(entry), style: caption),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

typedef LimitInput = ({String category, int paise});
Future<LimitInput?> askLimit(
  BuildContext context,
  LedgerMonth data, {
  String? category,
}) async {
  final form = GlobalKey<FormState>();
  var name = category ?? '';
  final existing = data.limits[category];
  var value = existing == null ? '' : money(existing.paise).substring(1);
  int? amount() => parsePaise(value, allowZero: true);
  var resets = 0;
  return showDialog<LimitInput>(
    context: context,
    builder: (ctx) => LedgerDialog(
      title: existing == null ? 'Set category limit' : 'Edit limit',
      content: Form(
        key: form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              initialValue: name,
              enabled: category == null,
              decoration: const InputDecoration(labelText: 'Category'),
              onChanged: (s) => name = s.trim().toLowerCase(),
              validator: (_) => name.isEmpty || name.contains(',')
                  ? 'Enter one category'
                  : null,
            ),
            const SizedBox(height: 10),
            const Text(
              'Expenses count toward their first tag.',
              style: caption,
            ),
            const SizedBox(height: 16),
            StatefulBuilder(
              builder: (context, update) => Column(
                children: [
                  RupeeField(
                    key: ValueKey(resets),
                    initialValue: value,
                    label: 'Monthly limit',
                    helperText: 'Save ₹0 to clear this month’s limit.',
                    onChanged: (s) => value = s,
                    validator: (_) {
                      if (amount() == null) return 'Enter a valid amount';
                      if (amount() == 0 && !data.limits.containsKey(name)) {
                        return 'No limit to clear for this category';
                      }
                      return null;
                    },
                  ),
                  if (existing != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () => update(() {
                          value = '0';
                          resets++;
                        }),
                        icon: const Icon(Icons.restart_alt_rounded, size: 18),
                        label: const Text('Reset to ₹0'),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: FormActions(
        onSave: () {
          if (form.currentState!.validate()) {
            Navigator.pop(ctx, (category: name, paise: amount()!));
          }
        },
      ),
    ),
  );
}

class Budgets extends StatefulWidget {
  const Budgets({
    super.key,
    required this.summary,
    required this.budget,
    required this.limit,
    required this.history,
  });
  final LedgerMonth summary;
  final VoidCallback budget, history;
  final ValueChanged<String?> limit;
  @override
  State<Budgets> createState() => _BudgetsState();
}

enum _LimitFilter {
  all('All'),
  near('Near Limit'),
  onTrack('On Track');

  const _LimitFilter(this.label);
  final String label;
}

class _BudgetsState extends State<Budgets> {
  var filter = _LimitFilter.all;
  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    final max = summary.budget;
    final now = DateTime.now();
    final remaining = DateTime(now.year, now.month + 1, 0).day - now.day;
    final used = byCategory(summary.expenses);
    final ratio = max == null ? 0.0 : summary.spent / max;
    double usage(String key) {
      final cap = summary.limits[key]?.paise;
      return cap == null ? -1 : (used[key] ?? 0) / cap;
    }

    final keys =
        {...summary.limits.keys, ...used.keys}.where((key) {
          if (filter == _LimitFilter.all) return true;
          final fraction = usage(key);
          return filter == _LimitFilter.near
              ? fraction >= .8
              : fraction >= 0 && fraction < .8;
        }).toList()..sort((a, b) {
          final order = usage(b).compareTo(usage(a));
          return order == 0 ? a.compareTo(b) : order;
        });
    return ListView(
      padding: inset,
      children: [
        Glass(
          bright: true,
          onTap: widget.budget,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text('Monthly Overview', style: caption),
                  ),
                  BadgeText(
                    max == null
                        ? 'Set budget'
                        : '${(ratio * 100).round()}% used',
                  ),
                ],
              ),
              const SizedBox(height: 8),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      money(summary.spent),
                      style: heading.copyWith(fontSize: 34),
                    ),
                    if (max != null)
                      Text(
                        '    of ${money(max)}',
                        style: caption.copyWith(fontSize: 16),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 15),
              Meter(ratio),
              const SizedBox(height: 13),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    Text('$remaining days left in cycle', style: caption),
                    if (max != null)
                      Text(
                        '${money((max - summary.spent).abs())} ${ratio > 1 ? "over budget" : "remaining"}',
                        style: heading.copyWith(fontSize: 14),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        Row(
          children: [
            Expanded(
              child: Text('Categories', style: heading.copyWith(fontSize: 23)),
            ),
            Text(
              '${summary.limits.length} active limit${summary.limits.length == 1 ? "" : "s"}',
              style: caption,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final option in _LimitFilter.values)
              DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.rectangle,
                  borderRadius: BorderRadius.circular(30),
                  boxShadow: filter == option
                      ? const [BoxShadow(color: Colors.white24, blurRadius: 14)]
                      : null,
                ),
                child: Semantics(
                  selected: filter == option,
                  child: TextButton(
                    onPressed: () {
                      if (filter == option) return;
                      HapticFeedback.selectionClick();
                      setState(() => filter = option);
                    },
                    style: TextButton.styleFrom(
                      backgroundColor: filter == option
                          ? ice
                          : const Color(0xff202124),
                      foregroundColor: filter == option ? coal : silver,
                      side: const BorderSide(color: edge),
                      minimumSize: const Size(0, 38),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 15),
                      textStyle: Theme.of(context).textTheme.labelLarge!
                          .copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    child: Text(option.label),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        if (keys.isEmpty && filter != _LimitFilter.all)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Text(
              'No categories match this filter.',
              style: caption,
              textAlign: TextAlign.center,
            ),
          ),
        LayoutBuilder(
          builder: (context, bounds) {
            final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
            final columns = bounds.maxWidth >= 290 && scale <= 1.3 ? 2 : 1;
            final width = (bounds.maxWidth - (columns - 1) * 12) / columns;
            final height = 184 + (scale - 1).clamp(0.0, 4.0) * 98;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final key in keys)
                  SizedBox(
                    key: ValueKey(key),
                    width: width,
                    height: height,
                    child: _CategoryCard(
                      name: key,
                      spent: used[key] ?? 0,
                      limit: summary.limits[key]?.paise,
                      onTap: () => widget.limit(key),
                    ),
                  ),
                if (filter == _LimitFilter.all)
                  SizedBox(
                    width: width,
                    height: height,
                    child: Material(
                      color: const Color(0x0affffff),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(15),
                        side: const BorderSide(color: edge),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        splashFactory: NoSplash.splashFactory,
                        highlightColor: Colors.transparent,
                        onTap: () => widget.limit(null),
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            CircleAvatar(
                              radius: 19,
                              backgroundColor: Color(0x18ffffff),
                              child: Icon(Icons.add, color: silver),
                            ),
                            SizedBox(height: 10),
                            Text(
                              'Add Category',
                              style: caption,
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        TextButton.icon(
          onPressed: widget.history,
          icon: const Icon(Icons.history),
          label: const Text('Payment history'),
        ),
      ],
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.name,
    required this.spent,
    required this.limit,
    required this.onTap,
  });
  final String name;
  final int spent;
  final int? limit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cap = limit;
    final ratio = cap == null ? 0.0 : spent / cap;
    final near = ratio >= .8;
    final accent = near ? ice : silver;
    final status = cap == null
        ? 'Set limit'
        : '${money((cap - spent).abs())} ${spent > cap ? "over" : "left"}';
    return Glass(
      padding: 0,
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: ratio),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 350),
          curve: Curves.easeOutCubic,
          builder: (context, progress, _) => Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(13, 14, 13, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          TileIcon(categoryIcon(name), size: 36),
                          if (cap != null)
                            SizedBox.square(
                              dimension: 36,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  Positioned.fill(
                                    child: CircularProgressIndicator(
                                      value: progress.clamp(0, 1),
                                      strokeWidth: 3,
                                      strokeCap: StrokeCap.round,
                                      backgroundColor: edge,
                                      color: accent,
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        '${(progress * 100).round()}%',
                                        style: heading.copyWith(
                                          fontSize: 11,
                                          color: accent,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        titleCase(name),
                        style: heading.copyWith(fontSize: 15),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              money(spent),
                              style: heading.copyWith(fontSize: 21),
                            ),
                            if (cap != null)
                              Text(' / ${money(cap)}', style: caption),
                          ],
                        ),
                      ),
                      const Spacer(),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          children: [
                            if (near) ...[
                              const DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: ice,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.white54,
                                      blurRadius: 7,
                                    ),
                                  ],
                                ),
                                child: SizedBox.square(dimension: 6),
                              ),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              status,
                              style: caption.copyWith(
                                color: accent,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              LinearProgressIndicator(
                value: progress.clamp(0, 1),
                minHeight: 4,
                color: accent,
                backgroundColor: edge,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
