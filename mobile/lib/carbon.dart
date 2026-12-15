import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import 'ledger.dart';

const _appFont = 'Geist';
const ice = Color(0xfff9fafb),
    silver = Color(0xffabb1bc),
    edge = Color(0x29ffffff),
    coal = Color(0xff0d0e10);
const caption = TextStyle(fontSize: 13, color: silver);
const heading = TextStyle(
  fontSize: 18,
  fontWeight: FontWeight.w600,
  color: ice,
);
const categories = [
  'groceries',
  'dining',
  'transport',
  'utilities',
  'shopping',
  'housing',
  'entertainment',
  'subscription',
  'health',
  'education',
];
const inset = EdgeInsets.fromLTRB(20, 16, 20, 136);
const glow = [BoxShadow(color: Color(0x35ffffff), blurRadius: 18)];
String titleCase(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

ThemeData carbonTheme() {
  final theme = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: _appFont,
    colorScheme: const ColorScheme.dark(
      primary: ice,
      onPrimary: coal,
      secondary: ice,
      onSecondary: coal,
      surface: Color(0xff18191b),
      onSurface: ice,
      onSurfaceVariant: silver,
      outline: edge,
    ),
    scaffoldBackgroundColor: coal,
    appBarTheme: const AppBarTheme(
      backgroundColor: Color(0xff111214),
      foregroundColor: ice,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        fontFamily: _appFont,
        fontSize: 23,
        fontWeight: FontWeight.bold,
        color: ice,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0x55000000),
      labelStyle: caption,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: ice, width: 1.5),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: edge),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: edge),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ice,
        foregroundColor: coal,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    dividerColor: edge,
  );
  return theme;
}

class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.padding = 18,
    this.radius = 15,
    this.bright = false,
    this.onTap,
  });
  final Widget child;
  final double padding, radius;
  final bool bright;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        border: Border.all(color: edge),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: bright
              ? const [Color(0xff292a2c), Color(0xff17181a), Color(0xff191a1c)]
              : const [Color(0xff1f2022), Color(0xff191a1c)],
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          splashFactory: NoSplash.splashFactory,
          highlightColor: Colors.transparent,
          onTap: onTap,
          borderRadius: r,
          child: Padding(padding: EdgeInsets.all(padding), child: child),
        ),
      ),
    );
  }
}

class RupeeField extends StatelessWidget {
  const RupeeField({
    super.key,
    this.label = 'Amount',
    this.controller,
    this.initialValue,
    this.onChanged,
    required this.validator,
    this.autofocus = false,
    this.readOnly = false,
    this.helperText,
  });
  final String label;
  final String? initialValue, helperText;
  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final FormFieldValidator<String> validator;
  final bool autofocus, readOnly;

  @override
  Widget build(BuildContext context) {
    final style = heading.copyWith(fontSize: 28);
    return TextFormField(
      controller: controller,
      initialValue: initialValue,
      readOnly: readOnly,
      autofocus: autofocus,
      style: style,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: label,
        helperText: helperText,
        prefixText: '₹ ',
        prefixStyle: style,
        errorMaxLines: 2,
      ),
      onChanged: onChanged,
      validator: validator,
    );
  }
}

class FormActions extends StatelessWidget {
  const FormActions({
    super.key,
    required this.onSave,
    this.label = 'Save',
    this.saving = false,
    this.showCancel = true,
    this.cancelLabel = 'Cancel',
  });
  final VoidCallback? onSave;
  final bool saving, showCancel;
  final String label, cancelLabel;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (showCancel) ...[
        OutlinedButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          style: OutlinedButton.styleFrom(
            foregroundColor: ice,
            side: const BorderSide(color: Colors.white30),
            minimumSize: const Size(0, 52),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: Text(cancelLabel),
        ),
        const SizedBox(width: 12),
      ],
      Expanded(
        child: FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 52),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          ),
          onPressed: saving ? null : onSave,
          child: Text(
            saving ? 'Saving…' : label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    ],
  );
}

class LedgerDialog extends StatelessWidget {
  const LedgerDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
  });
  final String title;
  final Widget content;
  final FormActions actions;

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: Colors.transparent,
    elevation: 0,
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Glass(
        padding: 16,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      namesRoute: true,
                      header: true,
                      child: Text(title, style: heading),
                    ),
                    const SizedBox(height: 18),
                    content,
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            actions,
          ],
        ),
      ),
    ),
  );
}

