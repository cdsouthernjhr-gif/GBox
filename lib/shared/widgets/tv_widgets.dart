import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/app_services.dart';
import '../../core/theme/app_theme.dart';

/// Whether focus/scale animations are enabled (settings + low-memory mode).
class MotionSettings extends InheritedWidget {
  const MotionSettings({super.key, required this.animate, required this.sounds, required super.child});
  final bool animate;
  final bool sounds;

  static MotionSettings? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<MotionSettings>();

  @override
  bool updateShouldNotify(MotionSettings old) => animate != old.animate || sounds != old.sounds;
}

/// A D-pad/gamepad friendly focusable surface with a clear focus ring and a
/// subtle scale animation. Activates with Enter/Select/DPAD_CENTER/Button A.
class TvFocusable extends StatefulWidget {
  const TvFocusable({
    super.key,
    required this.child,
    this.onSelect,
    this.onLongPress,
    this.onFocus,
    this.autofocus = false,
    this.focusNode,
    this.borderRadius = 14,
    this.scale = 1.04,
    this.padding = EdgeInsets.zero,
    this.color,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onSelect;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocus;
  final bool autofocus;
  final FocusNode? focusNode;
  final double borderRadius;
  final double scale;
  final EdgeInsets padding;
  final Color? color;
  final String? semanticLabel;

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;

  void _select() {
    final motion = MotionSettings.maybeOf(context);
    if (motion?.sounds ?? false) SystemSound.play(SystemSoundType.click);
    widget.onSelect?.call();
  }

  @override
  Widget build(BuildContext context) {
    final palette = GameboxPalette.of(context);
    final animate = MotionSettings.maybeOf(context)?.animate ?? true;
    final radius = BorderRadius.circular(widget.borderRadius);
    final duration = animate ? const Duration(milliseconds: 140) : Duration.zero;

    return Semantics(
      button: widget.onSelect != null,
      label: widget.semanticLabel,
      child: AnimatedScale(
        scale: _focused ? widget.scale : 1,
        duration: duration,
        child: AnimatedContainer(
          duration: duration,
          decoration: BoxDecoration(
            color: widget.color ?? palette.card,
            borderRadius: radius,
            border: Border.all(color: _focused ? palette.focus : Colors.transparent, width: 2.5),
            boxShadow: _focused ? [BoxShadow(color: palette.focus.withValues(alpha: 0.35), blurRadius: 14)] : null,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              focusNode: widget.focusNode,
              autofocus: widget.autofocus,
              borderRadius: radius,
              focusColor: Colors.transparent,
              onTap: widget.onSelect == null ? null : _select,
              onLongPress: widget.onLongPress,
              canRequestFocus: true,
              onFocusChange: (f) {
                setState(() => _focused = f);
                widget.onFocus?.call(f);
                if (f) {
                  Scrollable.ensureVisible(
                    context,
                    alignment: 0.5,
                    duration: animate ? const Duration(milliseconds: 160) : Duration.zero,
                  );
                }
              },
              child: Padding(padding: widget.padding, child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title.toUpperCase(), style: t.titleMedium?.copyWith(letterSpacing: 1.2)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle!, style: t.bodySmall?.copyWith(color: Colors.white60)),
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Phones held sideways and other short screens (under 500 dp high): pages
/// use a compact layout (no subtitles, icon buttons, headers that scroll).
bool isShortScreen(BuildContext context) => MediaQuery.sizeOf(context).height < 500;

/// [TvButton]s below this show only their icon (the label becomes the
/// tooltip and the spoken label).
class IconOnlyButtons extends InheritedWidget {
  const IconOnlyButtons({super.key, required super.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<IconOnlyButtons>() != null;

  @override
  bool updateShouldNotify(IconOnlyButtons oldWidget) => false;
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.label, {super.key, required this.color, this.icon});
  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: color.withValues(alpha: 0.6)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 4)],
        // Shrinks (with an ellipsis) when the space is narrower than the label.
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

/// Honest empty state used when there is no real data yet.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action});
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    // Scrolls when the space is short (phones, small windows) instead of
    // overflowing.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight.isFinite ? box.maxHeight : 0, minWidth: box.maxWidth),
          child: Center(child: _content(t)),
        ),
      ),
    );
  }

  Widget _content(TextTheme t) => Padding(
    padding: const EdgeInsets.all(16),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 460),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 52, color: Colors.white38),
          const SizedBox(height: 12),
          Text(title, style: t.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 6),
          Text(
            message,
            style: t.bodyMedium?.copyWith(color: Colors.white60),
            textAlign: TextAlign.center,
          ),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    ),
  );
}

