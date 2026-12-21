import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shimmer/shimmer.dart';

import '../theme/ertad_theme.dart';

enum ErtadTone { neutral, primary, secondary, success, warning, danger }

/// Tonal 1px-hairline card following ERTAD 2026 visual grammar.
class ErtadSurfaceCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? backgroundColor;
  final Color? borderColor;
  final double radius;
  final bool elevatedShadow;

  const ErtadSurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.backgroundColor,
    this.borderColor,
    this.radius = 20,
    this.elevatedShadow = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radius),
      side: BorderSide(color: borderColor ?? p.hairline, width: 1),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: elevatedShadow ? p.cardShadow : const <BoxShadow>[],
      ),
      child: Material(
        color: backgroundColor ?? p.surface,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: onTap == null
            ? Padding(padding: padding, child: child)
            : InkWell(
                onTap: onTap,
                child: Padding(padding: padding, child: child),
              ),
      ),
    );
  }
}

Color ertadToneColor(ErtadPalette p, ErtadTone tone) => switch (tone) {
  ErtadTone.primary => p.primary,
  ErtadTone.secondary => p.secondary,
  ErtadTone.success => p.success,
  ErtadTone.warning => p.warning,
  ErtadTone.danger => p.danger,
  ErtadTone.neutral => p.muted,
};

Color ertadToneSoftColor(ErtadPalette p, ErtadTone tone) => switch (tone) {
  ErtadTone.primary => p.primarySoft,
  ErtadTone.secondary => p.secondarySoft,
  ErtadTone.success => p.success.withValues(alpha: p.isDark ? 0.16 : 0.10),
  ErtadTone.warning => p.warning.withValues(alpha: p.isDark ? 0.16 : 0.11),
  ErtadTone.danger => p.danger.withValues(alpha: p.isDark ? 0.16 : 0.10),
  ErtadTone.neutral => p.elevated,
};

/// High-contrast WCAG AA semantic badge/pill.
class ErtadStatusPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final ErtadTone tone;

  const ErtadStatusPill({
    super.key,
    required this.label,
    this.icon,
    this.tone = ErtadTone.neutral,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final fg = ertadToneColor(p, tone);
    final bg = ertadToneSoftColor(p, tone);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.25), width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: fg),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: fg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Responsive wrapper limiting content width to 640dp on tablet/wide viewports.
class ErtadResponsiveContainer extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool shrinkWrapHeight;

  const ErtadResponsiveContainer({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.shrinkWrapHeight = false,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: shrinkWrapHeight ? 1.0 : null,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Standardized empty / filtered-empty / error / unavailable panel with optional Retry.
class ErtadEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;
  final ErtadTone tone;

  const ErtadEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
    this.tone = ErtadTone.neutral,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final accent = ertadToneColor(p, tone);

    return SizedBox(
      width: double.infinity,
      child: ErtadSurfaceCard(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 26, color: accent),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

/// Reusable non-blocking offline or warning banner with accessible touch target.
class ErtadStateBanner extends StatelessWidget {
  final IconData icon;
  final String message;
  final ErtadTone tone;
  final String? actionLabel;
  final VoidCallback? onAction;

  const ErtadStateBanner({
    super.key,
    required this.icon,
    required this.message,
    this.tone = ErtadTone.warning,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final fg = switch (tone) {
      ErtadTone.danger => p.danger,
      ErtadTone.warning => p.warning,
      ErtadTone.success => p.success,
      _ => p.primary,
    };

    final stackVertical =
        actionLabel != null &&
        onAction != null &&
        (message.length > 30 || actionLabel!.length > 10);

    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: fg.withValues(alpha: p.isDark ? 0.16 : 0.10),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: fg.withValues(alpha: 0.30)),
        ),
        child: stackVertical
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(icon, size: 18, color: fg),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          message,
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: p.text),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 38),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        backgroundColor: fg.withValues(
                          alpha: p.isDark ? 0.22 : 0.14,
                        ),
                        foregroundColor: fg,
                        shape: const StadiumBorder(),
                      ),
                      onPressed: onAction,
                      child: Text(
                        actionLabel!,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: fg,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  Icon(icon, size: 18, color: fg),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: p.text),
                    ),
                  ),
                  if (actionLabel != null && onAction != null)
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 44),
                        foregroundColor: fg,
                      ),
                      onPressed: onAction,
                      child: Text(actionLabel!),
                    ),
                ],
              ),
      ),
    );
  }
}

