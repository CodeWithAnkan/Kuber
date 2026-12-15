import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'carbon.dart';
import 'ledger.dart';
import 'spending_share.dart';

const tones = [ice, Color(0xffd1d5db), Color(0xff9ca3af), Color(0xff596372)];
const periods = ['Week', 'Month', 'Year'];
const _motion = Duration(milliseconds: 420);

class Analytics extends StatefulWidget {
  const Analytics({super.key, required this.ledger, required this.summary});
  final Ledger ledger;
  final LedgerMonth summary;
  @override
  State<Analytics> createState() => AnalyticsState();
}

class AnalyticsState extends State<Analytics> {
  int period = 1, selected = 1;
  List<Expense>? _rows;
  bool _failed = false;
  String? _expandedCategory;
  final _order = <String>[];
  late DateTime start, end;
  late Future<List<Expense>> query;
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void didUpdateWidget(Analytics old) {
    super.didUpdateWidget(old);
    if (widget.summary != old.summary) load();
  }

  void load() {
    _failed = false;
    _fetch();
  }

  Future<void> _fetch() async {
    final requested = selected;
    final n = DateTime.now();
    final from = switch (requested) {
      0 => DateTime(n.year, n.month, n.day - n.weekday + 1),
      1 => DateTime(n.year, n.month),
      _ => DateTime(n.year),
    };
    final prior = switch (requested) {
      0 => DateTime(from.year, from.month, from.day - 7),
      1 => DateTime(n.year, n.month - 1),
      _ => DateTime(n.year - 1),
    };
    final until = switch (requested) {
      0 => DateTime(from.year, from.month, from.day + 7),
      1 => DateTime(n.year, n.month + 1),
      _ => DateTime(n.year + 1),
    };
    final pending = query = widget.ledger.expensesBetween(prior, until);
    try {
      final rows = await pending;
      if (!mounted || pending != query) return;
      // Commit the dates and rows together. Keep the old charts while loading.
      setState(() {
        if (_rows == null || period != requested || start != from)
          _expandedCategory = null;
        period = requested;
        start = from;
        end = until;
        _rows = rows;
        final groups = breakdown(rows).groups;
        _updateOrder(groups);
        if (_expandedCategory != null &&
            !groups.take(5).any((g) => g.key == _expandedCategory)) {
          _expandedCategory = null;
        }
      });
    } catch (_) {
      if (!mounted || pending != query) return;
      setState(() => _failed = true);
    }
  }

  // Preserve clockwise order even if two categories exchange ranks.
  void _updateOrder(List<MapEntry<String, int>> groups) {
    final names = ringGroups(groups).map((e) => e.key).toSet();
    _order.addAll(names.difference(_order.toSet()));
  }

  List<int> series(List<Expense> entries) {
    final values = List.filled([7, 4, 12][period], 0);
    for (final e in entries) {
      final d = DateTime.parse(e.date);
      final index = switch (period) {
        0 => d.weekday - 1,
        1 => math.min(3, (d.day - 1) ~/ 7),
        _ => d.month - 1,
      };
      values[index] += e.paise;
    }
    return values;
  }

  String get range =>
      '${shortDate(start)} – ${shortDate(DateTime(end.year, end.month, end.day - 1))}, ${start.year}';

  ({List<Expense> current, List<MapEntry<String, int>> groups, int total})
  breakdown(List<Expense> all) {
    final current = all
        .where((e) => e.date.compareTo(day(start)) >= 0)
        .toList();
    final groups = byCategory(current).entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return (current: current, groups: groups, total: sumOf(current));
  }

  Future<List<Expense>?> _activeRows() async {
    final pending = query;
    try {
      final rows = await pending;
      return mounted && pending == query ? rows : null;
    } catch (_) {
      // The body already offers Retry for this query.
      return null;
    }
  }