class BadgeText extends StatelessWidget {
  const BadgeText(this.label, {super.key, this.active = false});
  final String label;
  final bool active;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: active ? ice : const Color(0x18ffffff),
      border: Border.all(color: edge),
      borderRadius: BorderRadius.circular(40),
    ),
    child: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, color: active ? coal : ice),
    ),
  );
}

IconData categoryIcon(String key) => iconForTags([key]);

final _tagSeparators = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

// Prefer specific phrases, then whole words in the first recognizable tag.
// This is display-only. Ledger totals still use the primary category.
IconData iconForTags(Iterable<String> tags) {
  for (final tag in tags) {
    final key = tag.toLowerCase().replaceAll(_tagSeparators, ' ').trim();
    final exact = _tagIcon(key);
    if (exact != null) return exact;
    if (key.contains(' ')) {
      for (final word in key.split(' ')) {
        final icon = _tagIcon(word);
        if (icon != null) return icon;
      }
    }
  }
  return Icons.receipt_long_outlined;
}

IconData? _tagIcon(String key) => switch (key) {
  'food' ||
  'dining' ||
  'restaurants' ||
  'restaurant' ||
  'meals' ||
  'breakfast' ||
  'lunch' ||
  'dinner' ||
  'tiffin' => Icons.restaurant,
  'coffee' || 'tea' || 'cafe' || 'chai' => Icons.coffee_outlined,
  'drink' ||
  'drinks' ||
  'beverage' ||
  'beverages' ||
  'juice' => Icons.local_drink_outlined,
  'snacks' || 'fast food' => Icons.fastfood_outlined,
  'groceries' ||
  'grocery' ||
  'vegetables' ||
  'fruits' ||
  'supermarket' => Icons.shopping_cart_outlined,
  'housing' || 'rent' || 'home' || 'house' || 'hostel' => Icons.home_outlined,
  'furniture' || 'decor' => Icons.chair_outlined,
  'repairs' || 'repair' || 'maintenance' || 'servicing' => Icons.build_outlined,
  'cleaning' || 'laundry' || 'housekeeping' => Icons.cleaning_services_outlined,
  'utilities' ||
  'utility' ||
  'electricity' ||
  'power' ||
  'electric' => Icons.bolt_outlined,
  'water' => Icons.water_drop_outlined,
  'gas' || 'lpg' || 'cylinder' => Icons.local_fire_department_outlined,
  'internet' ||
  'wifi' ||
  'wi fi' ||
  'broadband' ||
  'fiber' => Icons.wifi_outlined,
  'phone' ||
  'mobile' ||
  'recharge' ||
  'data' ||
  'prepaid' ||
  'postpaid' ||
  'telecom' => Icons.phone_android_outlined,
  'transport' ||
  'transportation' ||
  'travel' ||
  'car' ||
  'vehicle' => Icons.directions_car_outlined,
  'cab' ||
  'cabs' ||
  'taxi' ||
  'auto' ||
  'uber' ||
  'ola' => Icons.local_taxi_outlined,
  'bus' || 'buses' => Icons.directions_bus_outlined,
  'train' || 'railway' || 'rail' || 'metro' => Icons.train_outlined,
  'bike' || 'motorcycle' || 'scooter' => Icons.two_wheeler_outlined,
  'fuel' || 'petrol' || 'diesel' || 'cng' => Icons.local_gas_station_outlined,
  'parking' => Icons.local_parking_outlined,
  'tolls' || 'toll' || 'fastag' => Icons.toll_outlined,
  'flight' || 'flights' || 'airfare' || 'airline' => Icons.flight_outlined,
  'hotel' || 'hotels' || 'accommodation' || 'lodging' => Icons.hotel_outlined,
  'holiday' || 'vacation' || 'tourism' => Icons.beach_access_outlined,
  'subscription' ||
  'subscriptions' ||
  'entertainment' ||
  'streaming' ||
  'ott' => Icons.subscriptions_outlined,
  'movies' || 'movie' || 'cinema' || 'film' => Icons.movie_outlined,
  'music' || 'concert' || 'spotify' => Icons.music_note_outlined,
  'gaming' || 'games' || 'game' => Icons.sports_esports_outlined,
  'sport' || 'sports' || 'football' => Icons.sports_soccer_outlined,
  'shopping' || 'retail' => Icons.shopping_bag_outlined,
  'clothing' ||
  'clothes' ||
  'fashion' ||
  'apparel' ||
  'footwear' => Icons.checkroom_outlined,
  'electronics' || 'gadgets' || 'devices' || 'laptop' => Icons.devices_outlined,
  'courier' ||
  'shipping' ||
  'delivery' ||
  'postage' => Icons.local_shipping_outlined,
  'education' ||
  'educational' ||
  'tuition' ||
  'school' ||
  'college' ||
  'university' ||
  'coaching' ||
  'courses' ||
  'course' ||
  'exam' ||
  'examination' => Icons.school_outlined,
  'books' || 'book' || 'stationery' || 'library' => Icons.menu_book_outlined,
  'health' ||
  'healthcare' ||
  'medical' ||
  'hospital' ||
  'doctor' ||
  'clinic' ||
  'dental' => Icons.local_hospital_outlined,
  'pharmacy' ||
  'medicine' ||
  'medicines' ||
  'medication' => Icons.local_pharmacy_outlined,
  'gym' || 'fitness' || 'yoga' => Icons.fitness_center_outlined,
  'beauty' ||
  'spa' ||
  'salon' ||
  'haircut' ||
  'personal care' => Icons.spa_outlined,
  'pet' || 'pets' || 'veterinary' || 'vet' => Icons.pets_outlined,
  'baby' || 'kids' || 'childcare' || 'daycare' => Icons.child_care_outlined,
  'gift' || 'gifts' || 'birthday' => Icons.card_giftcard_outlined,
  'donation' || 'donations' || 'charity' => Icons.volunteer_activism_outlined,
  'insurance' ||
  'life insurance' ||
  'health insurance' ||
  'car insurance' => Icons.security_outlined,
  'bank' ||
  'banking' ||
  'taxes' ||
  'tax' ||
  'gst' => Icons.account_balance_outlined,
  'card' || 'credit' || 'debit' || 'credit card' => Icons.credit_card_outlined,
  'loan' ||
  'loans' ||
  'emi' ||
  'mortgage' ||
  'home loan' ||
  'car loan' ||
  'education loan' => Icons.payments_outlined,
  'savings' || 'investment' || 'investments' || 'sip' => Icons.savings_outlined,
  'work' || 'business' || 'office' => Icons.work_outline,
  'software' || 'apps' || 'saas' || 'development' => Icons.code_outlined,
  'cloud' || 'hosting' || 'domain' || 'storage' => Icons.cloud_outlined,
  'events' || 'tickets' || 'leisure' => Icons.local_activity_outlined,
  _ => null,
};

