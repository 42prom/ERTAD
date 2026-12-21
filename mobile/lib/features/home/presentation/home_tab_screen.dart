import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/app_config.dart';
import '../../../core/feedback/ertad_feedback.dart';
import '../../../core/shell/org_context_sheet.dart';
import '../../../core/shell/shell_l10n.dart';
import '../../../core/shell/tab_scroll_registry.dart';
import '../../../core/state/feed_providers.dart';
import '../../../core/state/shell_providers.dart';
import '../../../core/theme/ertad_theme.dart';
import '../../../core/widgets/ertad_ui.dart';
import '../../../models/feed_item.dart';
import '../../../models/verification_models.dart';
import '../../../screens/enrollment/intro_screen.dart';
import '../../../screens/enrollment/liveness_screen.dart';
import '../../../widgets/territory_admission_sheet.dart';
import 'group_reviews_sheet.dart';
import 'widgets/feed_composer_sheet.dart';
import 'widgets/feed_poll_card.dart';
import 'widgets/feed_post_card.dart';
import 'widgets/feed_work_card.dart';

/// Center Home tab (index 2): ERTAD Civic Stream (ADR-018).
class HomeTabScreen extends ConsumerWidget {
  final ValueChanged<int>? onSwitchTab;

  const HomeTabScreen({super.key, this.onSwitchTab});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.ertad;
    final session = ref.watch(shellSessionProvider);
    final feed = ref.watch(civicFeedProvider);
    final feedNotifier = ref.read(civicFeedProvider.notifier);
    final controller = ref.watch(tabScrollRegistryProvider).controllerFor(2);

    final canCompose =
        !feed.restricted &&
        feed.units.any((u) => u.canPostUnit || u.canPostDescendants) &&
        (!session.isLiveConnected ||
            session.m4AssuranceLevel == 'biometric_verified');

