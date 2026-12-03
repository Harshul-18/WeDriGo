import 'package:flutter/material.dart';

import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../theme.dart';
import '../../core/i18n.dart';

/// A white rounded card. Children are separated by inset lines.
class InsetCard extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsets padding;
  final Color color;

  const InsetCard({
    super.key,
    required this.children,
    this.padding = EdgeInsets.zero,
    this.color = AppColors.card,
  });

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        items.add(const Padding(
          padding: EdgeInsets.only(left: 16),
          child: Divider(height: 0.5, thickness: 0.5, color: AppColors.separator),
        ));
      }
      items.add(children[i]);
    }
    return Container(
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        border: Border.all(color: AppColors.cardBorder),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: items),
    );
  }
}

/// One row in an [InsetCard]: title, optional detail below, and a trailing
/// value, checkmark or chevron.
class ListRow extends StatelessWidget {
  final String title;
  final String? detail;
  final Widget? leading;
  final Widget? trailing;
  final String? value;
  final bool checked;
  final bool chevron;
  final bool enabled;
  final VoidCallback? onTap;
  final TextStyle? titleStyle;
  final Color? background;

  const ListRow({
    super.key,
    required this.title,
    this.detail,
    this.leading,
    this.trailing,
    this.value,
    this.checked = false,
    this.chevron = false,
    this.enabled = true,
    this.onTap,
    this.titleStyle,
    this.background,
  });

  @override
  Widget build(BuildContext context) {
    final dim = enabled ? 1.0 : 0.4;
    return Material(
      color: background ?? Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: AppSizes.rowHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Opacity(
              opacity: dim,
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 12)],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(t(title), style: titleStyle ?? AppText.body),
                        if (detail != null) ...[
                          const SizedBox(height: 2),
                          Text(t(detail!), style: AppText.subhead),
                        ],
                      ],
                    ),
                  ),
                  if (value != null) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        t(value!),
                        textAlign: TextAlign.right,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body.copyWith(color: AppColors.secondary),
                      ),
                    ),
                  ],
                  if (trailing != null) ...[const SizedBox(width: 8), trailing!],
                  if (checked) const Icon(Icons.check, color: AppColors.accent, size: 24),
                  if (chevron)
                    const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Icon(Icons.chevron_right, color: AppColors.grey, size: 22),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small grey text above a card.
class SectionHeader extends StatelessWidget {
  final String text;
  final Widget? trailing;

  const SectionHeader(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
        child: Row(
          children: [
            Expanded(child: Text(t(text), style: AppText.footnote)),
            if (trailing != null) trailing!,
          ],
        ),
      );
}

/// Small grey text below a card.
class SectionFooter extends StatelessWidget {
  final String text;

  const SectionFooter(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Text(t(text), style: AppText.footnote),
      );
}

class StatusDot extends StatelessWidget {
  final Color color;
  final double size;

  const StatusDot(this.color, {super.key, this.size = 10});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}

/// A white card with a coloured dot, a black title and grey detail.
class StatusCard extends StatelessWidget {
  final Color dot;
  final String title;
  final String? detail;

  const StatusCard({super.key, required this.dot, required this.title, this.detail});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 6), child: StatusDot(dot)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t(title), style: AppText.headline),
                  if (detail != null) ...[
                    const SizedBox(height: 2),
                    Text(t(detail!), style: AppText.subhead),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
}

/// Large bold title with an optional grey line below.
class LargeTitle extends StatelessWidget {
  final String title;
  final String? subtitle;
  final VoidCallback? onLongPress;

  const LargeTitle(this.title, {super.key, this.subtitle, this.onLongPress});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(onLongPress: onLongPress, child: Text(t(title), style: AppText.largeTitle)),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(t(subtitle!), style: AppText.subhead),
            ],
          ],
        ),
      );
}

/// "‹ Plan": a back link in the top-left corner.
class BackLink extends StatelessWidget {
  final String label;
  final Color color;

  const BackLink(this.label, {super.key, this.color = AppColors.accent});

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).maybePop(),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.arrow_back_ios_new, size: 18, color: color),
              const SizedBox(width: 4),
              Text(t(label), style: AppText.body.copyWith(color: color)),
            ],
          ),
        ),
      );
}

/// A short message at the bottom of the screen.
void showToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t(message))));
}

/// Takes [job] back and offers Undo, which puts it back unchanged.
Future<void> unassignWithUndo(BuildContext context, AppState app, AssignedJob job) async {
  final messenger = ScaffoldMessenger.of(context);
  await app.unassign(job.id);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text('Unassigned ${job.assignee} from ${job.taskLabel}.'),
      duration: const Duration(seconds: 6),
      persist: false, // never cover the status card for long
      action: SnackBarAction(label: 'Undo', textColor: Colors.white, onPressed: () => app.restoreJob(job)),
    ));
}

/// A simple message dialog in the app's style.
Future<void> showMessage(BuildContext context, String title, String message) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppSizes.cardRadius)),
        title: Text(t(title), style: AppText.headline),
        content: Text(t(message), style: AppText.body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('OK', style: AppText.headline.copyWith(color: AppColors.accent)),
          ),
        ],
      ),
    );

/// A plain-English message for a failed check.
String describeCheckError(Object e) {
  final text = e.toString();
  if (text.contains('No data signal')) {
    return t('No data signal, and no saved forecast covers this time. '
        'Save forecasts while online, or pick a day in the bundled demo data.');
  }
  if (text.contains('no data') || text.contains('returned no data') || text.contains('has no data')) {
    return text;
  }
  return t('Could not reach the forecast service, and no saved forecast covers this time.');
}
