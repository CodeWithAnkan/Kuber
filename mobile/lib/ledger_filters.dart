part of 'ledger_search.dart';

enum DateField { displayed, payment, invoice, due }

class LedgerFilters {
  final kinds = <String>{};
  final tags = <String>{};
  final names = <String>{};
  DateField field = DateField.displayed;
  DateTimeRange? range;
  int? min, max;
  String? due, repeat, receipt;
  bool untagged = false;

  LedgerFilters copy() => LedgerFilters()
    ..kinds.addAll(kinds)
    ..names.addAll(names)
    ..tags.addAll(tags)
    ..field = field
    ..range = range
    ..min = min
    ..max = max
    ..due = due
    ..repeat = repeat
    ..receipt = receipt
    ..untagged = untagged;

  List<String> get labels => [
    ...kinds,
    ...names,
    ...tags.map(titleCase),
    if (untagged) 'Untagged',
    if (range != null)
      '${_fields[field]} · ${day(range!.start)} – ${day(range!.end)}',
    if (min != null) 'From ${money(min!)}',
    if (max != null) 'Up to ${money(max!)}',
    ?due,
    ?repeat,
    ?receipt,
  ];

  bool accepts(LedgerRow row, DateTime today) {
    if (kinds.isNotEmpty && !kinds.contains(row.kind)) return false;
    if (names.isNotEmpty && !names.contains(row.name)) return false;
    if ((tags.isNotEmpty || untagged) &&
        !(untagged && row.tags.isEmpty) &&
        !row.tags.any(tags.contains))
      return false;
    if (min != null && row.paise < min! || max != null && row.paise > max!)
      return false;
    if (range != null) {
      final date = switch (field) {
        DateField.displayed => row.date,
        DateField.payment => row.paid,
        DateField.invoice => row.invoice,
        DateField.due => row.due,
      };
      if (date == null ||
          date.isEmpty ||
          date.compareTo(day(range!.start)) < 0 ||
          date.compareTo(day(range!.end)) > 0)
        return false;
    }
    if (due != null) {
      if (row.expense) return false;
      if (due == 'No due date') {
        if (row.due != null) return false;
      } else if (due == 'No invoice date') {
        if (row.invoice != null) return false;
      } else {
        if (row.paid != null || row.due == null) return false;
        final comparison = row.due!.compareTo(day(today));
        if (due == 'Overdue' && comparison >= 0 ||
            due == 'Due today' && comparison != 0)
          return false;
        if (due == 'Next 7 days' &&
            (comparison <= 0 ||
                row.due!.compareTo(
                      day(DateTime(today.year, today.month, today.day + 7)),
                    ) >
                    0))
          return false;
      }
    }
    if (repeat != null &&
        (row.expense ||
            !switch (repeat) {
              'Monthly' => row.months == 1,
              'Yearly' => row.months == 12,
              'Recurring' => row.months != null,
              _ => row.months == null,
            }))
      return false;
    if (receipt != null &&
        (row.expense ||
            !switch (receipt) {
              'Attached' => row.receipt != null,
              'No receipt' => row.receipt == null,
              _ => row.receipt == receipt,
            }))
      return false;
    return true;
  }
}

const _fields = {
  DateField.displayed: 'Displayed date',
  DateField.payment: 'Payment or expense date',
  DateField.invoice: 'Invoice date',
  DateField.due: 'Due date',
};

class _FiltersPage extends StatefulWidget {
  const _FiltersPage(this.rows, this.query, this.initial);
  final List<LedgerRow> rows;
  final String query;
  final LedgerFilters initial;
  @override
  State<_FiltersPage> createState() => _FiltersPageState();
}

class _FiltersPageState extends State<_FiltersPage> {
  late LedgerFilters draft = widget.initial.copy();
  late final names = widget.rows.map((r) => r.name).toSet().toList()..sort();
  late final tags = widget.rows.expand((r) => r.tags).toSet().toList()..sort();
  String price(int? value) => value == null ? '' : money(value).substring(1);
  late final low = TextEditingController(text: price(draft.min));
  late final high = TextEditingController(text: price(draft.max));
  @override
  void dispose() {
    low.dispose();
    high.dispose();
    super.dispose();
  }

  void toggle(Set<String> values, String value) {
    setState(() {
      if (!values.add(value)) values.remove(value);
    });
  }