    return ErtadTabScrollView(
      controller: controller,
      onRefresh: () async {
        await Future.wait([
          ref.read(shellSessionProvider.notifier).refreshWorkspace(),
          feedNotifier.refresh(),
        ]);
        if (!context.mounted) return;
        if (ref.read(shellSessionProvider).isOffline) {
          ref
              .read(ertadFeedbackProvider.notifier)
              .showWarning(
                shellTr(
                  context,
                  'session_check_unavailable',
                  fallback:
                      'Connection unavailable. Pull down to retry syncing.',
                ),
              );
        }
      },
      children: [
        if (session.isOffline) ...[
          ErtadStateBanner(
            icon: Icons.cloud_off_rounded,
            tone: ErtadTone.warning,
            message: shellTr(
              context,
              'session_check_unavailable',
              fallback: 'Connection unavailable. Pull down to retry syncing.',
            ),
            actionLabel: shellTr(context, 'retry', fallback: 'Retry'),
            onAction: () {
              final notifier = ref.read(shellSessionProvider.notifier);
              if (!kReleaseMode &&
                  !session.isLiveConnected &&
                  AppConfig.devWorkspace) {
                notifier.connectDevSession();
              } else {
                notifier.refreshWorkspace();
                feedNotifier.refresh();
              }
            },
          ),
          const SizedBox(height: 12),
        ],

        if (session.pendingOfflineActionsCount > 0) ...[
          ErtadStateBanner(
            icon: Icons.cloud_upload_outlined,
            tone: ErtadTone.primary,
            message:
                '${session.pendingOfflineActionsCount} ${shellTr(context, 'offline_queue_banner_suffix', fallback: 'queued offline actions pending sync.')}',
            actionLabel: shellTr(
              context,
              'offline_queue_sync_now',
              fallback: 'Sync now',
            ),
            onAction: () async {
              final res = await ref
                  .read(shellSessionProvider.notifier)
                  .syncOfflineQueue();
              if (!context.mounted) return;
              if (res.flushed > 0) {
                ref
                    .read(ertadFeedbackProvider.notifier)
                    .showSuccess(
                      '${shellTr(context, 'offline_queue_synced_ok', fallback: 'Synced queued actions')}: ${res.flushed}',
                    );
              } else if (res.remaining > 0) {
                ref
                    .read(ertadFeedbackProvider.notifier)
                    .showWarning(
                      shellTr(
                        context,
                        'offline_queue_still_offline',
                        fallback: 'Still offline — queued actions preserved.',
                      ),
                    );
              }
            },
          ),
          const SizedBox(height: 12),
        ],

        if (session.isLiveConnected &&
            session.m4AssuranceLevel != 'biometric_verified') ...[
          ErtadStateBanner(
            icon: Icons.verified_user_outlined,
            tone: ErtadTone.primary,
            message: shellTr(
              context,
              'zt_banner_home',
              fallback:
                  'Complete eID biometric verification to unlock chats, voting, and tasks.',
            ),
            actionLabel: shellTr(
              context,
              'profile_verify_cta',
              fallback: 'Verify identity',
            ),
            onAction: () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(builder: (_) => const IntroScreen()),
            ),
          ),
          const SizedBox(height: 12),
        ] else if (session.isLiveConnected && session.m4NeedsSelfieReauth) ...[
          ErtadStateBanner(
            icon: Icons.face_retouching_natural_rounded,
            tone: ErtadTone.warning,
            message:
                '${shellTr(context, 'm4_reauth_banner_title', fallback: 'New device detected')} — ${shellTr(context, 'm4_reauth_banner_body', fallback: 'Confirm with a 3-second selfie — no ID scan needed.')}',
            actionLabel: shellTr(
              context,
              'm4_reauth_cta',
              fallback: 'Verify with selfie',
            ),
            onAction: () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(
                builder: (_) => LivenessScreen(
                  policy: VerificationPolicy.defaultFirstParty(),
                  enrollmentSessionId: 'm4-reauth',
                  docPortraitBase64: '',
                  m4Mode: true,
                  reauthOnly: true,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],

        // 0-org Onboarding Checklist Card for brand-new Google / unjoined members
        if (session.isLiveConnected && !session.hasOrganization) ...[
          ErtadSurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const ErtadIconCircle(
                      icon: Icons.rocket_launch_outlined,
                      tone: ErtadTone.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            shellTr(
                              context,
                              'onboarding_title',
                              fallback: 'Welcome to ERTAD',
                            ),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            shellTr(
                              context,
                              'onboarding_subtitle',
                              fallback: 'Complete these steps to join a group:',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    session.m4AssuranceLevel == 'biometric_verified'
                        ? Icons.verified_rounded
                        : Icons.badge_outlined,
                    color: session.m4AssuranceLevel == 'biometric_verified'
                        ? p.success
                        : p.primary,
                  ),
                  title: Text(
                    shellTr(
                      context,
                      'onboarding_step_eid',
                      fallback: '1. Verify identity (eID)',
                    ),
                  ),
                  trailing: session.m4AssuranceLevel == 'biometric_verified'
                      ? null
                      : const Icon(Icons.chevron_right_rounded),
                  onTap: session.m4AssuranceLevel == 'biometric_verified'
                      ? null
                      : () => Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const IntroScreen(),
                          ),
                        ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.add_location_alt_outlined,
                    color: p.primary,
                  ),
                  title: Text(
                    shellTr(
                      context,
                      'onboarding_step_group',
                      fallback: '2. Join a local group',
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showTerritoryAdmissionSheet(context),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.account_tree_outlined, color: p.primary),
                  title: Text(
                    shellTr(
                      context,
                      'onboarding_step_referral',
                      fallback: '3. Have an invite / referral code?',
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showOrgContextSheet(context),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        if (feed.pendingOfflineCount > 0) ...[
          ErtadStateBanner(
            icon: Icons.cloud_upload_outlined,
            tone: ErtadTone.primary,
            message:
                '${feed.pendingOfflineCount} ${shellTr(context, 'feed_pending_sync', fallback: 'queued actions pending sync')}',
            actionLabel: shellTr(
              context,
              'offline_queue_sync_now',
              fallback: 'Sync now',
            ),
            onAction: () => feedNotifier.refresh(),
          ),
          const SizedBox(height: 12),
        ],

        if (session.hasOrganization ||
            (!kReleaseMode &&
                !session.isLiveConnected &&
                !session.isAuthenticated)) ...[
          // Clean single-row mode bar + compact filter trigger
          Row(
            children: [
              Expanded(
                child: ErtadCategoryBar(
                  items: <ErtadCategoryItem>[
                    ErtadCategoryItem(
                      label: shellTr(
                        context,
                        'feed_mode_for_you',
                        fallback: 'For you',
                      ),
                    ),
                    ErtadCategoryItem(
                      label: shellTr(
                        context,
                        'feed_mode_latest',
                        fallback: 'Latest',
                      ),
                    ),
                  ],
                  selectedIndex: feed.mode == FeedMode.forYou ? 0 : 1,
                  onSelected: (i) => feedNotifier.setMode(
                    i == 0 ? FeedMode.forYou : FeedMode.latest,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Stack(
                clipBehavior: Clip.none,
                children: [
                  IconButton.filledTonal(
                    tooltip: shellTr(
                      context,
                      'feed_filter_btn',
                      fallback: 'Filter',
                    ),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      backgroundColor: feed.scope != FeedScope.all
                          ? p.primarySoft
                          : p.elevated,
                      foregroundColor: feed.scope != FeedScope.all
                          ? p.primary
                          : p.text,
                    ),
                    onPressed: () =>
                        _showFeedFilterSheet(context, feed, feedNotifier),
                    icon: const Icon(Icons.tune_rounded, size: 20),
                  ),
                  if (feed.scope != FeedScope.all)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: p.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (feed.scope != FeedScope.all || feed.activeTag != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (feed.scope != FeedScope.all)
                  InputChip(
                    label: Text(_scopeLabel(context, feed.scope)),
                    onDeleted: () => feedNotifier.setScope(FeedScope.all),
                  ),
                if (feed.activeTag != null)
                  InputChip(
                    label: Text('#${feed.activeTag}'),
                    onDeleted: () => feedNotifier.setTagFilter(null),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),

          // Compact Verified Composer Bar
          if (canCompose) ...[
            ErtadSurfaceCard(
              onTap: () => showFeedComposerSheet(context),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  const ErtadIconCircle(
                    icon: Icons.edit_note_rounded,
                    tone: ErtadTone.primary,
                    size: 40,
                    iconSize: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      shellTr(
                        context,
                        'feed_composer_hint',
                        fallback: 'Share an update or idea with your group...',
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(color: p.muted),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.photo_outlined, color: p.primary, size: 22),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Civic Stream Content
          if (feed.isLoading && feed.items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (feed.errorMessage != null && feed.items.isEmpty)
            ErtadEmptyState(
              icon: Icons.wifi_off_rounded,
              tone: ErtadTone.danger,
              title: shellTr(context, 'error', fallback: 'Error'),
              body: feed.errorMessage!,
              actionLabel: shellTr(context, 'retry', fallback: 'Retry'),
              onAction: feedNotifier.refresh,
            )
          else if (feed.items.isEmpty)
            ErtadEmptyState(
              icon: Icons.dynamic_feed_rounded,
              tone: ErtadTone.primary,
              title: shellTr(
                context,
                'feed_empty_title',
                fallback: 'Nothing in this feed yet',
              ),
              body: shellTr(
                context,
                'feed_empty_body',
                fallback: 'Publish the first post or try another filter.',
              ),
            )
          else ...[
            for (final item in feed.items) ...[
              _buildFeedItemWidget(
                context,
                ref,
                item,
                feedNotifier,
              ),
              const SizedBox(height: 12),
              if (feed.caughtUpAfterId == item.id) ...[
                _CaughtUpDivider(
                  label: shellTr(
                    context,
                    'feed_caught_up',
                    fallback: 'You are all caught up — archive below',
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ],
            if (feed.hasMore)
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed:
                      feed.isLoadingMore ? null : feedNotifier.loadMore,
                  child: feed.isLoadingMore
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          shellTr(
                            context,
                            'feed_load_more',
                            fallback: 'Load more',
                          ),
                        ),
                ),
              ),
          ],
        ],

        if (session.isGroupManager &&
            (session.hasOrganization ||
                (!kReleaseMode && !session.isLiveConnected)) &&
            (!session.isLiveConnected ||
                session.m4AssuranceLevel == 'biometric_verified')) ...[
          const SizedBox(height: 16),
          ErtadSectionHeader(
            icon: Icons.manage_accounts_outlined,
            tone: ErtadTone.warning,
            title: shellTr(
              context,
              'mgr_section_title',
              fallback: 'Group management',
            ),
          ),
          const SizedBox(height: 10),
          ErtadSurfaceCard(
            onTap: () => showGroupReviewsSheet(context),
            child: Row(
              children: [
                const ErtadIconCircle(
                  icon: Icons.how_to_reg_outlined,
                  tone: ErtadTone.warning,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shellTr(
                          context,
                          'mgr_reviews_title',
                          fallback: 'Membership reviews',
                        ),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${session.pendingReviews.length} ${shellTr(context, 'mgr_pending_word', fallback: 'pending')}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: p.muted),
              ],
            ),
          ),
          const SizedBox(height: 10),
          ErtadSurfaceCard(
            onTap: () {
              ref.read(tasksSegmentRequestProvider.notifier).state = 3;
              onSwitchTab?.call(3);
            },
            child: Row(
              children: [
                const ErtadIconCircle(
                  icon: Icons.fact_check_outlined,
                  tone: ErtadTone.primary,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shellTr(
                          context,
                          'mgr_work_reviews_title',
                          fallback: 'Task verification',
                        ),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${session.reviewWorkItems.length} ${shellTr(context, 'mgr_pending_word', fallback: 'pending')}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: p.muted),
              ],
            ),
          ),
        ],
      ],
    );
  }

  String _scopeLabel(BuildContext context, FeedScope scope) {
    return switch (scope) {
      FeedScope.all => shellTr(context, 'feed_scope_all', fallback: 'All'),
      FeedScope.myUnit => shellTr(
        context,
        'feed_scope_my_unit',
        fallback: 'My group',
      ),
      FeedScope.official => shellTr(
        context,
        'feed_scope_official',
        fallback: 'Official',
      ),
      FeedScope.action => shellTr(
        context,
        'feed_scope_action',
        fallback: 'Action',
      ),
      FeedScope.saved => shellTr(
        context,
        'feed_scope_saved',
        fallback: 'Saved',
      ),
    };
  }

  Future<void> _showFeedFilterSheet(
    BuildContext context,
    CivicFeedState feed,
    CivicFeedNotifier feedNotifier,
  ) {
    final p = context.ertad;
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                shellTr(ctx, 'feed_filter_btn', fallback: 'Filter'),
                style: Theme.of(ctx).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              for (final entry in <(FeedScope, IconData)>[
                (FeedScope.all, Icons.dynamic_feed_rounded),
                (FeedScope.myUnit, Icons.groups_outlined),
                (FeedScope.official, Icons.verified_outlined),
                (FeedScope.action, Icons.bolt_rounded),
                (FeedScope.saved, Icons.bookmark_outline_rounded),
              ])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    entry.$2,
                    color: feed.scope == entry.$1 ? p.primary : p.muted,
                  ),
                  title: Text(_scopeLabel(ctx, entry.$1)),
                  trailing: feed.scope == entry.$1
                      ? Icon(Icons.check_rounded, color: p.primary)
                      : null,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    feedNotifier.setScope(entry.$1);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeedItemWidget(
    BuildContext context,
    WidgetRef ref,
    FeedItem item,
    CivicFeedNotifier feedNotifier,
  ) {
    switch (item.kind) {
      case 'post':
        final post = item.postData;
        if (post == null) return const SizedBox.shrink();
        feedNotifier.markPostSeen(post.id);
        return FeedPostCard(
          post: post,
          onTapTag: (tag) => feedNotifier.setTagFilter(tag),
        );
      case 'poll':
        return FeedPollCard(
          item: item,
          onActionComplete: () async {
            await ref.read(shellSessionProvider.notifier).refreshWorkspace();
            await feedNotifier.refresh();
          },
        );
      case 'task':
      case 'event':
        return FeedWorkCard(
          item: item,
          onOpenTasksTab: () => onSwitchTab?.call(3),
          onActionComplete: () async {
            await ref.read(shellSessionProvider.notifier).refreshWorkspace();
            await feedNotifier.refresh();
          },
        );
      default:
        return const SizedBox.shrink();
    }
  }
}

class _CaughtUpDivider extends StatelessWidget {
  final String label;
  const _CaughtUpDivider({required this.label});

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Divider(color: p.hairline)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle_outline_rounded, size: 15, color: p.success),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: Theme.of(
                    context,
                  ).textTheme.labelSmall?.copyWith(color: p.muted),
                ),
              ],
            ),
          ),
          Expanded(child: Divider(color: p.hairline)),
        ],
      ),
    );
  }
}
