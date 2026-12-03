import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/repositories.dart';
import '../../state/app_state.dart';
import '../screens/unassign_sheet.dart';
import '../theme.dart';
import '../../l10n/tr.dart';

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
        items.add(
          const Padding(
            padding: EdgeInsets.only(left: 16),
            child: Divider(
              height: 0.5,
              thickness: 0.5,
              color: AppColors.separator,
            ),
          ),
        );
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: items,
      ),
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
                        Text(title, style: titleStyle ?? AppText.body),
                        if (detail != null) ...[
                          const SizedBox(height: 2),
                          Text(detail!, style: AppText.subhead),
                        ],
                      ],
                    ),
                  ),
                  if (value != null) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        value!,
                        textAlign: TextAlign.right,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body.copyWith(
                          color: AppColors.secondary,
                        ),
                      ),
                    ),
                  ],
                  if (trailing != null) ...[
                    const SizedBox(width: 8),
                    trailing!,
                  ],
                  if (checked)
                    const Icon(Icons.check, color: AppColors.accent, size: 24),
                  if (chevron)
                    const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Icon(
                        Icons.chevron_right,
                        color: AppColors.grey,
                        size: 22,
                      ),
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
        Expanded(child: Text(text, style: AppText.footnote)),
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
    child: Text(text, style: AppText.footnote),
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

  const StatusCard({
    super.key,
    required this.dot,
    required this.title,
    this.detail,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(AppSizes.cardRadius),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(padding: const EdgeInsets.only(top: 6), child: StatusDot(dot)),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppText.headline),
              if (detail != null) ...[
                const SizedBox(height: 2),
                Text(detail!, style: AppText.subhead),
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
        GestureDetector(
          onLongPress: onLongPress,
          child: Text(title, style: AppText.largeTitle),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(subtitle!, style: AppText.subhead),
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
          Text(tr(label), style: AppText.body.copyWith(color: color)),
        ],
      ),
    ),
  );
}

/// A short message at the bottom of the screen.
void showToast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Everyone on [jobs] and their teammates, once each.
List<AssignedJob> _withTeams(AppState app, List<AssignedJob> jobs) {
  final seen = <String>{};
  return [
    for (final j in jobs)
      for (final m in app.activeTeamFor(j))
        if (seen.add(m.id)) m,
  ];
}

/// One person, or one pair: removed in one tap. Anything more opens the
/// sheet to choose who leaves.
bool _direct(AppState app, List<AssignedJob> people) =>
    people.length == 1 ||
    (people.length == 2 && app.teamKeyOf(people.first) == app.teamKeyOf(people.last));

/// The label of the one Unassign button for [jobs] (a day's jobs for a
/// task, or one job).
String unassignLabel(AppState app, List<AssignedJob> jobs) {
  final people = _withTeams(app, jobs);
  if (people.length == 1) return trf('Unassign {0}', [people.single.assignee]);
  return _direct(app, people)
      ? tr('Unassign both technicians')
      : tr('Unassign technicians…');
}

/// Takes [jobs] back and offers Undo, which puts them back unchanged. With
/// more than one person or pair, a sheet asks who leaves.
Future<void> unassignWithUndo(
  BuildContext context,
  AppState app,
  List<AssignedJob> jobs,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final people = _withTeams(app, jobs);
  if (people.isEmpty) return;
  final List<AssignedJob> removed;
  if (!_direct(app, people)) {
    removed = await showUnassignSheet(context, people);
    if (removed.isEmpty) return; // cancelled
  } else if (people.length == 2) {
    removed = await app.unassignTeam(people.first.id);
  } else if (await app.unassign(people.single.id)) {
    removed = people;
  } else {
    removed = [];
  }
  if (removed.isEmpty) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('A two-person team must be removed together.')),
        ),
      );
    return;
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          trf('{0} from {1}.', [removed.length > 2 ? trf('Unassigned {0} technicians', [removed.length]) : trf('Unassigned {0}', [removed.map((m) => m.assignee).join(' and ')]), removed.first.taskLabel]),
        ),
        duration: const Duration(seconds: 6),
        persist: false, // never cover the status card for long
        action: SnackBarAction(
          label: tr('Undo'),
          textColor: Colors.white,
          onPressed: () => app.restoreJobs(removed),
        ),
      ),
    );
}

/// A simple message dialog in the app's style.
Future<void> showMessage(BuildContext context, String title, String message) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSizes.cardRadius),
        ),
        title: Text(title, style: AppText.headline),
        content: Text(message, style: AppText.body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(
              'OK',
              style: AppText.headline.copyWith(color: AppColors.accent),
            ),
          ),
        ],
      ),
    );

