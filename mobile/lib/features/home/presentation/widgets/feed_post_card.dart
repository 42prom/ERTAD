import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/feedback/ertad_feedback.dart';
import '../../../../core/network/mobile_api_client.dart';
import '../../../../core/shell/shell_l10n.dart';
import '../../../../core/state/feed_providers.dart';
import '../../../../core/state/shell_providers.dart';
import '../../../../core/theme/ertad_theme.dart';
import '../../../../core/widgets/ertad_ui.dart';
import '../../../../models/feed_item.dart';
import 'feed_comments_sheet.dart';
import 'feed_composer_sheet.dart';
import 'feed_share_sheet.dart';

class FeedPostCard extends ConsumerStatefulWidget {
  final FeedPostData post;
  final ValueChanged<String>? onTapTag;

  const FeedPostCard({
    super.key,
    required this.post,
    this.onTapTag,
  });

  @override
  ConsumerState<FeedPostCard> createState() => _FeedPostCardState();
}

class _FeedPostCardState extends ConsumerState<FeedPostCard> {
  bool _expanded = false;

  static const List<({String key, String emoji, String label})> _emojiChoices = [
    (key: 'heart', emoji: '❤️', label: 'Heart'),
    (key: 'like', emoji: '👍', label: 'Like'),
    (key: 'confirm', emoji: '✅', label: 'Confirm'),
    (key: 'eyes', emoji: '👀', label: 'Seen'),
    (key: 'celebrate', emoji: '🎉', label: 'Celebrate'),
  ];