class TileIcon extends StatelessWidget {
  const TileIcon(this.icon, {super.key, this.size = 40});
  final IconData icon;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: const Color(0x18ffffff),
      borderRadius: BorderRadius.circular(size * .3),
      border: Border.all(color: edge),
    ),
    child: Icon(icon, size: size * .55, color: ice),
  );
}

class Segments extends StatelessWidget {
  const Segments(this.labels, this.index, this.select, {super.key});
  final List<String> labels;
  final int index;
  final ValueChanged<int> select;
  @override
  Widget build(BuildContext context) => Glass(
    radius: 40,
    padding: 4,
    child: Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: TextButton(
              style: TextButton.styleFrom(
                backgroundColor: i == index ? ice : Colors.transparent,
                foregroundColor: i == index ? coal : silver,
                minimumSize: const Size(0, 38),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => select(i),
              child: FittedBox(
                child: Text(labels[i], style: const TextStyle(fontSize: 15)),
              ),
            ),
          ),
      ],
    ),
  );
}

class IceNav extends StatelessWidget {
  const IceNav(this.index, this.select, {super.key});
  final int index;
  final ValueChanged<int> select;
  static const labels = ['Home', 'Calendar', 'Scan', 'Budgets', 'Analytics'];
  static const icons = [
    Icons.dashboard_outlined,
    Icons.calendar_month_outlined,
    Icons.qr_code_scanner,
    Icons.account_balance_wallet_outlined,
    Icons.insert_chart_outlined,
  ];
  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(50),
        child: RepaintBoundary(
          child: Container(
            height: 62,
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(50),
              border: Border.all(color: edge),
              gradient: const LinearGradient(
                colors: [Color(0xff202123), Color(0xff151618)],
              ),
            ),
            child: LayoutBuilder(
              builder: (context, bounds) {
                final duration = MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 260);
                Widget label(int i) => index == i
                    ? Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Text(
                          labels[i],
                          style: const TextStyle(
                            color: ice,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      )
                    : const SizedBox.shrink();
                return Row(
                  key: ValueKey(bounds.maxWidth),
                  children: [
                    for (var i = 0; i < labels.length; i++)
                      AnimatedContainer(
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        width: index >= labels.length
                            ? bounds.maxWidth / labels.length
                            : bounds.maxWidth * (index == i ? 26 : 11) / 70,
                        child: Semantics(
                          selected: index == i,
                          button: true,
                          child: Tooltip(
                            message: labels[i],
                            child: InkWell(
                              borderRadius: BorderRadius.circular(40),
                              splashFactory: NoSplash.splashFactory,
                              highlightColor: Colors.transparent,
                              onTap: () {
                                if (index != i) HapticFeedback.selectionClick();
                                select(i);
                              },
                              child: Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: index == i
                                      ? Colors.black
                                      : Colors.transparent,
                                  border: Border.all(
                                    color: index == i
                                        ? Colors.white30
                                        : Colors.transparent,
                                  ),
                                  borderRadius: BorderRadius.circular(40),
                                  boxShadow: index == i ? glow : const [],
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                  ),
                                  child: FittedBox(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(icons[i], size: 22, color: ice),
                                        if (duration == Duration.zero)
                                          label(i)
                                        else
                                          AnimatedSize(
                                            duration: duration,
                                            curve: Curves.easeOutCubic,
                                            alignment: Alignment.centerLeft,
                                            child: label(i),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    ),
  );
}

class AddExpenseButton extends StatelessWidget {
  const AddExpenseButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => FilledButton(
    onPressed: onPressed,
    style: FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    child: const Text('Add expense'),
  );
}

String tagCaption(Iterable<String> tags, String kind) =>
    [...tags.map(titleCase), kind].join('  ·  ');

String expenseCaption(Expense entry) => tagCaption(
  entry.tags.isEmpty ? [entry.category] : entry.tags,
  entry.billId == null ? 'Expense' : 'Bill paid',
);

enum TransactionAction { edit, undoPayment, delete }

typedef ExpenseAction = void Function(Expense entry, TransactionAction action);

class TransactionMenu extends StatelessWidget {
  const TransactionMenu({
    super.key,
    required this.name,
    required this.paidBill,
    required this.onAction,
  });

  final String name;
  final bool paidBill;
  final ValueChanged<TransactionAction> onAction;

  @override
  Widget build(BuildContext context) => PopupMenuButton<TransactionAction>(
    tooltip: 'Actions for $name',
    icon: const Icon(Icons.more_vert, color: silver),
    onOpened: HapticFeedback.lightImpact,
    onSelected: onAction,
    itemBuilder: (context) => [
      const PopupMenuItem(value: TransactionAction.edit, child: Text('Edit')),
      if (paidBill)
        const PopupMenuItem(
          value: TransactionAction.undoPayment,
          child: Text('Undo payment'),
        ),
      PopupMenuItem(
        value: TransactionAction.delete,
        child: Text(
          'Delete',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    ],
  );
}

class ExpenseLine extends StatelessWidget {
  const ExpenseLine(this.entry, {super.key, this.onAction});
  final ExpenseAction? onAction;
  final Expense entry;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      TileIcon(iconForTags(entry.tags)),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              entry.label,
              style: heading.copyWith(fontSize: 16),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 5),
            Text(expenseCaption(entry), style: caption),
          ],
        ),
      ),
      const SizedBox(width: 14),
      ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 105),
        child: FittedBox(
          child: Text(
            '-${money(entry.paise)}',
            style: heading.copyWith(fontSize: 16),
          ),
        ),
      ),
      if (onAction != null)
        TransactionMenu(
          name: entry.label,
          paidBill: entry.billId != null,
          onAction: (action) => onAction!(entry, action),
        ),
    ],
  );
}

class Meter extends StatelessWidget {
  const Meter(this.ratio, {super.key, this.color = ice});
  final double ratio;
  final Color color;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(30),
    child: Container(
      height: 8,
      color: const Color(0x1affffff),
      alignment: Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: ratio.clamp(0.0, 1.0),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            gradient: LinearGradient(colors: [silver, color]),
          ),
        ),
      ),
    ),
  );
}

