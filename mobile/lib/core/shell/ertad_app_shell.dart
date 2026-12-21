import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../state/shell_providers.dart';
import '../theme/ertad_theme.dart';
import 'adaptive_header.dart';
import 'floating_bottom_dock.dart';
import 'shell_l10n.dart';
import 'tab_scroll_registry.dart';

/// Shared universal iOS & Android adaptive scaffold hosting the 5 primary tabs
/// with frosted header/footer, smooth branch fade, scroll-to-top, and unified feedback.
class ErtadAppShell extends ConsumerStatefulWidget {
  final StatefulNavigationShell navigationShell;

  const ErtadAppShell({super.key, required this.navigationShell});

  static String titleForIndex(BuildContext context, int index) {
    return switch (index) {
      0 => shellTr(context, 'nav_status', fallback: 'Status'),
      1 => shellTr(context, 'nav_messages', fallback: 'Messages'),
      2 => shellTr(context, 'nav_home', fallback: 'Home'),
      3 => shellTr(context, 'nav_tasks', fallback: 'Tasks'),
      4 => shellTr(context, 'nav_polls', fallback: 'Polls'),
      _ => 'ERTAD',
    };
  }

  @override
  ConsumerState<ErtadAppShell> createState() => _ErtadAppShellState();
}

class _ErtadAppShellState extends ConsumerState<ErtadAppShell>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final notifier = ref.read(shellSessionProvider.notifier);
    if (state == AppLifecycleState.resumed) {
      notifier.resumeRealtime();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      notifier.pauseRealtime();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final session = ref.watch(shellSessionProvider);
    final scrollRegistry = ref.watch(tabScrollRegistryProvider);
    final idx = widget.navigationShell.currentIndex;
    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: p.isDark ? Brightness.light : Brightness.dark,
      statusBarBrightness: p.isDark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: p.isDark
          ? Brightness.light
          : Brightness.dark,
      systemNavigationBarContrastEnforced: false,
      systemStatusBarContrastEnforced: false,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: overlayStyle,
      child: Scaffold(
        backgroundColor: p.background,
        extendBody: true,
        extendBodyBehindAppBar: true,
        body: Stack(
            children: [
              TweenAnimationBuilder<double>(
                key: ValueKey<int>(idx),
                tween: Tween<double>(begin: 0.94, end: 1.0),
                duration: const Duration(milliseconds: 170),
                curve: Curves.easeOutCubic,
                builder: (context, value, child) {
                  return Opacity(
                    opacity: value,
                    child: Transform.translate(
                      offset: Offset(0, (1.0 - value) * 48),
                      child: child,
                    ),
                  );
                },
                child: widget.navigationShell,
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AdaptiveHeader(
                  title: ErtadAppShell.titleForIndex(context, idx),
                ),
              ),
            ],
          ),
        bottomNavigationBar: FloatingBottomDock(
          currentIndex: idx,
          messagesBadge: session.unreadMessagesCount + session.unreadInboxCount,
          tasksBadge: session.openWorkCount + session.upcomingEvents48h,
          pollsBadge: session.openDecisionsCount,
          onReselect: (tabIdx) => scrollRegistry.scrollToTop(tabIdx),
          onTap: (target) {
            if (target != widget.navigationShell.currentIndex) {
              ref.read(shellSessionProvider.notifier).maybeRefreshOnTabSwitch();
            }
            widget.navigationShell.goBranch(
              target,
              initialLocation: target == widget.navigationShell.currentIndex,
            );
          },
        ),
      ),
    );
  }
}
