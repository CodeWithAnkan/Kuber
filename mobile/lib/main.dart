import 'package:flutter/foundation.dart'
    show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart'
    show HapticFeedback, MethodChannel, rootBundle;

import 'reminders.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'extraction.dart';
import 'receipt_import.dart';

import 'settings.dart';
import 'app_update.dart';

import 'carbon.dart';
import 'dashboard.dart';
import 'planning.dart';
import 'recurring.dart';
import 'analytics.dart';

import 'capture.dart';
import 'ledger.dart';
import 'ledger_search.dart';
import 'local_database.dart';
import 'spending.dart';
import 'backup_screen.dart';

@pragma('vm:entry-point')
Future<void> reminderJob() async {
  WidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('kuberai/reminderJob');
  try {
    final ledger = openLedger();
    final LedgerMonth snapshot;
    try {
      snapshot = await ledger.overview(DateTime.now());
    } finally {
      await ledger.close();
    }
    await channel.invokeMethod<void>('apply', reminderPayload(snapshot));
  } catch (_) {
    await channel.invokeMethod<void>('retry');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('assets/fonts/geist/OFL.txt');
    yield LicenseEntryWithLineBreaks(const ['Geist'], license);
  });
  final ledger = openLedger();
  await recoverReceipts(ledger);
  runApp(
    ProviderScope(
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Kuber',
        theme: carbonTheme(),
        home: LedgerScreen(ledger: ledger),
      ),
    ),
  );
}

final overviewProvider = FutureProvider.autoDispose
    .family<LedgerMonth, (Ledger, DateTime)>((ref, key) async {
      await key.$1.generateBills(DateTime.now());
      final snapshot = await key.$1.overview(key.$2);
      if (ref.mounted) syncReminders(snapshot);
      return snapshot;
    });