  Widget _summaryCard(List<MapEntry<String, int>> top, int total) {
    final budget = period == 1 ? widget.summary.budget : null;
    return Glass(
      padding: 16,
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Total ${periods[period]}ly Spending',
                      style: caption.copyWith(color: ice),
                    ),
                    Text(range, style: caption),
                  ],
                ),
              ),
              if (budget != null)
                BadgeText(total <= budget ? '● On Track' : '● Over budget'),
            ],
          ),
          _SpendingRing(
            order: _order,
            groups: top.toList()
              ..sort(
                (a, b) =>
                    _order.indexOf(a.key).compareTo(_order.indexOf(b.key)),
              ),
            total: total,
            budget: budget,
          ),
        ],
      ),
    );
  }

  bool _sharing = false;

  Future<void> shareSummary() async {
    if (_sharing) return;
    _sharing = true;
    try {
      final format = await chooseShareFormat(context);
      if (format == null || !mounted) return;
      final all = await _activeRows();
      if (!mounted || all == null) return;
      final (:groups, :total, current: _) = breakdown(all);
      final title = '${periods[period]}ly spending';
      final Object payload = switch (format) {
        ShareFormat.text => [
          'Kuber • $title',
          range,
          'Spent: ${money(total)}',
          for (final e in groups) '${titleCase(e.key)}: ${money(e.value)}',
        ].join('\n'),
        ShareFormat.image => await spendingPng(
          context,
          _summaryCard(ringGroups(groups), total),
        ),
      };
      if (!mounted) return;
      await const MethodChannel('kuberai/documents')
          .invokeMethod<void>('shareSummary', payload);
    } on MissingPluginException {
      _shareError(
        'Sharing needs an updated Android build. Rebuild and install the app.',
      );
    } on PlatformException catch (error) {
      _shareError(
        error.code == 'share'
            ? error.message ?? 'Cannot open sharing.'
            : 'Cannot open Android sharing.',
      );
    } catch (error) {
      debugPrint('Summary export failed: ${error.runtimeType}');
      _shareError('Could not create the chart image.');
    } finally {
      _sharing = false;
    }
  }

  void _shareError(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _rows;
    if (all == null) {
      return Center(
        child: _failed
            ? TextButton(
                onPressed: () => setState(load),
                child: const Text('Retry analytics'),
              )
            : const CircularProgressIndicator(),
      );
    }
    final (:current, :groups, :total) = breakdown(all);
    final prior = all.where((e) => e.date.compareTo(day(start)) < 0).toList();
    final before = sumOf(prior);
    final top = ringGroups(groups);
    final expandDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 320);
    final visibleCount = math.min(5, groups.length);
    final daily = <String, int>{};
    for (final e in current) {
      daily[e.date] = (daily[e.date] ?? 0) + e.paise;
    }
    final peak = daily.entries.isEmpty
        ? null
        : daily.entries.reduce((a, b) => a.value > b.value ? a : b);
    final now = DateTime.now();
    final elapsed =
        DateTime.utc(
          now.year,
          now.month,
          now.day,
        ).difference(DateTime.utc(start.year, start.month, start.day)).inDays +
        1;
    final span = periods[period].toLowerCase();
    final delta = before == 0
        ? null
        : ((total - before) * 100 / before).round();
    return SingleChildScrollView(
      padding: inset,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _PeriodSelector(selected, (i) {
            if (selected == i) return;
            setState(() => selected = i);
            load();
          }),
          if (_failed)
            TextButton(
              onPressed: () => setState(load),
              child: const Text('Retry analytics'),
            ),
          const SizedBox(height: 16),
          _summaryCard(top, total),
          const SizedBox(height: 16),
          Glass(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Spending Trend', style: heading),
                    ),
                    if (delta != null)
                      Flexible(
                        child: TweenAnimationBuilder<int>(
                          tween: IntTween(begin: delta, end: delta),
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : _motion,
                          curve: Curves.easeInOutCubic,
                          builder: (_, n, _) =>
                              BadgeText('${n > 0 ? "+" : ""}$n% vs last $span'),
                        ),
                      ),
                  ],
                ),
                Text('This $span vs. last $span', style: caption),
                const SizedBox(height: 18),
                SizedBox(
                  height: 122,
                  width: double.infinity,
                  child: TweenAnimationBuilder<List<Offset>>(
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : _motion,
                    curve: Curves.easeInOutCubic,
                    builder: (_, points, _) => CustomPaint(
                      key: const Key('analytics-trend'),
                      painter: _Trend(points),
                    ),
                    tween: _LineTween(
                      _trendPoints(
                        series(current),
                        series(prior),
                        switch (period) {
                          0 => now.weekday,
                          1 => math.min(4, 1 + (now.day - 1) ~/ 7),
                          _ => now.month,
                        },
                      ),
                    ),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final name in [
                      ['M', 'T', 'W', 'T', 'F', 'S', 'S'],
                      ['W1', 'W2', 'W3', 'W4+'],
                      ['Jan', 'Apr', 'Jul', 'Oct', 'Dec'],
                    ][period])
                      Text(name, style: caption),
                  ],
                ),
                const Divider(height: 24, color: edge),
                Wrap(
                  spacing: 20,
                  children: [
                    for (final current in [true, false])
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (current)
                            Container(width: 15, height: 2, color: ice)
                          else
                            for (var i = 0; i < 3; i++)
                              Container(
                                width: 4,
                                height: 2,
                                color: silver,
                                margin: const EdgeInsets.only(right: 2),
                              ),
                          const SizedBox(width: 6),
                          Text(
                            '${current ? "This" : "Last"} $span',
                            style: caption,
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              for (final (icon, label, price) in [
                (
                  Icons.payments_outlined,
                  'Avg. Daily Spend',
                  (total / elapsed).round(),
                ),
                (Icons.bolt_outlined, 'Peak Spend Day', peak?.value ?? 0),
              ]) ...[
                if (icon == Icons.bolt_outlined) const SizedBox(width: 12),
                Expanded(
                  child: Glass(
                    padding: 14,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            TileIcon(icon, size: 32),
                            if (icon == Icons.bolt_outlined && peak != null)
                              Expanded(
                                child: Text(
                                  shortDate(DateTime.parse(peak.key)),
                                  style: caption,
                                  textAlign: TextAlign.end,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 15),
                        Text(label, style: caption),
                        FittedBox(
                          child: _Count(
                            price,
                            style: heading.copyWith(fontSize: 22),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Glass(
            child: Column(
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text('Top Spending Categories', style: heading),
                    ),
                    _Count(
                      groups.length,
                      format: (n) => n > visibleCount
                          ? '$visibleCount of $n'
                          : '$n active',
                      style: caption,
                    ),
                  ],
                ),
                if (groups.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 18),
                    child: Text('No expenses in this period.', style: caption),
                  ),
                for (var i = 0; i < visibleCount; i++)
                  Column(
                    key: ValueKey(groups[i].key),
                    children: [
                      Semantics(
                        button: true,
                        expanded: _expandedCategory == groups[i].key,
                        child: InkWell(
                          splashFactory: NoSplash.splashFactory,
                          highlightColor: Colors.transparent,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _expandedCategory =
                                  _expandedCategory == groups[i].key
                                  ? null
                                  : groups[i].key;
                            });
                          },
                          child: Column(
                            children: [
                              const SizedBox(height: 20),
                              Row(
                                children: [
                                  TileIcon(
                                    categoryIcon(groups[i].key),
                                    size: 36,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          titleCase(groups[i].key),
                                          style: heading.copyWith(fontSize: 16),
                                        ),
                                        _Count(
                                          (groups[i].value * 100 / total)
                                              .round(),
                                          format: (n) => '$n% of total',
                                          style: caption,
                                        ),
                                      ],
                                    ),
                                  ),
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth:
                                          MediaQuery.sizeOf(context).width *
                                          .26,
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: _Count(groups[i].value),
                                    ),
                                  ),
                                  AnimatedRotation(
                                    turns: _expandedCategory == groups[i].key
                                        ? .5
                                        : 0,
                                    duration: expandDuration,
                                    curve: Curves.easeInOutCubic,
                                    child: const Icon(
                                      Icons.expand_more,
                                      color: silver,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 9),
                              TweenAnimationBuilder<double>(
                                tween: Tween(end: groups[i].value / total),
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : _motion,
                                curve: Curves.easeInOutCubic,
                                builder: (_, ratio, _) =>
                                    Meter(ratio, color: tones[i % 4]),
                              ),
                            ],
                          ),
                        ),
                      ),
                      _CategoryDetails(
                        expanded: _expandedCategory == groups[i].key,
                        duration: expandDuration,
                        entries: current.where(
                          (e) => e.category == groups[i].key,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryDetails extends StatelessWidget {
  const _CategoryDetails({
    required this.expanded,
    required this.entries,
    required this.duration,
  });
  final bool expanded;
  final Iterable<Expense> entries;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final details = expanded
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final entry in entries) ...[
                const Divider(height: 24, color: edge),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${entry.billId == null ? "Expense" : "Paid bill"} \u00b7 ${entry.date}',
                            style: caption,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: MediaQuery.sizeOf(context).width * .3,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(money(entry.paise)),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          )
        : const SizedBox.shrink();
    if (duration == Duration.zero) return details;
    return AnimatedSize(
      alignment: Alignment.topCenter,
      duration: duration,
      curve: Curves.easeInOutCubic,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          children: [
            for (final old in previous)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: ExcludeSemantics(child: old),
              ),
            SizedBox(width: double.infinity, child: current),
          ],
        ),
        child: details,
      ),
    );
  }
}

class _SpendingRing extends StatefulWidget {
  const _SpendingRing({
    required this.order,
    required this.groups,
    required this.total,
    this.budget,
  });
  final List<MapEntry<String, int>> groups;
  final List<String> order;
  final int total;
  final int? budget;

  @override
  State<_SpendingRing> createState() => _SpendingRingState();
}

class _SpendingRingState extends State<_SpendingRing> {
  // The ledger route outlives its tabs and is recreated on app launch.
  static const _introKey = Key('analytics-ring-intro-played');
  late final bool _animate;

  @override
  void initState() {
    super.initState();
    final storage = PageStorage.of(context);
    _animate =
        widget.groups.isNotEmpty &&
        storage.readState(context, identifier: _introKey) != true;
    if (_animate) {
      storage.writeState(context, true, identifier: _introKey);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final groups = widget.groups;
      final total = widget.total;
      final budget = widget.budget;
      final diameter = math.min(240.0, bounds.maxWidth * .82);
      final height = diameter + 144;
      final size = Size(bounds.maxWidth, height);
      final parts = groups
          .map((e) => total == 0 ? 0.0 : e.value / total)
          .toList();
      final anchors = <Offset>[];
      var angle = -math.pi / 2;
      for (final part in parts) {
        final middle = angle + math.pi * part;
        anchors.add(Offset(math.cos(middle), math.sin(middle)));
        angle += 2 * math.pi * part;
      }
      // Assign distinct corner positions using the closest segment midpoints.
      const corners = [
        Offset(1, -1),
        Offset(1, 1),
        Offset(-1, 1),
        Offset(-1, -1),
      ];
      var best = <int>[], bestCost = double.infinity;
      void assign(List<int> slots, double cost) {
        if (slots.length == anchors.length) {
          if (cost < bestCost) {
            bestCost = cost;
            best = List.of(slots);
          }
          return;
        }
        for (var slot = 0; slot < 4; slot++) {
          if (!slots.contains(slot)) {
            assign([
              ...slots,
              slot,
            ], cost + (anchors[slots.length] - corners[slot]).distanceSquared);
          }
        }
      }

      assign([], 0);
      final target = <String, _Slice>{
        for (var i = 0; i < groups.length; i++)
          groups[i].key: (
            order: widget.order.indexOf(groups[i].key),
            share: parts[i],
            value: groups[i].value,
            // Follow the sector slightly even when it keeps the same corner.
            corner: Offset.lerp(corners[best[i]], anchors[i], .05)!,
            color: tones[i],
            opacity: 1.0,
          ),
      };
      final animate = _animate && !MediaQuery.disableAnimationsOf(context);
      return TweenAnimationBuilder<_Slices>(
        tween: _SliceTween(target),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : _motion,
        curve: Curves.easeInOutCubic,
        builder: (context, slices, _) => TweenAnimationBuilder<double>(
          tween: Tween(begin: animate ? 0.0 : 1.0, end: 1),
          duration: !animate
              ? Duration.zero
              : const Duration(milliseconds: 850),
          curve: Curves.easeOutCubic,
          builder: (context, progress, _) => SizedBox(
            height: height,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CustomPaint(
                  key: const Key('spending-ring'),
                  size: size,
                  painter: _Ring(slices, diameter, progress),
                ),
                SizedBox(
                  width: diameter * .65,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Spent', style: caption),
                      const SizedBox(height: 6),
                      FittedBox(
                        key: const Key('analytics-total'),
                        fit: BoxFit.scaleDown,
                        child: _Count(
                          total,
                          style: heading.copyWith(fontSize: 28),
                        ),
                      ),
                      if (budget != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          'of ${money(budget)} budget',
                          textAlign: TextAlign.center,
                          style: caption.copyWith(fontSize: 12),
                        ),
                      ],
                    ],
                  ),
                ),
                for (final MapEntry(key: name, value: slice) in slices.entries)
                  Positioned.fill(
                    key: ValueKey(name),
                    top: 16,
                    bottom: 16,
                    child: Align(
                      alignment: Alignment(slice.corner.dx, slice.corner.dy),
                      child: Opacity(
                        opacity: slice.opacity * _labelProgress(progress),
                        child: Transform.translate(
                          offset: Offset(0, (1 - progress) * 10),
                          child: SizedBox(
                            key: ValueKey('ring-label-$name'),
                            width: bounds.maxWidth * .46,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Align(
                                  alignment: Alignment(slice.corner.dx, 0),
                                  child: Text(
                                    '● ${titleCase(name)}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: caption.copyWith(
                                      color: slice.color.computeLuminance() < .2
                                          ? silver
                                          : slice.color,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 3),
                                FittedBox(
                                  alignment: Alignment(slice.corner.dx, 0),
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '${(slice.share * 100).round()}% · ${money(slice.value)}',
                                    style: caption.copyWith(color: ice),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

typedef _Slice = ({
  int order,
  double share,
  int value,
  Offset corner,
  Color color,
  double opacity,
});
typedef _Slices = Map<String, _Slice>;

class _SliceTween extends Tween<_Slices> {
  _SliceTween(_Slices target) : super(begin: target, end: target);

  @override
  _Slices lerp(double t) {
    final result = <String, _Slice>{};
    // Include disappearing slices until they shrink to zero, even on reversal.
    final names = {...begin!.keys, ...end!.keys}.toList();
    int order(String name) => (begin![name] ?? end![name]!).order;
    names.sort((a, b) => order(a).compareTo(order(b)));
    for (final name in names) {
      final a = begin![name], b = end![name];
      final anchor = a ?? b!;
      result[name] = (
        order: anchor.order,
        share: _mix(a?.share ?? 0, b?.share ?? 0, t),
        value: _mix(a?.value ?? 0, b?.value ?? 0, t).round(),
        corner: Offset.lerp(
          a?.corner ?? anchor.corner,
          b?.corner ?? anchor.corner,
          t,
        )!,
        color: Color.lerp(
          a?.color ?? anchor.color,
          b?.color ?? anchor.color,
          t,
        )!,
        opacity: _mix(a?.opacity ?? 0, b?.opacity ?? 0, t),
      );
    }
    return result;
  }
}

double _mix(num a, num b, double t) => a + (b - a) * t;

double _labelProgress(double t) =>
    t >= 1 ? 1 : ((t - .55) / .45).clamp(0.0, 1.0);

class _Ring extends CustomPainter {
  _Ring(this.slices, this.diameter, this.progress);
  final _Slices slices;
  final double diameter, progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = diameter * .44;
    final circle = Rect.fromCircle(center: center, radius: radius);
    final brush = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = diameter * .09;
    final filled = slices.values.fold<double>(0, (v, s) => v + s.share);
    if (filled < .99999) canvas.drawCircle(center, radius, brush..color = edge);
    var angle = -math.pi / 2;
    var consumed = 0.0;
    final labelProgress = _labelProgress(progress);
    for (final slice in slices.values) {
      final sweep = 2 * math.pi * slice.share;
      final visible =
          (progress - consumed).clamp(0.0, slice.share) * 2 * math.pi;
      if (visible > 0)
        canvas.drawArc(
          circle,
          angle,
          visible,
          false,
          brush..color = slice.color,
        );
      final middle = angle + sweep / 2;
      final start =
          center +
          Offset(math.cos(middle), math.sin(middle)) *
              (radius + diameter * .045);
      final finish =
          center +
          Offset(
            slice.corner.dx * (center.dx - 8),
            slice.corner.dy * (center.dy - 64),
          );
      final elbow = Offset(
        center.dx + slice.corner.dx * size.width * .2,
        finish.dy,
      );
      canvas.drawPath(
        Path()
          ..moveTo(start.dx, start.dy)
          ..lineTo(elbow.dx, elbow.dy)
          ..lineTo(finish.dx, finish.dy),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = silver.withValues(
            alpha: labelProgress * slice.opacity * .45,
          ),
      );
      consumed += slice.share;
      angle += sweep;
    }
  }

  @override
  bool shouldRepaint(_Ring old) =>
      old.progress != progress ||
      old.slices != slices ||
      old.diameter != diameter;
}

class _PeriodSelector extends StatelessWidget {
  const _PeriodSelector(this.index, this.select);
  final int index;
  final ValueChanged<int> select;

  @override
  Widget build(BuildContext context) => Glass(
    radius: 40,
    padding: 4,
    child: TweenAnimationBuilder<double>(
      tween: Tween(end: index.toDouble()),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 300),
      curve: Curves.easeInOutCubic,
      builder: (context, position, _) => Stack(
        children: [
          Positioned.fill(
            child: Align(
              alignment: AlignmentDirectional(position - 1, 0),
              child: const FractionallySizedBox(
                widthFactor: 1 / 3,
                heightFactor: 1,
                child: DecoratedBox(
                  key: Key('analytics-period-pill'),
                  decoration: ShapeDecoration(
                    shape: StadiumBorder(),
                    color: ice,
                  ),
                ),
              ),
            ),
          ),
          Row(
            children: [
              for (var i = 0; i < periods.length; i++)
                Expanded(
                  child: Semantics(
                    selected: index == i,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        animationDuration: Duration.zero,
                      ),
                      onPressed: () {
                        if (index != i) HapticFeedback.selectionClick();
                        select(i);
                      },
                      child: FittedBox(
                        child: Text(
                          periods[i],
                          style: TextStyle(
                            fontSize: 15,
                            color: (position - i).abs() <= .5 ? coal : silver,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _Count extends StatelessWidget {
  const _Count(this.value, {this.style, this.format = money});
  final int value;
  final TextStyle? style;
  final String Function(int) format;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<int>(
    tween: IntTween(begin: value, end: value),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : _motion,
    curve: Curves.easeInOutCubic,
    builder: (_, n, _) => Text(format(n), style: style),
  );
}

// Sample each cubic at matching fractions so the two paths can move
// continuously even when the number of buckets and last visible day differ.
List<Offset> _trendPoints(List<int> current, List<int> previous, int visible) {
  // Twelve samples per interval on the longest (yearly) curve.
  const samples = 11 * 12;
  final peak = math.max(1, [...current, ...previous].reduce(math.max));
  List<Offset> sample(List<int> values, int count) {
    return List.generate(samples + 1, (i) {
      final position = i * (count - 1) / samples;
      final left = position.floor();
      final right = math.min(left + 1, count - 1);
      final t = position - left;
      final x = left + t * (1.5 - 1.5 * t + t * t);
      final y = _mix(values[left], values[right], t * t * (3 - 2 * t));
      return Offset(x / (values.length - 1), y / peak);
    });
  }

  return [...sample(previous, previous.length), ...sample(current, visible)];
}

class _LineTween extends Tween<List<Offset>> {
  _LineTween(List<Offset> points) : super(begin: points, end: points);
  @override
  List<Offset> lerp(double t) =>
      List.generate(end!.length, (i) => Offset.lerp(begin![i], end![i], t)!);
}

class _Trend extends CustomPainter {
  _Trend(this.points);
  final List<Offset> points;
  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 1; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        Paint()..color = edge,
      );
    }
    final count = points.length ~/ 2;
    for (final previous in [true, false]) {
      final first = previous ? 0 : count;
      final line = List.generate(count, (i) {
        final p = points[first + i];
        return Offset(
          size.width * p.dx,
          size.height - 5 - (size.height - 14) * p.dy,
        );
      });
      final path = Path()..addPolygon(line, false);
      final brush = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round;
      if (previous) {
        for (final metric in path.computeMetrics()) {
          for (double j = 0; j < metric.length; j += 9) {
            canvas.drawPath(
              metric.extractPath(j, j + 4),
              brush..color = Colors.white38,
            );
          }
        }
      } else {
        canvas.drawPath(path, brush..color = ice);
        final last = line.last;
        canvas.drawCircle(last, 4, Paint()..color = coal);
        canvas.drawCircle(last, 2.7, Paint()..color = ice);
        path.lineTo(last.dx, size.height);
        path.lineTo(0, size.height);
        path.close();
        canvas.drawPath(
          path,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.white24, Colors.transparent],
            ).createShader(Offset.zero & size),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_Trend old) => true;
}