String shortDate(DateTime d) =>
    '${const ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"][d.month - 1]} ${d.day}';
int sumOf(Iterable<Expense> entries) =>
    entries.fold<int>(0, (sum, e) => sum + e.paise);
Map<String, int> byCategory(Iterable<Expense> entries) {
  final groups = <String, int>{};
  for (final e in entries) {
    groups[e.category] = (groups[e.category] ?? 0) + e.paise;
  }
  return groups;
}

// A payment changes both the row type and its position in the ledger query.
// Preserve the visible order across that change, without caching ledger data.
class PaymentRows {
  Object? _scope;
  Set<int> _order = {};
  Set<int> _unpaid = {};
  bool _keepOrder = false;

  List<Widget> build({
    required Object scope,
    required LedgerMonth summary,
    required Iterable<Expense> entries,
    Iterable<Bill> bills = const [],
    required Widget Function(Expense) expense,
    Widget Function(Bill)? bill,
  }) {
    // Standalone expenses occupy separate slots from positive SQLite bill IDs.
    var standalone = 0;
    final rows = <int, Widget>{
      for (final e in entries)
        (e.billId ?? (e.id == null ? --standalone : -e.id!)): expense(e),
      for (final b in bills) b.id: bill!(b),
    };
    final unpaid = {
      for (final b in bills)
        if (b.paidOn == null) b.id,
    };
    final paid = {
      for (final b in summary.bills)
        if (b.paidOn != null && _unpaid.contains(b.id)) b.id,
    };
    // A bill paid today can disappear from a different calendar day.
    // Leave a zero-height slot there so neighboring cards slide into place.
    final retained = _order.where(rows.containsKey).toList();
    if (scope != _scope || rows.keys.any((id) => !_order.contains(id))) {
      _keepOrder = false;
    } else if (paid.isNotEmpty || _order.any((id) => !rows.containsKey(id))) {
      _keepOrder = true;
    }
    if (!_keepOrder) {
      _order = rows.keys.toSet();
    } else if (paid.isEmpty && !listEquals(retained, rows.keys.toList())) {
      _order = rows.keys.toSet();
      _keepOrder = false;
    }
    _scope = scope;
    _unpaid = unpaid;
    return [
      for (final id in _order)
        _PaymentSlot(
          key: ValueKey((scope, id)),
          child: KeyedSubtree(
            key: ValueKey((unpaid.contains(id), rows.containsKey(id))),
            child: rows[id] ?? const SizedBox.shrink(),
          ),
        ),
    ];
  }
}