class LedgerScreen extends ConsumerStatefulWidget {
  const LedgerScreen({super.key, required this.ledger});
  final Ledger ledger;
  @override
  ConsumerState<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends ConsumerState<LedgerScreen> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) setState(refresh);
      },
    );
    // Non-blocking update check at app launch
    _checkForUpdatesInBackground();
  }

  void _checkForUpdatesInBackground() {
    final config = UpdateConfig.fromEnvironment();
    if (config.updateCheckUrl == null || config.updateCheckUrl!.isEmpty) {
      return;
    }

    final checker = AppUpdateChecker(config: config);
    checker.checkForUpdate().then((release) {
      if (release != null && mounted) {
        // Show a subtle notification that an update is available
        // Don't interrupt the user immediately
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Update ${release.versionName} available'),
            action: SnackBarAction(
              label: 'View',
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              },
            ),
            duration: const Duration(seconds: 5),
          ),
        );
      }
      checker.dispose();
    }).catchError((e) {
      // Silently ignore errors - don't interrupt the user
      debugPrint('Background update check failed: $e');
      checker.dispose();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  int page = 0;
  GlobalKey<AnalyticsState>? _analyticsKey;
  DashboardTotals? _lastDashboardTotals;
  DateTime selected = DateTime.now();
  ({DateTime date, LedgerMonth summary})? _calendar;
  DateTime? historyMonth;
  bool busy = false;
  DateTime get month {
    final date = page == 1 ? selected : historyMonth ?? DateTime.now();
    return DateTime(date.year, date.month);
  }

  void refresh() => ref.invalidate(overviewProvider((widget.ledger, month)));

  Future<void> perform(
    Future<void> Function() task, {
    Future<void> Function()? afterRefresh,
  }) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
      if (mounted) {
        refresh();
        if (afterRefresh != null) await afterRefresh();
      }
    } on StaleExpense {
      if (mounted) {
        refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Expense changed. Review it and try again.'),
          ),
        );
      }
    } on StaleBill {
      if (mounted) {
        refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Bill changed. Review it and try again.'),
          ),
        );
      }
    } on StaleSchedule {
      if (mounted) {
        refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Schedule changed. Review it and try again.'),
          ),
        );
      }
    } on StaleBudget {
      if (mounted) {
        refresh();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Budget changed. Review the updated amount and try again.',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t complete this action. Please try again.'),
          ),
        );
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          _payment = null;
        });
      }
    }
  }

  Future<void> edit({ReceiptSource? source, bool expense = false}) async {
    final receipt = source == null ? null : await capture(source);
    if (source != null && receipt == null) return;
    var saved = false;
    try {
      final duplicate =
          receipt != null &&
          await widget.ledger.imported(receipt.attachment.digest);
      if (!mounted) return;
      final editor = MaterialPageRoute<DateTime>(
        allowSnapshotting: false,
        builder: (_) => BillEditor(
          ledger: widget.ledger,
          expense: expense,
          spentOn: page == 1 ? selected : null,
          receipt: receipt,
          duplicate: duplicate,
          fields: extractReceipt(receipt?.text ?? ''),
        ),
      );
      final result = await Navigator.of(context).push(editor);
      saved = result != null;
      // Let Home become fully visible before the refreshed totals start moving.
      if (saved && page == 0) await editor.completed;
      if (expense && saved) {
        if (page == 1) {
          selected = result;
        } else if (page == 5) {
          historyMonth = result;
        }
      }
      if (saved && mounted && page == 2) selectPage(0);
    } finally {
      if (!saved && receipt != null) {
        // Never delete a file after an uncertain commit without checking SQLite.
        final names = await widget.ledger.attachmentNames();
        if (!names.contains(receipt.attachment.name))
          await receipt.file.delete();
      }
    }
  }

  PageRouteBuilder<DateTime> editorRoute(BillEditor editor) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return PageRouteBuilder<DateTime>(
      transitionDuration: reduce
          ? Duration.zero
          : const Duration(milliseconds: 260),
      reverseTransitionDuration: reduce
          ? Duration.zero
          : const Duration(milliseconds: 210),
      pageBuilder: (_, _, _) => editor,
      transitionsBuilder: (_, animation, _, child) => SlideTransition(
        position: animation.drive(
          Tween(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).chain(CurveTween(curve: Curves.easeOutCubic)),
        ),
        child: child,
      ),
    );
  }

  Future<void> enterManually({required bool expense}) async {
    final editor = editorRoute(
      BillEditor(ledger: widget.ledger, expense: expense),
    );
    await Navigator.of(context).pushReplacement<DateTime, int>(editor);
    // Refresh only once the full dashboard is visible again.
    await editor.completed;
  }

  Future<void> chooseEntry() async {
    HapticFeedback.lightImpact();
    final navigator = Navigator.of(context);
    final labels = MaterialLocalizations.of(context);
    final sheet = ModalBottomSheetRoute<int>(
      isScrollControlled: true,
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      barrierLabel: labels.scrimLabel,
      barrierOnTapHint: labels.scrimOnTapHint(labels.bottomSheetLabel),
      modalBarrierColor: Theme.of(context).bottomSheetTheme.modalBarrierColor,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final (i, label, icon) in [
              (0, 'Enter Bill manually', Icons.edit_outlined),
              (1, 'Scan with camera', Icons.camera_alt_outlined),
              (2, 'Choose receipt photo', Icons.image_outlined),
              (3, 'Choose local PDF', Icons.picture_as_pdf_outlined),
              (4, 'Add expense', Icons.payments_outlined),
            ]) ...[
              if (i > 0)
                const SizedBox(height: 1, child: ColoredBox(color: edge)),
              ListTile(
                leading: Icon(icon),
                title: Text(label),
                onTap: () {
                  if (ModalRoute.isCurrentOf(ctx) != true) return;
                  HapticFeedback.selectionClick();
                  if (i == 0 || i == 4) {
                    perform(() => enterManually(expense: i == 4));
                  } else {
                    Navigator.pop(ctx, i);
                  }
                },
              ),
            ],
          ],
        ),
      ),
    );
    final choice = await navigator.push(sheet);
    if (choice == null) return;
    // A pop returns the selection before the sheet and scrim leave the overlay.
    await sheet.completed;
    if (!mounted) return;
    await perform(
      () => edit(
        source: switch (choice) {
          1 => ReceiptSource.camera,
          2 => ReceiptSource.gallery,
          3 => ReceiptSource.pdf,
          _ => null,
        },
      ),
    );
  }

  void selectPage(int i) {
    final summary = ref
        .read(overviewProvider((widget.ledger, month)))
        .asData
        ?.value;
    if (page == 0 && i != 0 && summary != null) {
      _lastDashboardTotals = DashboardTotals.from(summary);
    }
    setState(() {
      historyMonth = null;
      if (i != 1) _calendar = null;
      // A previous Analytics page may still be animating out during rapid taps.
      if (i == 4 && page != 4) _analyticsKey = GlobalKey<AnalyticsState>();
      page = i;
    });
  }

  void budget(LedgerMonth data) => perform(() async {
    final target = month;
    final amount = await askBudget(context, data.budget);
    if (amount != null) {
      await widget.ledger.setBudget(
        target,
        amount,
        expectedRevision: data.budgetRevision,
      );
      if (mounted) HapticFeedback.mediumImpact();
    }
  });
  void limit(LedgerMonth data, String? name) => perform(() async {
    final target = month;
    final result = await askLimit(context, data, category: name);
    if (result != null) {
      await widget.ledger.setLimit(
        target,
        result.category,
        result.paise,
        revision: data.limits[result.category]?.revision ?? 0,
      );
      if (mounted) HapticFeedback.mediumImpact();
    }
  });
  // Keep the tapped card mounted while live totals start counting immediately.
  ({int page, DateTime month, LedgerMonth data})? _payment;

  void pay(int id, Future<void> Function() showPaid) {
    if (busy) return;
    final before = ref
        .read(overviewProvider((widget.ledger, month)))
        .asData
        ?.value;
    if (before != null && !MediaQuery.disableAnimationsOf(context)) {
      _payment = (page: page, month: month, data: before);
    }
    perform(() async {
      await widget.ledger.pay(id, DateTime.now());
      if (mounted) HapticFeedback.mediumImpact();
    }, afterRefresh: showPaid);
  }

  void expense() => perform(() => edit(expense: true));

  void manageSchedule(BillSchedule schedule, ScheduleAction action) =>
      perform(() async {
        if (action == ScheduleAction.edit) {
          await showScheduleEditor(context, widget.ledger, schedule);
        } else if (await confirmScheduleDeletion(context, schedule)) {
          await widget.ledger.cancelSchedule(schedule);
        }
      });

  Future<bool?> chooseScope(bool deleting) => showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            deleting ? 'Which bills should be deleted?' : 'Apply changes to',
            style: heading,
          ),
          const SizedBox(height: 12),
          for (final future in [false, true]) ...[
            if (future) const Divider(height: 1, color: edge),
            ListTile(
              title: Text(future ? 'This and future bills' : 'This bill only'),
              subtitle: future
                  ? const Text('Other paid bills are preserved.')
                  : null,
              onTap: () {
                if (ModalRoute.isCurrentOf(ctx) != true) return;
                HapticFeedback.selectionClick();
                Navigator.pop(ctx, future);
              },
            ),
          ],
        ],
      ),
    ),
  );

  Future<bool> confirmChange(
    String title,
    String detail,
    String action,
  ) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => LedgerDialog(
          title: title,
          content: Text(detail),
          actions: FormActions(
            cancelLabel: 'Keep',
            label: action,
            onSave: () => Navigator.pop(ctx, true),
          ),
        ),
      ) ??
      false;

  Future<void> openEditor(BillEditor form) async {
    final editor = editorRoute(form);
    await Navigator.push(context, editor);
    await editor.completed;
  }

  void expenseAction(
    LedgerMonth summary,
    Expense entry,
    TransactionAction action,
  ) {
    if (entry.billId != null) {
      billAction(
        summary.bills.singleWhere((b) => b.id == entry.billId),
        action,
      );
      return;
    }
    perform(() async {
      if (action == TransactionAction.edit) {
        await openEditor(
          BillEditor(
            ledger: widget.ledger,
            expense: true,
            originalExpense: entry,
            spentOn: DateTime.parse(entry.date),
            fields: Suggestions(
              vendor: entry.label,
              amount: money(entry.paise).substring(1),
            ),
          ),
        );
      } else if (action == TransactionAction.delete &&
          await confirmChange(
            'Delete expense?',
            'Remove ${entry.label} (${money(entry.paise)}) from spending on ${entry.date}? This cannot be undone.',
            'Delete expense',
          )) {
        await widget.ledger.deleteExpense(entry);
        if (mounted) HapticFeedback.mediumImpact();
      }
    });
  }

  void billAction(Bill bill, TransactionAction action) => perform(() async {
    final label = '${bill.vendor} (${money(bill.paise)})';
    if (action == TransactionAction.undoPayment) {
      if (!await confirmChange(
        'Undo payment?',
        'Remove the payment for $label from spending and return the bill to outstanding bills?',
        'Undo payment',
      ))
        return;
      await widget.ledger.undoPayment(bill);
      if (mounted) HapticFeedback.mediumImpact();
      return;
    }
    final future = bill.scheduleId == null
        ? false
        : await chooseScope(action == TransactionAction.delete);
    if (!mounted || future == null) return;
    if (action == TransactionAction.edit) {
      await openEditor(
        BillEditor(
          ledger: widget.ledger,
          original: bill,
          includeFuture: future,
          fields: Suggestions(
            vendor: bill.vendor,
            amount: money(bill.paise).substring(1),
            invoice: bill.invoice == null
                ? null
                : DateTime.parse(bill.invoice!),
            due: bill.due == null ? null : DateTime.parse(bill.due!),
          ),
        ),
      );
      return;
    }
    if (!await confirmChange(
      'Delete bill?',
      'Remove $label and any attached receipt.'
          '${bill.paidOn == null ? "" : " The payment will also be removed from spending."}'
          '${future ? " This also deletes later unpaid bills and their receipts, and stops the schedule. Other paid bills are kept." : ""}'
          ' This cannot be undone.',
      'Delete bill',
    ))
      return;
    final names = await widget.ledger.deleteBills(bill, includeFuture: future);
    if (mounted) HapticFeedback.mediumImpact();
    for (final name in names) {
      try {
        await (await receiptStore()).remove(name);
      } catch (_) {
        // Startup reconciliation retries cleanup after a committed deletion.
      }
    }
  });

  void searchLedger() => perform(() async {
    final rows = await readLedgerRows(widget.ledger);
    if (!mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        allowSnapshotting: false,
        builder: (_) => LedgerSearch(rows),
      ),
    );
  });

  void backups() => perform(() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        allowSnapshotting: false,
        builder: (_) => BackupScreen(
          ledger: widget.ledger,
          restored: () {
            _lastDashboardTotals = null;
            ref.invalidate(overviewProvider);
          },
        ),
      ),
    );
  });

  void reminders(LedgerMonth data) {
    final bills = data.bills.where((b) => b.paidOn == null).toList();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          children: [
            const Text('Upcoming bills', style: heading),
            ReminderSwitch(refresh: refresh),
            const SizedBox(height: 12),
            if (bills.isEmpty)
              const Text('No outstanding bills.', style: caption),
            for (final b in bills)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: BillLine(
                  b,
                  schedule: data.activeSchedules[b.scheduleId],
                  onPay: (id, showPaid) {
                    pay(id, () async {
                      await showPaid();
                      if (ctx.mounted &&
                          ModalRoute.of(ctx)?.isCurrent == true) {
                        Navigator.pop(ctx);
                      }
                    });
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  void settings() => perform(() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        allowSnapshotting: false,
        builder: (_) => const SettingsScreen(),
      ),
    );
  });

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(overviewProvider((widget.ledger, month)));
    // Keep the dates and ledger rows together until the requested month arrives.
    if (page == 1 && query.hasValue) {
      _calendar = (date: selected, summary: query.requireValue);
    }
    final calendar = page == 1 ? _calendar : null;
    final data = calendar != null && !query.hasValue
        ? AsyncData(calendar.summary)
        : query;
    final summary = data.asData?.value;
    final previous = _payment?.page == page && _payment?.month == month
        ? _payment?.data
        : null;
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good morning'
        : hour < 17
        ? 'Good afternoon'
        : 'Good evening';
    final header = AppBar(
      toolbarHeight: 60,
      titleSpacing: 20,
      automaticallyImplyLeading: false,
      shape: const Border(bottom: BorderSide(color: edge)),
      leading: page == 5 ? BackButton(onPressed: () => selectPage(3)) : null,
      centerTitle: false,
      title: switch (page) {
        0 => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                label: 'Kuber',
                excludeSemantics: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    // The cream K occupies 150 units of the 288-unit canvas.
                    Transform.scale(
                      scale: 288 / 150,
                      child: Image.asset(
                        'assets/splash-mark.png',
                        width: 26,
                        height: 26,
                        cacheWidth: 192,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                    const SizedBox(width: 2),
                    const Text(
                      'uber',
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: 24,
                        height: 1,
                        letterSpacing: -0.7,
                        fontWeight: FontWeight.w600,
                        color: Color(0xfff5f1e7),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 3),
              Text(
                greeting,
                style: caption.copyWith(fontWeight: FontWeight.normal),
              ),
            ],
          ),
        ),
        1 => const Text('Calendar View'),
        2 => const Text('Scan your bills'),
        3 => const Text('Budgets'),
        4 => const Text('Analytics'),
        _ => const Text('Spending'),
      },
      actions: [
        if (page == 0)
          IconButton(
            tooltip: 'Settings',
            onPressed: busy ? null : settings,
            icon: const Icon(Icons.settings, color: silver),
          ),
        if (page == 0)
          IconButton(
            tooltip: 'Backup & restore',
            onPressed: busy ? null : backups,
            icon: const Icon(Icons.settings_backup_restore, color: silver),
          ),
        if (page == 0)
          IconButton(
            tooltip: 'Search ledger',
            onPressed: busy ? null : searchLedger,
            icon: const Icon(Icons.search, color: silver),
          ),
        if (page == 0 || page == 1)
          IconButton(
            tooltip: 'Upcoming bills',
            onPressed: summary == null ? null : () => reminders(summary),
            icon: Badge(
              isLabelVisible:
                  summary?.bills.any((b) => b.paidOn == null) ?? false,
              backgroundColor: ice,
              child: const Icon(Icons.notifications_none, color: silver),
            ),
          ),
        if (page == 3)
          FilledButton(
            onPressed: summary == null || busy
                ? null
                : () => limit(summary, null),
            style: FilledButton.styleFrom(
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(horizontal: 16),
            ),
            child: const Text('Set new category limit'),
          ),
        if (page == 4)
          IconButton(
            tooltip: 'Share spending summary',
            onPressed: () => _analyticsKey?.currentState?.shareSummary(),
            icon: const Icon(Icons.ios_share_outlined, color: silver),
          ),
        if (page == 5) AddExpenseButton(onPressed: busy ? null : expense),
        if (page != 2) const SizedBox(width: 12),
      ],
    );
    return PopScope(
      canPop: page == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) selectPage(page == 5 ? 3 : 0);
      },
      child: Scaffold(
        extendBody: MediaQuery.sizeOf(context).height >= 680,
        appBar: header,
        bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0
            ? null
            : IceNav(page, selectPage),
        floatingActionButton: page != 0
            ? null
            : Padding(
                padding: const EdgeInsets.only(right: 4),
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: glow,
                  ),
                  child: FloatingActionButton(
                    tooltip: 'Add bill',
                    shape: const CircleBorder(),
                    backgroundColor: ice,
                    foregroundColor: coal,
                    onPressed: busy ? null : chooseEntry,
                    child: const Icon(Icons.add, size: 26),
                  ),
                ),
              ),
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xff111214), Color(0xff0b0c0e), Color(0xff111214)],
            ),
          ),
          child: SafeArea(
            bottom: false,
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: AnimatedSwitcher(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 260),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  layoutBuilder: (current, previous) => Stack(
                    fit: StackFit.expand,
                    children: [
                      for (final screen in [...previous, ?current])
                        ExcludeSemantics(
                          key: screen.key,
                          excluding: screen != current,
                          child: IgnorePointer(
                            ignoring: screen != current,
                            child: screen,
                          ),
                        ),
                    ],
                  ),
                  transitionBuilder: _pageTransition,
                  child: KeyedSubtree(
                    key: ValueKey(page),
                    child: data.when(
                      skipLoadingOnRefresh: true,
                      skipLoadingOnReload: true,
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (_, _) => Center(
                        child: TextButton(
                          onPressed: refresh,
                          child: const Text('Retry loading bills'),
                        ),
                      ),
                      data: (s) => switch (page) {
                        0 => Dashboard(
                          summary: previous ?? s,
                          liveTotals: previous == null
                              ? null
                              : DashboardTotals.from(s),
                          initial:
                              _lastDashboardTotals ?? DashboardTotals.from(s),
                          pay: busy ? null : pay,
                          billAction: billAction,
                          expenseAction: (entry, action) =>
                              expenseAction(previous ?? s, entry, action),
                          manageSchedule: busy ? null : manageSchedule,
                          history: () => selectPage(5),
                          addExpense: expense,
                        ),
                        1 => ExpenseCalendar(
                          selected: calendar?.date ?? selected,
                          requested: selected,
                          retry: query.hasError ? refresh : null,
                          summary: previous ?? s,
                          change: (v) {
                            if (!DateUtils.isSameDay(v, selected)) {
                              HapticFeedback.selectionClick();
                            }
                            setState(() => selected = v);
                          },
                          log: expense,
                          pay: busy ? null : pay,
                        ),
                        2 => ScanPage(
                          busy: busy,
                          capture: (source) =>
                              perform(() => edit(source: source)),
                        ),
                        3 => Budgets(
                          summary: s,
                          budget: () => budget(s),
                          limit: (name) => limit(s, name),
                          history: () => selectPage(5),
                        ),
                        4 => Analytics(
                          key: _analyticsKey,
                          ledger: widget.ledger,
                          summary: s,
                        ),
                        _ => Spending(
                          month: month,
                          summary: s,
                          onAction: (entry, action) =>
                              expenseAction(s, entry, action),
                          onMonth: (value) =>
                              setState(() => historyMonth = value),
                        ),
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Widget _pageTransition(Widget child, Animation<double> animation) =>
    FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, .025),
          end: Offset.zero,
        ).animate(animation),
        child: RepaintBoundary(child: child),
      ),
    );
