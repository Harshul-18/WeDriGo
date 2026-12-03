import 'package:flutter/material.dart';

import '../../core/format.dart';
import '../theme.dart';
import 'basics.dart';
import 'buttons.dart';
import '../../core/i18n.dart';

/// Opens a bottom sheet in the app's style (grey, rounded top, grabber).
/// The Android back button and gesture close it.
Future<T?> showAppSheet<T>(BuildContext context, WidgetBuilder builder, {bool tall = false}) =>
    showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppSizes.cardRadius))),
      builder: (context) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SizedBox(
            height: tall ? MediaQuery.sizeOf(context).height * 0.9 : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 36,
                  height: 5,
                  decoration: BoxDecoration(color: AppColors.separator, borderRadius: BorderRadius.circular(3)),
                ),
                // Flexible: a long list scrolls inside the sheet instead of overflowing.
                if (tall) Expanded(child: builder(context)) else Flexible(child: builder(context)),
              ],
            ),
          ),
        ),
      ),
    );

/// "Cancel   Title   [action]" at the top of a sheet.
class SheetHeader extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  const SheetHeader(this.title, {super.key, this.actionLabel, this.onAction});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          children: [
            // Side links shrink to fit, so a long word (e.g. "Abbrechen")
            // never wraps letter by letter.
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: TextLink('Cancel', style: AppText.body, onTap: () => Navigator.of(context).pop()),
                ),
              ),
            ),
            Flexible(
              flex: 2,
              child: Text(t(title), style: AppText.headline, textAlign: TextAlign.center, maxLines: 2),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: actionLabel == null
                    ? const SizedBox()
                    : FittedBox(fit: BoxFit.scaleDown, child: TextLink(actionLabel!, style: AppText.headline, onTap: onAction)),
              ),
            ),
          ],
        ),
      );
}

/// Lets the user pick a day: "Today", "Tomorrow", then dates.
Future<DateTime?> pickDay(
  BuildContext context, {
  required List<DateTime> days,
  required DateTime selected,
  required DateTime today,
  String? Function(DateTime day)? note,
}) =>
    showAppSheet<DateTime>(
      context,
      (context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader('Day'),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: InsetCard(children: [
                for (final d in days)
                  ListRow(
                    title: formatRelativeDay(d, today),
                    detail: note?.call(d) ?? (d.difference(today).inDays < 2 ? formatDate(d) : null),
                    checked: d == selected,
                    onTap: () => Navigator.of(context).pop(d),
                  ),
              ]),
            ),
          ),
        ],
      ),
    );

/// Lets the user pick a UTC time in 10-minute steps, from [from] up to
/// (not including) [to], in minutes after midnight.
Future<int?> pickTime(
  BuildContext context, {
  required int selected,
  String title = 'Time',
  int from = 0,
  int to = 24 * 60,
}) {
  final count = (to - from) ~/ 10;
  var current = ((selected - from) ~/ 10).clamp(0, count - 1);
  final controller = FixedExtentScrollController(initialItem: current);
  return showAppSheet<int>(
    context,
    (context) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(title, actionLabel: 'Done', onAction: () => Navigator.of(context).pop(from + current * 10)),
        const Text('UTC', textAlign: TextAlign.center, style: AppText.footnote),
        SizedBox(
          height: 220,
          child: ListWheelScrollView.useDelegate(
            controller: controller,
            itemExtent: 44,
            diameterRatio: 1.4,
            physics: const FixedExtentScrollPhysics(),
            onSelectedItemChanged: (i) => current = i,
            childDelegate: ListWheelChildBuilderDelegate(
              childCount: count,
              builder: (context, i) => Center(child: Text(formatMinutes(from + i * 10), style: AppText.title3)),
            ),
          ),
        ),
        const SizedBox(height: 16),
      ],
    ),
  );
}