/// Focusable pill button.
class TvButton extends StatelessWidget {
  const TvButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.autofocus = false,
    this.primary = false,
    this.play = false,
  });
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool autofocus;
  final bool primary;

  /// A Play button: the theme's play colour (orange in Modern Retro).
  final bool play;

  @override
  Widget build(BuildContext context) {
    final palette = GameboxPalette.of(context);
    final enabled = onPressed != null;
    final color = !enabled
        ? palette.surface
        : play
        ? palette.play
        : primary
        ? palette.accent
        : palette.surface;
    if (icon != null && IconOnlyButtons.of(context)) {
      return Tooltip(
        message: label,
        child: TvFocusable(
          autofocus: autofocus,
          onSelect: onPressed,
          borderRadius: 30,
          scale: 1.06,
          color: color,
          semanticLabel: label,
          padding: const EdgeInsets.all(9),
          child: Opacity(opacity: enabled ? 1 : 0.45, child: Icon(icon, size: 20)),
        ),
      );
    }
    return TvFocusable(
      autofocus: autofocus,
      onSelect: onPressed,
      borderRadius: 30,
      scale: 1.06,
      color: !enabled
          ? palette.surface
          : play
          ? palette.play
          : primary
          ? palette.accent
          : palette.surface,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[Icon(icon, size: 18), const SizedBox(width: 6)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Key/value row that shows UNKNOWN for missing values.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key});
  final String label;
  final Object? value;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final text = (value == null || '$value'.isEmpty) ? 'UNKNOWN' : '$value';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 190,
            child: Text(label, style: t.bodyMedium?.copyWith(color: Colors.white60)),
          ),
          Expanded(
            child: Text(
              text,
              style: t.bodyMedium?.copyWith(
                color: text == 'UNKNOWN' ? Colors.orangeAccent : Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Standard page scaffold used inside the launcher shell content area.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.title, this.subtitle, this.actions = const [], required this.child});
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final short = isShortScreen(context);
    return Padding(
      padding: short ? const EdgeInsets.fromLTRB(16, 6, 16, 4) : const EdgeInsets.fromLTRB(24, 16, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(title: title, subtitle: subtitle, actions: actions),
          SizedBox(height: short ? 6 : 14),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// Title, subtitle and actions of a [PageFrame]. On short screens: no
/// subtitle and icon-only actions on the title's line. Pages whose header
/// scrolls with their content use it directly.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.actions = const []});
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    // A section opened as its own page (SubPage) gets a Back button.
    final actions = context.dependOnInheritedWidgetOfExactType<_SubPageScope>() == null
        ? this.actions
        : [
            TvButton(
              label: 'Back',
              icon: Icons.arrow_back_rounded,
              autofocus: true,
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            ...this.actions,
          ];
    if (isShortScreen(context)) {
      return Row(
        children: [
          Expanded(child: Text(title, style: t.titleLarge, maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (actions.isNotEmpty)
            IconOnlyButtons(child: Wrap(spacing: 8, runSpacing: 6, children: actions)),
        ],
      );
    }
    // The title always keeps at least 40% of the width; actions wrap onto
    // a second line instead of squeezing it (1080p TVs are ~960 px wide).
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: t.headlineSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              if (subtitle != null)
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodyMedium?.copyWith(color: Colors.white60),
                ),
            ],
          ),
        ),
        if (actions.isNotEmpty)
          Expanded(
            flex: 3,
            child: Align(
              alignment: Alignment.topRight,
              child: Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 8, children: actions),
            ),
          ),
      ],
    );
  }
}

/// Opens a launcher section screen (e.g. Storage, Controllers) as its own
/// page, with the theme background and a Back button in its [PageFrame].
class SubPage extends StatelessWidget {
  const SubPage({super.key, required this.child});
  final Widget child;

  static Future<void> open(BuildContext context, Widget child) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SubPage(child: child)));

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    body: DecoratedBox(
      decoration: GameboxPalette.of(context).decoration,
      child: SafeArea(
        child: _SubPageScope(child: FocusScope(autofocus: true, child: child)),
      ),
    ),
  );
}

class _SubPageScope extends InheritedWidget {
  const _SubPageScope({required super.child});
  @override
  bool updateShouldNotify(_SubPageScope oldWidget) => false;
}

AppServices servicesOf(BuildContext context) => AppScope.of(context);