  Future<void> choose(
    String title,
    List<String> options,
    Set<String> selected,
  ) async {
    var query = '';
    final picked = Set.of(selected);
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          final visible = options
              .where((s) => s.toLowerCase().contains(query))
              .toList();
          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              MediaQuery.viewInsetsOf(ctx).bottom + 12,
            ),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    decoration: InputDecoration(
                      hintText: 'Search $title',
                      prefixIcon: const Icon(Icons.search),
                    ),
                    onChanged: (s) =>
                        update(() => query = s.trim().toLowerCase()),
                  ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: visible.length,
                      itemBuilder: (_, i) {
                        final item = visible[i];
                        return CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            item,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          value: picked.contains(item),
                          onChanged: (v) => update(() {
                            if (!picked.add(item)) picked.remove(item);
                          }),
                        );
                      },
                    ),
                  ),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => update(picked.clear),
                        child: const Text('Clear'),
                      ),
                      const Spacer(),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, picked),
                        child: Text('Done (${picked.length})'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (mounted && result != null)
      setState(() {
        selected
          ..clear()
          ..addAll(result);
      });
  }

  Future<void> dates() async {
    final result = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200, 12, 31),
      initialDateRange: draft.range,
      saveText: 'Apply',
    );
    if (mounted && result != null) setState(() => draft.range = result);
  }

  Widget section(String title, Widget child) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: heading.copyWith(fontSize: 16)),
        const SizedBox(height: 10),
        child,
      ],
    ),
  );
  Widget chips(
    Iterable<String> options,
    bool Function(String) active,
    ValueChanged<String> tap,
  ) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final text in options)
        FilterChip(
          label: Text(text),
          selected: active(text),
          showCheckmark: false,
          selectedColor: ice,
          labelStyle: TextStyle(color: active(text) ? coal : ice),
          onSelected: (_) => tap(text),
        ),
    ],
  );

  Widget selector(String label, List<String> options, Set<String> selected) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: Text(
          selected.isEmpty ? 'Any' : selected.join(', '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: caption,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => choose(label.toLowerCase(), options, selected),
      );

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final presets = <String, DateTimeRange>{
      'Today': DateTimeRange(start: today, end: today),
      'Last 7 days': DateTimeRange(
        start: DateTime(today.year, today.month, today.day - 6),
        end: today,
      ),
      'This month': DateTimeRange(
        start: DateTime(today.year, today.month),
        end: DateTime(today.year, today.month + 1, 0),
      ),
      'Last month': DateTimeRange(
        start: DateTime(today.year, today.month - 1),
        end: DateTime(today.year, today.month, 0),
      ),
      'This year': DateTimeRange(
        start: DateTime(today.year),
        end: DateTime(today.year, 12, 31),
      ),
    };
    int? amount(String raw) =>
        RegExp(r'^0+(\.0{1,2})?$').hasMatch(raw.trim()) ? 0 : parsePaise(raw);
    draft.min = amount(low.text);
    draft.max = amount(high.text);
    final error =
        low.text.trim().isNotEmpty && draft.min == null ||
            high.text.trim().isNotEmpty && draft.max == null
        ? 'Enter rupees with up to two decimal places.'
        : draft.max != null && (draft.min ?? 0) > draft.max!
        ? 'Minimum exceeds maximum.'
        : null;
    final count = filterLedger(
      widget.rows,
      widget.query,
      filters: draft,
    ).length;
    Widget input(String label, TextEditingController controller) => Expanded(
      child: TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, prefixText: '₹ '),
        onChanged: (_) => setState(() {}),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Filters'),
        actions: [
          TextButton(
            onPressed: () => setState(() {
              draft = LedgerFilters();
              low.clear();
              high.clear();
            }),
            child: const Text('Reset'),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                children: [
                  section(
                    'Record type',
                    chips(
                      ['Expense', 'Bill paid', 'Unpaid bill'],
                      draft.kinds.contains,
                      (s) => toggle(draft.kinds, s),
                    ),
                  ),
                  section(
                    'Date',
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DropdownButton<DateField>(
                          isExpanded: true,
                          value: draft.field,
                          items: [
                            for (final pair in _fields.entries)
                              DropdownMenuItem(
                                value: pair.key,
                                child: Text(pair.value),
                              ),
                          ],
                          onChanged: (v) => setState(() => draft.field = v!),
                        ),
                        chips(
                          presets.keys,
                          (s) => draft.range == presets[s],
                          (s) => setState(
                            () => draft.range = draft.range == presets[s]
                                ? null
                                : presets[s],
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: TextButton.icon(
                                onPressed: dates,
                                icon: const Icon(Icons.date_range),
                                label: Text(
                                  draft.range == null
                                      ? 'Custom date range'
                                      : '${day(draft.range!.start)} – ${day(draft.range!.end)}',
                                ),
                              ),
                            ),
                            if (draft.range != null)
                              IconButton(
                                tooltip: 'Clear dates',
                                onPressed: () =>
                                    setState(() => draft.range = null),
                                icon: const Icon(Icons.close),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  section(
                    'Amount',
                    Column(
                      children: [
                        Row(
                          children: [
                            input('Minimum', low),
                            const SizedBox(width: 12),
                            input('Maximum', high),
                          ],
                        ),
                        if (error != null)
                          Text(
                            error,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Glass(
                    padding: 12,
                    child: Column(
                      children: [
                        selector('Vendors or names', names, draft.names),
                        const Divider(color: edge),
                        selector('Tags', tags, draft.tags),
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Untagged'),
                          value: draft.untagged,
                          onChanged: (v) => setState(() => draft.untagged = v!),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  section(
                    'Bill dates',
                    chips(
                      [
                        'Overdue',
                        'Due today',
                        'Next 7 days',
                        'No due date',
                        'No invoice date',
                      ],
                      (s) => draft.due == s,
                      (s) =>
                          setState(() => draft.due = draft.due == s ? null : s),
                    ),
                  ),
                  section(
                    'Bill schedule',
                    chips(
                      ['One-time', 'Recurring', 'Monthly', 'Yearly'],
                      (s) => draft.repeat == s,
                      (s) => setState(
                        () => draft.repeat = draft.repeat == s ? null : s,
                      ),
                    ),
                  ),
                  section(
                    'Bill receipt',
                    chips(
                      ['Attached', 'Photo', 'PDF', 'No receipt'],
                      (s) => draft.receipt == s,
                      (s) => setState(
                        () => draft.receipt = draft.receipt == s ? null : s,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: error == null
                      ? () {
                          FocusManager.instance.primaryFocus?.unfocus();
                          Navigator.pop(context, draft);
                        }
                      : null,
                  child: Text(
                    'Show $count ${count == 1 ? "result" : "results"}',
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
