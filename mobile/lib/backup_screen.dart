import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'backup.dart';
import 'carbon.dart';
import 'ledger.dart';
import 'receipt_import.dart';
import 'receipt_store.dart';
import 'reminders.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({
    super.key,
    required this.ledger,
    required this.restored,
    this.receipts,
  });
  final Ledger ledger;
  final VoidCallback restored;
  final ReceiptStore? receipts;
  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool busy = false;
  String? progress;

  Future<void> run(bool restore) async {
    if (busy) return;
    setState(() {
      busy = true;
      progress = restore ? 'Choose a backup' : 'Preparing backup';
    });
    Directory? work;
    String? imported;
    bool committed = false;
    try {
      final store = widget.receipts ?? await receiptStore();
      if (restore) {
        imported = await documents.invokeMethod<String>('pickBackup');
        if (imported == null) return;
        setState(() => progress = 'Checking backup');
        final checked = await checkBackup(File(imported));
        if (!mounted) return;
        final confirm = await showDialog<bool>(
          context: context,
          builder: (ctx) => LedgerDialog(
            title: 'Replace this ledger?',
            content: Text(
              'Backup from ${checked.created.toLocal().toString().substring(0, 16)}\n\n'
              '${checked.bills} bills · ${checked.expenses} spending entries\n'
              '${checked.schedules} active schedules · ${checked.receipts} receipts\n\n'
              'This replaces all current bills, expenses, budgets, schedules and receipts. '
              'It does not merge records. Export a backup of your current data first if you want to keep it.',
            ),
            actions: FormActions(
              cancelLabel: 'Keep current data',
              label: 'Replace ledger',
              onSave: () => Navigator.pop(ctx, true),
            ),
          ),
        );
        if (confirm != true) return;
        setState(() => progress = 'Restoring ledger');
        await checked.restore(widget.ledger, store);
        committed = true;
        // The ledger is committed. Reminder failure must not report that the
        // restore failed or suggest the old data is still active.
        try {
          await reminderChannel.invokeMethod<void>('reset');
          await syncReminders(await widget.ledger.overview(DateTime.now()));
        } on PlatformException {
          /* Reconciled on resume. */
        } on MissingPluginException {
          /* Desktop tests. */
        }
        widget.restored();
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Ledger restored.')));
      } else {
        work = await (await getTemporaryDirectory()).createTemp(
          'kuber-backup-',
        );
        final file = File('${work.path}/ledger.kuber');
        await createBackup(widget.ledger, store, file);
        if (!mounted) return;
        setState(() => progress = 'Choose where to save');
        final saved = await documents.invokeMethod<String>(
          'saveBackup',
          file.path,
        );
        if (mounted && saved != null)
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('Backup saved.')));
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is BackupFailure
                  ? e.message
                  : committed
                  ? 'Ledger restored. Reopen this screen to refresh.'
                  : restore
                  ? 'Could not restore this backup. Your current ledger was kept.'
                  : 'Could not create the backup. Try again.',
            ),
          ),
        );
    } finally {
      // Only remove the files created for this operation.
      try {
        if (work != null && await work.exists())
          await work.delete(recursive: true);
      } catch (_) {}
      if (imported != null) {
        try {
          await documents.invokeMethod<void>('clearBackup');
        } catch (_) {}
      }
      if (mounted)
        setState(() {
          busy = false;
          progress = null;
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Backup & restore'),
        automaticallyImplyLeading: !busy,
      ),
      body: SafeArea(
        child: ListView(
          padding: inset,
          children: [
            const Text('Keep a copy of your Kuber data', style: heading),
            const SizedBox(height: 10),
            const Text(
              'Save bills, spending, budgets, recurring schedules and receipt files together. '
              'Choose a local folder to keep the backup on this device.',
              style: caption,
            ),
            const SizedBox(height: 20),
            Glass(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.backup_outlined, size: 32, color: ice),
                  const SizedBox(height: 12),
                  const Text('Create backup', style: heading),
                  const SizedBox(height: 8),
                  const Text(
                    'Contains your full ledger and receipts. Backup files are not encrypted, so choose a private storage location. Maximum file size is 100 MB.',
                    style: caption,
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: busy ? null : () => run(false),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Save backup'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Glass(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Restore backup', style: heading),
                  const SizedBox(height: 8),
                  const Text(
                    'Choose a .kuber file. We check it before asking you to replace your current ledger. Reminder permissions stay with this device.',
                    style: caption,
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => run(true),
                    icon: const Icon(Icons.restore),
                    label: const Text('Choose backup'),
                  ),
                ],
              ),
            ),
            if (busy) ...[
              const SizedBox(height: 20),
              const LinearProgressIndicator(),
              const SizedBox(height: 10),
              Text(progress!, style: caption),
            ],
          ],
        ),
      ),
    ),
  );
}