/// A plain-English message for a failed check.
String describeCheckError(Object e) {
  final text = e.toString();
  if (text.contains('No data signal')) {
    return tr('No data signal, and no saved forecast covers this time. Save forecasts while online, or pick a day in the bundled demo data.');
  }
  if (text.contains('no data') ||
      text.contains('returned no data') ||
      text.contains('has no data')) {
    return text;
  }
  return tr('Could not reach the forecast service, and no saved forecast covers this time.');
}

/// Wraps a button so a confirmation can pop up right above it instead of at
/// the bottom of the screen: "Assigned to Max Schulz. Undo". Show it with
/// [showToastAbove] from any context inside the anchor.
class ToastAnchor extends StatefulWidget {
  final Widget child;
  const ToastAnchor({super.key, required this.child});

  @override
  State<ToastAnchor> createState() => ToastAnchorState();
}

class ToastAnchorState extends State<ToastAnchor> {
  final _link = LayerLink();
  OverlayEntry? _entry;
  Timer? _timer;

  void _hide() {
    _timer?.cancel();
    _timer = null;
    _entry?.remove();
    _entry = null;
  }

  /// Shows [message] above the anchor for [duration], with an optional action.
  void show(
    String message, {
    String? actionLabel,
    VoidCallback? onAction,
    Duration duration = const Duration(seconds: 6),
  }) {
    _hide();
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    final box = context.findRenderObject() as RenderBox?;
    final anchorWidth = box?.size.width ?? 320;
    final screen = MediaQuery.sizeOf(context).width;
    // At least wide enough to read; a narrow button gets a bubble lined up
    // with its outer edge so it stays on screen, the arrow under the button.
    final width = anchorWidth.clamp(260.0, 480.0).clamp(0.0, screen - 32);
    final left = box?.localToGlobal(Offset.zero).dx ?? 0;
    final Alignment target;
    final Alignment follower;
    final double arrowX;
    if (width <= anchorWidth) {
      (target, follower, arrowX) = (
        Alignment.topCenter,
        Alignment.bottomCenter,
        width / 2,
      );
    } else if (left + anchorWidth / 2 > screen / 2) {
      (target, follower, arrowX) = (
        Alignment.topRight,
        Alignment.bottomRight,
        width - anchorWidth / 2,
      );
    } else {
      (target, follower, arrowX) = (
        Alignment.topLeft,
        Alignment.bottomLeft,
        anchorWidth / 2,
      );
    }
    _entry = OverlayEntry(
      builder: (_) => Positioned(
        left: 0,
        top: 0,
        width: width,
        child: CompositedTransformFollower(
          link: _link,
          showWhenUnlinked: false,
          targetAnchor: target,
          followerAnchor: follower,
          offset: const Offset(0, -6),
          child: _ToastBubble(
            message: message,
            arrowX: arrowX,
            actionLabel: actionLabel,
            onAction: onAction == null
                ? null
                : () {
                    _hide();
                    onAction();
                  },
          ),
        ),
      ),
    );
    overlay.insert(_entry!);
    _timer = Timer(duration, _hide);
  }

  @override
  void dispose() {
    _hide();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      CompositedTransformTarget(link: _link, child: widget.child);
}

/// The dark bubble with a small arrow pointing down at the button.
class _ToastBubble extends StatelessWidget {
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Where the arrow points, from the bubble's left edge.
  final double arrowX;

  const _ToastBubble({
    required this.message,
    required this.arrowX,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Material(
        key: const ValueKey('toast-above'),
        color: AppColors.text,
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 6, actionLabel == null ? 16 : 4, 6),
          child: Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: Colors.white,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    message,
                    style: AppText.subhead.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (actionLabel != null)
                TextButton(
                  onPressed: onAction,
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    textStyle: AppText.headline,
                  ),
                  child: Text(actionLabel!),
                ),
            ],
          ),
        ),
      ),
      Padding(
        padding: EdgeInsets.only(
          left: (arrowX - 8).clamp(12.0, double.infinity),
        ),
        child: CustomPaint(size: const Size(16, 8), painter: _ArrowPainter()),
      ),
    ],
  );
}

class _ArrowPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = AppColors.text);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Shows [message] above the nearest [ToastAnchor] around [anchor]. Falls back
/// to a snackbar when there is none (or it is gone).
void showToastAbove(
  BuildContext anchor,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
  ScaffoldMessengerState? fallback,
}) {
  final state = anchor.mounted
      ? anchor.findAncestorStateOfType<ToastAnchorState>()
      : null;
  if (state != null && state.mounted) {
    state.show(message, actionLabel: actionLabel, onAction: onAction);
    return;
  }
  (fallback ?? ScaffoldMessenger.maybeOf(anchor))
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 6),
        persist: false,
        action: actionLabel == null || onAction == null
            ? null
            : SnackBarAction(
                label: actionLabel,
                textColor: Colors.white,
                onPressed: onAction,
              ),
      ),
    );
}
