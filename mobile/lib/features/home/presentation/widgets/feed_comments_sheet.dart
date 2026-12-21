import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/feedback/ertad_feedback.dart';
import '../../../../core/network/mobile_api_client.dart';
import '../../../../core/shell/shell_l10n.dart';
import '../../../../core/state/feed_providers.dart';
import '../../../../core/state/shell_providers.dart';
import '../../../../core/theme/ertad_theme.dart';
import '../../../../core/widgets/ertad_ui.dart';
import '../../../../models/feed_item.dart';

Future<void> showFeedCommentsSheet(BuildContext context, FeedPostData post) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _FeedCommentsSheet(post: post),
  );
}

class _FeedCommentsSheet extends ConsumerStatefulWidget {
  final FeedPostData post;
  const _FeedCommentsSheet({required this.post});

  @override
  ConsumerState<_FeedCommentsSheet> createState() => _FeedCommentsSheetState();
}

class _FeedCommentsSheetState extends ConsumerState<_FeedCommentsSheet> {
  final TextEditingController _controller = TextEditingController();
  List<FeedComment> _comments = const [];
  bool _loading = true;
  bool _submitting = false;
  FeedComment? _replyingTo;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final session = ref.read(shellSessionProvider);
    if (!session.isLiveConnected || session.activeOrgId.startsWith('org-')) {
      if (mounted) {
        setState(() {
          _loading = false;
          _comments = const [];
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(mobileApiClientProvider)
          .fetchFeedComments(
            organizationId: session.activeOrgId,
            postId: widget.post.id,
          );
      if (!mounted) return;
      final items = (res['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => FeedComment.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false);
      setState(() {
        _comments = items;
        _loading = false;
      });
    } on MobileApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    }
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _submitting) return;
    final session = ref.read(shellSessionProvider);
    if (!session.isLiveConnected || session.activeOrgId.startsWith('org-')) {
      return;
    }
    setState(() => _submitting = true);
    try {
      final created = await ref
          .read(civicFeedProvider.notifier)
          .addComment(
            postId: widget.post.id,
            body: text,
            parentCommentId: _replyingTo?.id,
          );
      if (!mounted || created == null) return;
      setState(() {
        _comments = [..._comments, created];
        _controller.clear();
        _replyingTo = null;
        _submitting = false;
      });
    } on MobileApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ref.read(ertadFeedbackProvider.notifier).showError(e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ref.read(ertadFeedbackProvider.notifier).showError(e);
    }
  }

  Future<void> _deleteComment(FeedComment c) async {
    final session = ref.read(shellSessionProvider);
    if (!session.isLiveConnected) return;
    try {
      await ref
          .read(mobileApiClientProvider)
          .deleteFeedComment(
            organizationId: session.activeOrgId,
            postId: widget.post.id,
            commentId: c.id,
          );
      if (!mounted) return;
      setState(() {
        _comments = _comments.where((x) => x.id != c.id).toList(growable: false);
      });
      ref
          .read(civicFeedProvider.notifier)
          .incrementCommentCount(widget.post.id, -1);
    } on MobileApiException catch (e) {
      if (!mounted) return;
      ref.read(ertadFeedbackProvider.notifier).showError(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      builder: (ctx, scrollController) => Container(
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        ),
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: p.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      shellTr(
                        ctx,
                        'feed_comments_title',
                        fallback: 'Comments',
                      ),
                      style: Theme.of(ctx).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: shellTr(ctx, 'close', fallback: 'Close'),
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: p.hairline),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: ErtadStateBanner(
                        icon: Icons.error_outline_rounded,
                        tone: ErtadTone.danger,
                        message: _error!,
                        actionLabel: shellTr(ctx, 'retry', fallback: 'Retry'),
                        onAction: _load,
                      ),
                    )
                  : _comments.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          shellTr(
                            ctx,
                            'feed_no_comments',
                            fallback: 'No comments yet — start the conversation.',
                          ),
                          textAlign: TextAlign.center,
                          style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                            color: p.muted,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      controller: scrollController,
                      padding: const EdgeInsets.all(16),
                      itemCount: _comments.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, index) {
                        final c = _comments[index];
                        final isReply = c.parentCommentId != null;
                        final dt = DateTime.tryParse(c.createdAt)?.toLocal();
                        return Padding(
                          padding: EdgeInsets.only(left: isReply ? 24 : 0),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: p.elevated,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: p.hairline),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        c.author.label,
                                        style: Theme.of(ctx)
                                            .textTheme
                                            .labelLarge
                                            ?.copyWith(color: p.primary),
                                      ),
                                    ),
                                    if (dt != null)
                                      Text(
                                        formatShellDateTime(ctx, dt),
                                        style: Theme.of(ctx)
                                            .textTheme
                                            .labelSmall
                                            ?.copyWith(color: p.muted),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  c.body,
                                  style: Theme.of(ctx).textTheme.bodyMedium,
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    TextButton(
                                      onPressed: () =>
                                          setState(() => _replyingTo = c),
                                      child: Text(
                                        shellTr(
                                          ctx,
                                          'feed_reply',
                                          fallback: 'Reply',
                                        ),
                                      ),
                                    ),
                                    if (c.canDelete)
                                      TextButton(
                                        onPressed: () => _deleteComment(c),
                                        style: TextButton.styleFrom(
                                          foregroundColor: p.danger,
                                        ),
                                        child: Text(
                                          shellTr(
                                            ctx,
                                            'feed_delete',
                                            fallback: 'Delete',
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            if (_replyingTo != null)
              Container(
                color: p.primarySoft,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${shellTr(ctx, 'feed_replying_to', fallback: 'Replying')}: ${_replyingTo!.author.label}',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(ctx).textTheme.labelMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: shellTr(ctx, 'close', fallback: 'Close'),
                      onPressed: () => setState(() => _replyingTo = null),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
              ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        minLines: 1,
                        maxLines: 3,
                        maxLength: 1500,
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: shellTr(
                            ctx,
                            'feed_comment_hint',
                            fallback: 'Write a comment...',
                          ),
                          filled: true,
                          fillColor: p.elevated,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide(color: p.hairline),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: _submitting ? null : _submit,
                      tooltip: shellTr(ctx, 'msg_send', fallback: 'Send'),
                      icon: _submitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
