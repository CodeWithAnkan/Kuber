import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'carbon.dart';
import 'ledger.dart';

const reminderChannel = MethodChannel('kuberai/reminders');

// Android needs only one pending wake-up. Re-read the ledger at that wake-up
// so a delayed alarm never carries an obsolete notification payload.
typedef ReminderPlan = ({DateTime? next, Map<String, String> alerts});

ReminderPlan planReminders(LedgerMonth data, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final alerts = <String, String>{};
  DateTime? next;

  void add(String key, String vendor, DateTime due) {
    for (final lead in [7, 1]) {
      // Calendar arithmetic keeps 09:00 local across month and DST boundaries.
      final at = DateTime(due.year, due.month, due.day - lead, 9);
      if (at.isBefore(today)) continue;
      if (at.isAfter(now)) {
        if (next == null || at.isBefore(next!)) next = at;
      } else {
        alerts['$key:${day(due)}:$lead'] =
            '$vendor is due ${lead == 1 ? "tomorrow" : "in 7 days"}.';
      }
    }
  }

  for (final bill in data.bills) {
    if (bill.paidOn != null || bill.due == null) continue;
    final key = bill.scheduleId == null
        ? 'bill:${bill.id}'
        : 'schedule:${bill.scheduleId}';
    add(key, bill.vendor, DateTime.parse(bill.due!));
  }

  // The app may stay closed past the seven-day generation window. Project
  // the next occurrence without writing bills from the background engine.
  for (final schedule in data.activeSchedules.values) {
    var due = schedule.next;
    while (!due.isAfter(today)) {
      due = nextBillDate(due, schedule.months, schedule.anchor);
    }
    final key = 'schedule:${schedule.id}';
    add(key, schedule.vendor, due);
    add(
      key,
      schedule.vendor,
      nextBillDate(due, schedule.months, schedule.anchor),
    );
  }
  return (next: next, alerts: alerts);
}

Map<String, Object?> reminderPayload(LedgerMonth data) {
  final plan = planReminders(data, DateTime.now());
  return {'next': plan.next?.millisecondsSinceEpoch, 'alerts': plan.alerts};
}

Future<void> syncReminders(LedgerMonth data) async {
  try {
    await reminderChannel.invokeMethod<void>('sync', reminderPayload(data));
  } on MissingPluginException {
    // Only Android hosts the scheduler.
  } on PlatformException {
    // A scheduling failure must not make a committed ledger action look failed.
    debugPrint('Reminder sync failed. Will retry on resume.');
  }
}

class ReminderSwitch extends StatefulWidget {
  const ReminderSwitch({super.key, required this.refresh});
  final VoidCallback refresh;
  @override
  State<ReminderSwitch> createState() => _ReminderSwitchState();
}

class _ReminderSwitchState extends State<ReminderSwitch> {
  String? status;
  bool busy = false;
  late final AppLifecycleListener lifecycle;

  @override
  void initState() {
    super.initState();
    lifecycle = AppLifecycleListener(onResume: () => change('status'));
    change('status');
  }

  @override
  void dispose() {
    lifecycle.dispose();
    super.dispose();
  }

  Future<void> change(String action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await reminderChannel.invokeMethod<String>(action);
      if (!mounted) return;
      status = result;
      if (action != 'status') widget.refresh();
    } on MissingPluginException {
      status = null;
    } on PlatformException {
      status = 'error';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (status == null) return const SizedBox.shrink();
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('Bill reminders'),
      subtitle: Text(switch (status) {
        'blocked' => 'Notifications are blocked. Tap to open Android settings.',
        'error' => 'Could not update reminders. Tap to retry.',
        _ => '7 days and 1 day before each due date, around 9 AM.',
      }, style: caption),
      value: status == 'on',
      onChanged: busy
          ? null
          : (enabled) => change(
              status == 'blocked'
                  ? 'settings'
                  : enabled
                  ? 'enable'
                  : 'disable',
            ),
    );
  }
}