/// Tonal shimmer placeholders tuned for both light and dark themes.
class ErtadSkeletonList extends StatelessWidget {
  final int count;

  const ErtadSkeletonList({super.key, this.count = 3});

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return Shimmer.fromColors(
      baseColor: p.elevated,
      highlightColor: p.surface,
      child: Column(
        children: List.generate(
          count,
          (i) => Padding(
            padding: EdgeInsets.only(bottom: i == count - 1 ? 0 : 12),
            child: Container(
              height: 92,
              decoration: BoxDecoration(
                color: p.elevated,
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Tonal rounded square/circle icon container for rich icon-driven cards.
class ErtadIconCircle extends StatelessWidget {
  final IconData icon;
  final ErtadTone tone;
  final double size;
  final double iconSize;
  final double radius;

  const ErtadIconCircle({
    super.key,
    required this.icon,
    this.tone = ErtadTone.primary,
    this.size = 40,
    this.iconSize = 20,
    this.radius = 12,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: ertadToneSoftColor(p, tone),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(icon, size: iconSize, color: ertadToneColor(p, tone)),
    );
  }
}

/// Unified section header with semantic icon, title, and optional trailing label/action.
class ErtadSectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final ErtadTone tone;
  final Widget? trailing;

  const ErtadSectionHeader({
    super.key,
    required this.icon,
    required this.title,
    this.tone = ErtadTone.primary,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          Icon(icon, size: 18, color: ertadToneColor(p, tone)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

/// Compact 2x2 grid metric card inspired by flagship cards without V2 XP/ranks.
class ErtadMetricTile extends StatelessWidget {
  final String label;
  final String value;
  final String? sublabel;
  final IconData icon;
  final IconData? subIcon;
  final ErtadTone tone;
  final VoidCallback? onTap;

  const ErtadMetricTile({
    super.key,
    required this.label,
    required this.value,
    this.sublabel,
    required this.icon,
    this.subIcon,
    this.tone = ErtadTone.primary,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final accent = ertadToneColor(p, tone);

    return ErtadSurfaceCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium?.copyWith(color: p.muted),
                ),
              ),
              const SizedBox(width: 6),
              ErtadIconCircle(
                icon: icon,
                tone: tone,
                size: 30,
                iconSize: 17,
                radius: 10,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
            ),
          ),
          if (sublabel != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                if (subIcon != null) ...[
                  Icon(subIcon, size: 14, color: accent),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    sublabel!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: accent,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Circular progress ring summary card cherry-picked for active focus & turnout.
class ErtadProgressRingCard extends StatelessWidget {
  final double progress;
  final String centerLabel;
  final String title;
  final String subtitle;
  final String? badgeText;
  final ErtadTone tone;
  final VoidCallback? onTap;

  const ErtadProgressRingCard({
    super.key,
    required this.progress,
    required this.centerLabel,
    required this.title,
    required this.subtitle,
    this.badgeText,
    this.tone = ErtadTone.primary,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final accent = ertadToneColor(p, tone);

    return ErtadSurfaceCard(
      onTap: onTap,
      backgroundColor: p.isDark
          ? p.surface
          : p.elevated.withValues(alpha: 0.68),
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: p.hairline),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 36,
                  height: 36,
                  child: CircularProgressIndicator(
                    value: progress.clamp(0.0, 1.0),
                    strokeWidth: 4,
                    strokeCap: StrokeCap.round,
                    backgroundColor: p.hairline,
                    valueColor: AlwaysStoppedAnimation<Color>(accent),
                  ),
                ),
                Text(
                  centerLabel,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: p.text,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (badgeText != null) ...[
                      const SizedBox(width: 8),
                      ErtadStatusPill(label: badgeText!, tone: tone),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Timeline item with vertical hairline connector for activity & contribution history.
class ErtadTimelineTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? badgeLabel;
  final String? trailingValue;
  final String? timeLabel;
  final ErtadTone tone;
  final bool isLast;
  final VoidCallback? onTap;

  const ErtadTimelineTile({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.badgeLabel,
    this.trailingValue,
    this.timeLabel,
    this.tone = ErtadTone.primary,
    this.isLast = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final accent = ertadToneColor(p, tone);

    final row = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              ErtadIconCircle(
                icon: icon,
                tone: tone,
                size: 32,
                iconSize: 16,
                radius: 999,
              ),
              if (!isLast)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: p.hairline,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 0 : 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.titleMedium?.copyWith(fontSize: 14),
                        ),
                      ),
                      if (trailingValue != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          trailingValue!,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: accent,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ],
                      if (onTap != null) ...[
                        const SizedBox(width: 4),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: p.muted,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (badgeLabel != null || timeLabel != null) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (badgeLabel != null)
                          ErtadStatusPill(label: badgeLabel!, tone: tone),
                        if (badgeLabel != null && timeLabel != null)
                          const SizedBox(width: 8),
                        if (timeLabel != null)
                          Text(
                            timeLabel!,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: p.muted,
                                  fontFamily: 'monospace',
                                ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return row;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 2),
          child: row,
        ),
      ),
    );
  }
}

/// Standardized bottom-sheet top chrome with drag handle, icon, title, and 48dp X button.
class ErtadModalSheetHeader extends StatelessWidget {
  final String title;
  final IconData? icon;
  final ErtadTone tone;
  final String closeTooltip;

  const ErtadModalSheetHeader({
    super.key,
    required this.title,
    this.icon,
    this.tone = ErtadTone.primary,
    this.closeTooltip = 'Close',
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: p.hairline,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            if (icon != null) ...[
              ErtadIconCircle(
                icon: icon!,
                tone: tone,
                size: 36,
                iconSize: 19,
                radius: 11,
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontSize: 18,
                  height: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            IconButton(
              tooltip: closeTooltip,
              style: IconButton.styleFrom(
                backgroundColor: p.elevated,
                minimumSize: const Size(48, 48),
              ),
              icon: Icon(Icons.close_rounded, color: p.text, size: 20),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ],
    );
  }
}

/// Unified subpage scaffold enforcing consistent Back/Close chrome and palette.
class ErtadSubpageScaffold extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget body;
  final List<Widget>? actions;
  final Widget? bottomBar;
  final bool closeStyle;
  final Future<bool> Function()? onCloseRequested;

  const ErtadSubpageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.actions,
    this.bottomBar,
    this.closeStyle = false,
    this.onCloseRequested,
  });

  Future<void> _handleExit(BuildContext context) async {
    final nav = Navigator.of(context);
    if (onCloseRequested != null) {
      final allow = await onCloseRequested!();
      if (!allow) return;
    }
    if (nav.canPop()) {
      nav.pop();
    } else if (context.mounted) {
      GoRouter.maybeOf(context)?.go('/home');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return PopScope(
      canPop: onCloseRequested == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleExit(context);
        }
      },
      child: Scaffold(
        backgroundColor: p.background,
        appBar: AppBar(
          backgroundColor: p.surface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Container(height: 1, color: p.hairline),
          ),
          leading: IconButton(
            tooltip: closeStyle ? 'Close' : 'Back',
            icon: Icon(
              closeStyle ? Icons.close_rounded : Icons.arrow_back_rounded,
              color: p.text,
            ),
            onPressed: () => _handleExit(context),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
          actions: actions,
        ),
        body: SafeArea(
          top: false,
          child: ErtadResponsiveContainer(child: body),
        ),
        bottomNavigationBar: bottomBar == null
            ? null
            : Container(
                decoration: BoxDecoration(
                  color: p.surface,
                  border: Border(top: BorderSide(color: p.hairline)),
                ),
                child: SafeArea(
                  top: false,
                  child: ErtadResponsiveContainer(
                    shrinkWrapHeight: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: bottomBar!,
                  ),
                ),
              ),
      ),
    );
  }
}

/// Consistent horizontal filter chip strip shared across Polls, Messages, and Tasks tabs.
class ErtadTabFilterBar extends StatelessWidget {
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget? trailing;

  const ErtadTabFilterBar({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: List.generate(labels.length, (i) {
                return Padding(
                  padding: EdgeInsets.only(
                    right: i == labels.length - 1 ? 0 : 8,
                  ),
                  child: ChoiceChip(
                    label: Text(labels[i]),
                    selected: selectedIndex == i,
                    onSelected: (_) => onSelected(i),
                  ),
                );
              }),
            ),
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ],
    );
  }
}

/// Descriptor for a single segment inside [ErtadCategoryBar].
@immutable
class ErtadCategoryItem {
  final String label;
  final int badgeCount;

  const ErtadCategoryItem({required this.label, this.badgeCount = 0});
}

/// Horizontally scrollable tonal segmented category bar with crisp, non-shrinking labels.
class ErtadCategoryBar extends StatelessWidget {
  final List<ErtadCategoryItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  const ErtadCategoryBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;

    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final fitEvenly = items.length <= 3 && textScale <= 1.3;

    Widget buildButton(int i, {required bool flushSegment}) {
      final cat = items[i];
      final selected = i == selectedIndex;
      final labelRow = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            cat.label,
            maxLines: 1,
            softWrap: false,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: selected ? p.primary : p.muted,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
          if (cat.badgeCount > 0 && !selected) ...[
            const SizedBox(width: 6),
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: p.danger,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      );

      return Material(
        color: selected ? p.surface : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        elevation: selected ? 1.5 : 0,
        shadowColor: Colors.black.withValues(alpha: 0.08),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onSelected(i),
          child: Container(
            constraints: const BoxConstraints(minHeight: 42),
            padding: EdgeInsets.symmetric(
              horizontal: flushSegment ? (items.length >= 4 ? 4 : 6) : 14,
              vertical: 8,
            ),
            child: Center(
              child: flushSegment
                  ? FittedBox(fit: BoxFit.scaleDown, child: labelRow)
                  : labelRow,
            ),
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: p.elevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.hairline, width: 1),
      ),
      child: fitEvenly
          ? Row(
              children: [
                for (int i = 0; i < items.length; i++) ...[
                  Expanded(child: buildButton(i, flushSegment: true)),
                  if (i < items.length - 1) const SizedBox(width: 4),
                ],
              ],
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < items.length; i++) ...[
                    buildButton(i, flushSegment: false),
                    if (i < items.length - 1) const SizedBox(width: 4),
                  ],
                ],
              ),
            ),
    );
  }
}

/// Standardized tab scroll view with unified header/dock clearance and Pull-to-Refresh.
class ErtadTabScrollView extends StatelessWidget {
  final ScrollController? controller;
  final Future<void> Function() onRefresh;
  final List<Widget> children;

  const ErtadTabScrollView({
    super.key,
    this.controller,
    required this.onRefresh,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final padding = MediaQuery.viewPaddingOf(context);
    final topReserve = padding.top + 80;
    final bottomReserve = padding.bottom + 124;

    return RefreshIndicator(
      color: p.primary,
      edgeOffset: topReserve - 8,
      onRefresh: onRefresh,
      child: ListView(
        controller: controller,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, topReserve, 16, bottomReserve),
        children: [
          ErtadResponsiveContainer(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}

/// Unified text-input modal bottom sheet keeping safe controller disposal
/// and automatic keyboard inset clearance.
Future<String?> showErtadTextInputDialog(
  BuildContext context, {
  required String title,
  required String hintText,
  required String cancelLabel,
  required String confirmLabel,
  String? initialValue,
  String? destructiveLabel,
  String? destructiveValue,
  TextInputType keyboardType = TextInputType.text,
  TextCapitalization textCapitalization = TextCapitalization.none,
  bool uppercaseResult = false,
}) {
  return showModalBottomSheet<String>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ErtadTextInputSheet(
      title: title,
      hintText: hintText,
      cancelLabel: cancelLabel,
      confirmLabel: confirmLabel,
      initialValue: initialValue,
      destructiveLabel: destructiveLabel,
      destructiveValue: destructiveValue,
      keyboardType: keyboardType,
      textCapitalization: textCapitalization,
      uppercaseResult: uppercaseResult,
    ),
  );
}

class _ErtadTextInputSheet extends StatefulWidget {
  final String title;
  final String hintText;
  final String cancelLabel;
  final String confirmLabel;
  final String? initialValue;
  final String? destructiveLabel;
  final String? destructiveValue;
  final TextInputType keyboardType;
  final TextCapitalization textCapitalization;
  final bool uppercaseResult;

  const _ErtadTextInputSheet({
    required this.title,
    required this.hintText,
    required this.cancelLabel,
    required this.confirmLabel,
    this.initialValue,
    this.destructiveLabel,
    this.destructiveValue,
    required this.keyboardType,
    required this.textCapitalization,
    required this.uppercaseResult,
  });

  @override
  State<_ErtadTextInputSheet> createState() => _ErtadTextInputSheetState();
}

class _ErtadTextInputSheetState extends State<_ErtadTextInputSheet> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue ?? '',
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _controller.text.trim();
    Navigator.of(context).pop(widget.uppercaseResult ? raw.toUpperCase() : raw);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ErtadModalSheetHeader(
              icon: Icons.edit_outlined,
              title: widget.title,
              closeTooltip: widget.cancelLabel,
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: widget.keyboardType,
              textCapitalization: widget.textCapitalization,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: widget.hintText,
              ),
            ),
            if (widget.destructiveLabel != null &&
                widget.destructiveValue != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () =>
                      Navigator.of(context).pop(widget.destructiveValue),
                  icon: Icon(Icons.delete_outline_rounded, size: 18, color: p.danger),
                  label: Text(
                    widget.destructiveLabel!,
                    style: TextStyle(color: p.danger),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(widget.cancelLabel),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _submit,
                    child: Text(widget.confirmLabel),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Option model for [ErtadSelectField], [showErtadPickerSheet], and [showErtadChoiceSheet].
class ErtadSelectOption<T> {
  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;

  const ErtadSelectOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
  });
}

class _ErtadPickerSelection<T> {
  final T value;
  const _ErtadPickerSelection(this.value);
}

/// Unified bottom-sheet picker replacing unstyled Dropdown menus across the app.
Future<T?> showErtadChoiceSheet<T>(
  BuildContext context, {
  required String title,
  required List<ErtadSelectOption<T>> options,
  T? currentValue,
  IconData icon = Icons.list_alt_rounded,
  String? searchHint,
}) async {
  final res = await showErtadPickerSheet<T>(
    context,
    title: title,
    options: options,
    currentValue: currentValue,
    hasSelection: currentValue != null,
    icon: icon,
    searchHint: searchHint,
  );
  return res?.$1;
}

/// Internal record-returning picker distinguishing "cancelled" (`null`) from picking `null`.
Future<(T,)?> showErtadPickerSheet<T>(
  BuildContext context, {
  required String title,
  required List<ErtadSelectOption<T>> options,
  T? currentValue,
  bool hasSelection = true,
  IconData icon = Icons.tune_rounded,
  String? searchHint,
}) async {
  final picked = await showModalBottomSheet<_ErtadPickerSelection<T>>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => _ErtadPickerSheet<T>(
      title: title,
      options: options,
      currentValue: currentValue,
      hasSelection: hasSelection,
      icon: icon,
      searchHint: searchHint,
    ),
  );
  if (picked == null) return null;
  return (picked.value,);
}

class _ErtadPickerSheet<T> extends StatefulWidget {
  final String title;
  final List<ErtadSelectOption<T>> options;
  final T? currentValue;
  final bool hasSelection;
  final IconData icon;
  final String? searchHint;

  const _ErtadPickerSheet({
    required this.title,
    required this.options,
    required this.currentValue,
    required this.hasSelection,
    required this.icon,
    this.searchHint,
  });

  @override
  State<_ErtadPickerSheet<T>> createState() => _ErtadPickerSheetState<T>();
}

class _ErtadPickerSheetState<T> extends State<_ErtadPickerSheet<T>> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final showSearch = widget.options.length >= 8;
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.options
        : widget.options
              .where(
                (o) =>
                    o.label.toLowerCase().contains(q) ||
                    (o.subtitle?.toLowerCase().contains(q) ?? false),
              )
              .toList(growable: false);
    final maxSheetHeight = MediaQuery.sizeOf(context).height * 0.72;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxSheetHeight),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            12,
            16,
            12 + MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ErtadModalSheetHeader(
                icon: widget.icon,
                title: widget.title,
              ),
              if (showSearch) ...[
                const SizedBox(height: 12),
                TextField(
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    hintText: widget.searchHint ?? 'ძიება / Search',
                    isDense: true,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Flexible(
                child: filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: Text(
                            '—',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(color: p.muted),
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (ctx, idx) {
                          final opt = filtered[idx];
                          final selected =
                              widget.hasSelection &&
                              opt.value == widget.currentValue;
                          return Material(
                            color: selected ? p.primarySoft : p.elevated,
                            borderRadius: BorderRadius.circular(14),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => Navigator.of(ctx).pop(
                                _ErtadPickerSelection<T>(opt.value),
                              ),
                              child: Container(
                                constraints: const BoxConstraints(minHeight: 50),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 11,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: selected
                                        ? p.primary.withValues(alpha: 0.45)
                                        : p.hairline,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    if (opt.icon != null) ...[
                                      Icon(
                                        opt.icon,
                                        size: 20,
                                        color: selected ? p.primary : p.muted,
                                      ),
                                      const SizedBox(width: 12),
                                    ],
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            opt.label,
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodyLarge
                                                ?.copyWith(
                                                  fontWeight: selected
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: selected
                                                      ? p.primary
                                                      : p.text,
                                                ),
                                          ),
                                          if (opt.subtitle != null &&
                                              opt.subtitle!.isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              opt.subtitle!,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(color: p.muted),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    if (selected)
                                      Icon(
                                        Icons.check_rounded,
                                        size: 20,
                                        color: p.primary,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Unified form selector field that opens a rounded, searchable modal sheet
/// instead of a raw Material dropdown menu.
class ErtadSelectField<T> extends StatelessWidget {
  final String label;
  final String? hintText;
  final T? value;
  final bool hasSelection;
  final List<ErtadSelectOption<T>> options;
  final ValueChanged<T>? onChanged;
  final IconData sheetIcon;
  final String? searchHint;
  final bool enabled;

  const ErtadSelectField({
    super.key,
    required this.label,
    this.hintText,
    required this.value,
    this.hasSelection = true,
    required this.options,
    required this.onChanged,
    this.sheetIcon = Icons.tune_rounded,
    this.searchHint,
    this.enabled = true,
  });

  ErtadSelectOption<T>? _selectedOption() {
    if (!hasSelection) return null;
    for (final opt in options) {
      if (opt.value == value) return opt;
    }
    return null;
  }

  Future<void> _openPicker(BuildContext context) async {
    if (!enabled || onChanged == null || options.isEmpty) return;
    FocusScope.of(context).unfocus();
    final res = await showErtadPickerSheet<T>(
      context,
      title: label,
      options: options,
      currentValue: value,
      hasSelection: hasSelection,
      icon: sheetIcon,
      searchHint: searchHint,
    );
    if (res != null) {
      onChanged!(res.$1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final selected = _selectedOption();
    final effectiveHint = hintText == label ? null : hintText;
    final displayText = selected?.label ?? effectiveHint ?? '';
    final isPlaceholder = selected == null;

    return Semantics(
      button: true,
      enabled: enabled && onChanged != null,
      label: label,
      value: displayText.isNotEmpty ? displayText : label,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: enabled && onChanged != null ? () => _openPicker(context) : null,
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            suffixIcon: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: enabled ? p.muted : p.muted.withValues(alpha: 0.45),
            ),
          ),
          isEmpty: isPlaceholder && displayText.isEmpty,
          child: displayText.isEmpty
              ? const SizedBox.shrink()
              : Row(
                  children: [
                    if (selected?.icon != null) ...[
                      Icon(selected!.icon, size: 18, color: p.primary),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        displayText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: isPlaceholder ? p.muted : p.text,
                        ),
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Unified modal confirmation bottom sheet replacing scattered AlertDialog prompts.
Future<bool> showErtadConfirmSheet(
  BuildContext context, {
  required String title,
  required String body,
  required String cancelLabel,
  required String confirmLabel,
  IconData icon = Icons.help_outline_rounded,
  bool destructive = false,
}) async {
  final res = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final p = ctx.ertad;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ErtadModalSheetHeader(
                icon: icon,
                tone: destructive ? ErtadTone.danger : ErtadTone.primary,
                title: title,
                closeTooltip: cancelLabel,
              ),
              const SizedBox(height: 10),
              Text(
                body,
                style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(color: p.muted),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: Text(cancelLabel),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      style: destructive
                          ? FilledButton.styleFrom(backgroundColor: p.danger)
                          : null,
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: Text(confirmLabel),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
  return res == true;
}

/// Compact right-aligned tonal stadium CTA pill replacing full-width action bars.
class ErtadCompactActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  const ErtadCompactActionPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerRight,
      child: FilledButton.tonalIcon(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 42),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: const StadiumBorder(),
        ),
        icon: Icon(icon, size: 18),
        label: Text(label),
      ),
    );
  }
}