  String _formatAge(BuildContext context, String raw) {
    final dt = DateTime.tryParse(raw)?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 2) {
      return shellTr(context, 'feed_just_now', fallback: 'Just now');
    }
    if (diff.inHours < 1) return '${diff.inMinutes}m';
    if (diff.inDays < 1) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return formatShellDateTime(context, dt);
  }

  Future<void> _react(String emoji) async {
    HapticFeedback.selectionClick();
    try {
      await ref
          .read(civicFeedProvider.notifier)
          .toggleReaction(widget.post.id, emoji);
    } on MobileApiException catch (e) {
      if (mounted) {
        ref.read(ertadFeedbackProvider.notifier).showError(e.message);
      }
    }
  }

  void _showEmojiPicker() {
    final p = context.ertad;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: _emojiChoices.map((choice) {
              final active = widget.post.myReactions.contains(choice.key);
              return InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _react(choice.key);
                },
                child: Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: active ? p.primarySoft : p.elevated,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: active ? p.primary : p.hairline,
                    ),
                  ),
                  child: Text(
                    choice.emoji,
                    style: const TextStyle(fontSize: 22),
                  ),
                ),
              );
            }).toList(growable: false),
          ),
        ),
      ),
    );
  }

  Future<void> _reportPost() async {
    final category = await showErtadChoiceSheet<String>(
      context,
      title: shellTr(context, 'feed_report', fallback: 'Report'),
      icon: Icons.flag_outlined,
      options: [
        for (final cat in const ['spam', 'abuse', 'privacy', 'other'])
          ErtadSelectOption<String>(
            value: cat,
            label: shellTr(context, 'report_$cat', fallback: cat),
          ),
      ],
    );
    if (category == null || !mounted) return;
    try {
      await ref
          .read(civicFeedProvider.notifier)
          .reportPost(widget.post.id, category);
      if (mounted) {
        ref
            .read(ertadFeedbackProvider.notifier)
            .showSuccess(
              shellTr(
                context,
                'feed_reported_ok',
                fallback: 'Post reported for moderator review',
              ),
            );
      }
    } on MobileApiException catch (e) {
      if (mounted) {
        ref.read(ertadFeedbackProvider.notifier).showError(e.message);
      }
    }
  }

  Future<void> _deletePost() async {
    try {
      await ref.read(civicFeedProvider.notifier).deletePost(widget.post.id);
      if (mounted) {
        ref
            .read(ertadFeedbackProvider.notifier)
            .showSuccess(
              shellTr(context, 'feed_post_deleted', fallback: 'Post deleted'),
            );
      }
    } on MobileApiException catch (e) {
      if (mounted) {
        ref.read(ertadFeedbackProvider.notifier).showError(e.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final post = widget.post;
    final orgId = ref.watch(shellSessionProvider).activeOrgId;
    final heartActive = post.myReactions.contains('heart');
    final bodyTooLong = post.body.length > 240;

    return ErtadSurfaceCard(
      borderColor: post.isPinned
          ? p.primary.withValues(alpha: p.isDark ? 0.45 : 0.35)
          : p.hairline,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (post.isPinned || post.isOfficial) ...[
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (post.isPinned)
                  ErtadStatusPill(
                    label: shellTr(context, 'feed_pinned', fallback: 'Pinned'),
                    icon: Icons.push_pin_rounded,
                    tone: ErtadTone.primary,
                  ),
                if (post.isOfficial)
                  ErtadStatusPill(
                    label: shellTr(
                      context,
                      'feed_official_badge',
                      fallback: 'Official',
                    ),
                    icon: Icons.verified_rounded,
                    tone: ErtadTone.secondary,
                  ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: p.primarySoft,
                child: Text(
                  post.author.memberCode.isNotEmpty
                      ? post.author.memberCode.substring(0, 2)
                      : 'ER',
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium?.copyWith(color: p.primary),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      post.author.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 6,
                      children: [
                        if (post.unitName.isNotEmpty)
                          Text(
                            post.unitName,
                            style: Theme.of(
                              context,
                            ).textTheme.bodySmall?.copyWith(color: p.muted),
                          ),
                        Text(
                          '· ${_formatAge(context, post.createdAt)}',
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: p.muted),
                        ),
                        if (post.editedAt != null)
                          Text(
                            '· ${shellTr(context, 'feed_edited', fallback: 'Edited')}',
                            style: Theme.of(
                              context,
                            ).textTheme.bodySmall?.copyWith(color: p.muted),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'More',
                icon: Icon(Icons.more_horiz_rounded, color: p.muted),
                onSelected: (action) async {
                  switch (action) {
                    case 'edit':
                      await showFeedComposerSheet(context, editingPost: post);
                      break;
                    case 'pin':
                      await ref
                          .read(civicFeedProvider.notifier)
                          .pinPost(post.id, pinned: !post.isPinned);
                      break;
                    case 'delete':
                      await _deletePost();
                      break;
                    case 'report':
                      await _reportPost();
                      break;
                  }
                },
                itemBuilder: (ctx) => <PopupMenuEntry<String>>[
                  if (post.canEdit)
                    PopupMenuItem(
                      value: 'edit',
                      child: Text(shellTr(ctx, 'feed_edit', fallback: 'Edit')),
                    ),
                  if (post.canManage)
                    PopupMenuItem(
                      value: 'pin',
                      child: Text(
                        shellTr(
                          ctx,
                          post.isPinned ? 'feed_unpin' : 'feed_pin',
                          fallback: post.isPinned ? 'Unpin' : 'Pin',
                        ),
                      ),
                    ),
                  if (post.mine || post.canModerate)
                    PopupMenuItem(
                      value: 'delete',
                      child: Text(
                        shellTr(ctx, 'feed_delete', fallback: 'Delete'),
                      ),
                    ),
                  if (!post.mine)
                    PopupMenuItem(
                      value: 'report',
                      child: Text(
                        shellTr(ctx, 'feed_report', fallback: 'Report'),
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            post.body,
            maxLines: _expanded ? null : 4,
            overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyLarge,
          ),
          if (bodyTooLong && !_expanded)
            TextButton(
              onPressed: () => setState(() => _expanded = true),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(48, 36),
              ),
              child: Text(
                shellTr(context, 'feed_read_more', fallback: 'Read more'),
              ),
            ),
          if (post.tags.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: post.tags
                  .map(
                    (tag) => ActionChip(
                      label: Text('#$tag'),
                      visualDensity: VisualDensity.compact,
                      onPressed: widget.onTapTag == null
                          ? null
                          : () => widget.onTapTag!(tag),
                    ),
                  )
                  .toList(growable: false),
            ),
          ],
          if ((post.attachments.isNotEmpty || post.attachmentIds.isNotEmpty) &&
              orgId.isNotEmpty &&
              !orgId.startsWith('org-')) ...[
            const SizedBox(height: 10),
            Builder(
              builder: (_) {
                final att = post.attachments.isNotEmpty
                    ? post.attachments.first
                    : FeedAttachmentMeta(
                        id: post.attachmentIds.first,
                        mediaType: 'image/webp',
                      );
                if (att.isVideo) {
                  return _FeedPostVideo(orgId: orgId, attachment: att);
                }
                return _FeedPostImage(orgId: orgId, attachment: att);
              },
            ),
          ],
          if (post.quotedPost != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.elevated,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${post.quotedPost!.author.label} · ${post.quotedPost!.unitName}',
                    style: Theme.of(
                      context,
                    ).textTheme.labelMedium?.copyWith(color: p.primary),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    post.quotedPost!.body,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ],
          if (post.promotedDecisionId != null || post.promotedWorkId != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              children: [
                if (post.promotedDecisionId != null)
                  ErtadStatusPill(
                    label: shellTr(
                      context,
                      'feed_promoted_poll',
                      fallback: 'Promoted to poll',
                    ),
                    icon: Icons.how_to_vote_rounded,
                    tone: ErtadTone.primary,
                  ),
                if (post.promotedWorkId != null)
                  ErtadStatusPill(
                    label: shellTr(
                      context,
                      'feed_promoted_task',
                      fallback: 'Promoted to task',
                    ),
                    icon: Icons.task_alt_rounded,
                    tone: ErtadTone.success,
                  ),
              ],
            ),
          ],
          if (post.isOfficial) ...[
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 40),
              child: post.myAck
                  ? ErtadStatusPill(
                      label:
                          '${shellTr(context, 'feed_acked', fallback: 'Acknowledged')} (${post.acksCount})',
                      icon: Icons.check_circle_rounded,
                      tone: ErtadTone.success,
                    )
                  : OutlinedButton.icon(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        ref.read(civicFeedProvider.notifier).ackPost(post.id);
                      },
                      icon: const Icon(Icons.check_rounded, size: 16),
                      label: Text(
                        '${shellTr(context, 'feed_ack_cta', fallback: 'Acknowledge')} · ${post.acksCount}',
                      ),
                    ),
            ),
          ],
          const SizedBox(height: 6),
          Divider(height: 1, color: p.hairline),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 2,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _ActionChipButton(
                      icon: heartActive
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      label: '${post.reactionsCount}',
                      activeColor: heartActive ? p.danger : null,
                      onTap: () => _react('heart'),
                      onLongPress: _showEmojiPicker,
                    ),
                    _ActionChipButton(
                      icon: Icons.mode_comment_outlined,
                      label: '${post.commentsCount}',
                      onTap: () => showFeedCommentsSheet(context, post),
                    ),
                    _ActionChipButton(
                      icon: Icons.repeat_rounded,
                      label: '',
                      onTap: () => showFeedShareSheet(
                        context,
                        post: post,
                        onQuoteInFeed: () =>
                            showFeedComposerSheet(context, quotedPost: post),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.visibility_outlined,
                            size: 15,
                            color: p.muted,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${post.viewsCount}',
                            style: Theme.of(
                              context,
                            ).textTheme.labelSmall?.copyWith(color: p.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: shellTr(
                  context,
                  'feed_scope_saved',
                  fallback: 'Saved',
                ),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  ref.read(civicFeedProvider.notifier).toggleBookmark(post.id);
                },
                icon: Icon(
                  post.myBookmarked
                      ? Icons.bookmark_rounded
                      : Icons.bookmark_border_rounded,
                  color: post.myBookmarked ? p.primary : p.muted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? activeColor;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _ActionChipButton({
    required this.icon,
    required this.label,
    this.activeColor,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final color = activeColor ?? p.muted;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: color),
              if (label.isNotEmpty) ...[
                const SizedBox(width: 4),
                Text(
                  label,
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium?.copyWith(color: color),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FeedPostImage extends ConsumerStatefulWidget {
  final String orgId;
  final FeedAttachmentMeta attachment;

  const _FeedPostImage({
    required this.orgId,
    required this.attachment,
  });

  @override
  ConsumerState<_FeedPostImage> createState() => _FeedPostImageState();
}

class _FeedPostImageState extends ConsumerState<_FeedPostImage> {
  late final Future<Uint8List?> _future;

  @override
  void initState() {
    super.initState();
    _future = ref
        .read(civicFeedProvider.notifier)
        .loadAttachmentBytes(
          widget.orgId,
          widget.attachment.id,
          ext: widget.attachment.cacheExt,
        );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final ratio = widget.attachment.clampedAspectRatio;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: AspectRatio(
        aspectRatio: ratio,
        child: FutureBuilder<Uint8List?>(
          future: _future,
          builder: (ctx, snap) {
            if (snap.connectionState == ConnectionState.waiting) {
              return Container(
                color: p.elevated,
                child: const Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              );
            }
            final bytes = snap.data;
            if (bytes == null || bytes.isEmpty) {
              return Container(
                color: p.elevated,
                alignment: Alignment.center,
                child: Icon(Icons.broken_image_outlined, color: p.muted),
              );
            }
            return GestureDetector(
              onTap: () => showDialog<void>(
                context: ctx,
                barrierColor: Colors.black87,
                builder: (dlg) => Dialog.fullscreen(
                  backgroundColor: Colors.black,
                  child: Stack(
                    children: [
                      Center(
                        child: InteractiveViewer(
                          minScale: 0.8,
                          maxScale: 4.0,
                          child: Image.memory(bytes, fit: BoxFit.contain),
                        ),
                      ),
                      SafeArea(
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: IconButton.filledTonal(
                              onPressed: () => Navigator.of(dlg).pop(),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              child: Image.memory(
                bytes,
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _FeedPostVideo extends ConsumerStatefulWidget {
  final String orgId;
  final FeedAttachmentMeta attachment;

  const _FeedPostVideo({
    required this.orgId,
    required this.attachment,
  });

  @override
  ConsumerState<_FeedPostVideo> createState() => _FeedPostVideoState();
}

class _FeedPostVideoState extends ConsumerState<_FeedPostVideo> {
  VideoPlayerController? _controller;
  bool _loading = false;
  bool _failed = false;
  bool _muted = false;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _initAndPlay() async {
    if (_loading) return;
    if (_controller != null && _controller!.value.isInitialized) {
      if (_controller!.value.isPlaying) {
        await _controller!.pause();
      } else {
        await _controller!.play();
      }
      if (mounted) setState(() {});
      return;
    }
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final File? file = await ref
          .read(civicFeedProvider.notifier)
          .loadAttachmentFile(
            widget.orgId,
            widget.attachment.id,
            ext: widget.attachment.cacheExt,
          );
      if (file == null || !mounted) {
        if (mounted) setState(() => _failed = true);
        return;
      }
      final ctrl = VideoPlayerController.file(file);
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setVolume(_muted ? 0 : 1);
      await ctrl.play();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() => _controller = ctrl);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleMute() async {
    final next = !_muted;
    setState(() => _muted = next);
    await _controller?.setVolume(next ? 0 : 1);
  }

  @override
  Widget build(BuildContext context) {
    final initialized = _controller?.value.isInitialized ?? false;
    final playing = _controller?.value.isPlaying ?? false;
    final ratio = initialized && _controller!.value.aspectRatio > 0
        ? _controller!.value.aspectRatio.clamp(0.75, 1.78).toDouble()
        : widget.attachment.clampedAspectRatio;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: AspectRatio(
        aspectRatio: ratio,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(color: Colors.black87),
            if (initialized) VideoPlayer(_controller!),
            Positioned.fill(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: _initAndPlay,
                  child: Center(
                    child: _loading
                        ? const CircularProgressIndicator(color: Colors.white)
                        : !playing
                            ? Container(
                                width: 56,
                                height: 56,
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white70,
                                    width: 1.5,
                                  ),
                                ),
                                child: Icon(
                                  _failed
                                      ? Icons.refresh_rounded
                                      : Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 32,
                                ),
                              )
                            : const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 10,
              bottom: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'VIDEO',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            if (initialized)
              Positioned(
                right: 8,
                bottom: 8,
                child: IconButton.filledTonal(
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(40, 40),
                  ),
                  onPressed: _toggleMute,
                  icon: Icon(
                    _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                    size: 18,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