class _PaymentSlot extends StatelessWidget {
  const _PaymentSlot({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    const duration = Duration(milliseconds: 320);
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: const Interval(.25, 1, curve: Curves.easeOut),
      switchOutCurve: const Interval(.25, 1, curve: Curves.easeIn),
      layoutBuilder: (current, previous) => ClipRect(
        clipBehavior: previous.isEmpty ? Clip.none : Clip.hardEdge,
        child: AnimatedSize(
          alignment: Alignment.topCenter,
          duration: duration,
          curve: Curves.easeInOutCubic,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // Keep the same keyed subtree during the fade so the outgoing
              // button keeps its checkmark. Only the new row determines height.
              for (final row in [...previous, ?current])
                Positioned(
                  key: row.key,
                  top: row == current ? null : 0,
                  left: row == current ? null : 0,
                  right: row == current ? null : 0,
                  child: IgnorePointer(
                    ignoring: row != current,
                    child: ExcludeSemantics(
                      excluding: row != current,
                      child: SizedBox(width: double.infinity, child: row),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      child: child,
    );
  }
}

class LedgerAmount extends StatelessWidget {
  const LedgerAmount({
    super.key,
    required this.initial,
    required this.paise,
    required this.style,
  });

  final int initial, paise;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    Widget amount(int value) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(money(value), style: style),
    );

    if (MediaQuery.disableAnimationsOf(context)) return amount(paise);

    // Only the first frame uses the initial value. Updates retarget in place.
    return TweenAnimationBuilder<int>(
      tween: IntTween(begin: initial, end: paise),
      duration: const Duration(milliseconds: 350),
      builder: (_, value, _) => amount(value),
    );
  }
}
