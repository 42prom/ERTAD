import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/feedback/ertad_feedback.dart';
import '../../../../core/network/mobile_api_client.dart';
import '../../../../core/shell/shell_l10n.dart';
import '../../../../core/state/shell_providers.dart';
import '../../../../core/theme/ertad_theme.dart';
import '../../../../models/feed_item.dart';

Future<void> showFeedShareSheet(
  BuildContext context, {
  required FeedPostData post,
  required VoidCallback onQuoteInFeed,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _FeedShareSheet(post: post, onQuoteInFeed: onQuoteInFeed),
  );
}

class _FeedShareSheet extends ConsumerStatefulWidget {
  final FeedPostData post;
  final VoidCallback onQuoteInFeed;

  const _FeedShareSheet({
    required this.post,
    required this.onQuoteInFeed,
  });

  @override
  ConsumerState<_FeedShareSheet> createState() => _FeedShareSheetState();
}

class _FeedShareSheetState extends ConsumerState<_FeedShareSheet> {
  bool _pickingChannel = false;
  bool _sending = false;

  Future<void> _sendToChannel(Map<String, dynamic> ch) async {
    if (_sending) return;
    final orgId = ref.read(shellSessionProvider).activeOrgId;
    final channelId = ch['id']?.toString() ?? '';
    if (orgId.isEmpty || channelId.isEmpty) return;

    setState(() => _sending = true);
    final excerpt = widget.post.body.length > 280
        ? '${widget.post.body.substring(0, 280)}...'
        : widget.post.body;
    final formatted =
        '[${widget.post.unitName} · ${widget.post.author.label}]\n$excerpt';

    try {
      await ref
          .read(mobileApiClientProvider)
          .postChannelMessage(
            organizationId: orgId,
            channelId: channelId,
            body: formatted,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      ref
          .read(ertadFeedbackProvider.notifier)
          .showSuccess(
            shellTr(context, 'feed_sent_to_chat', fallback: 'Sent to chat'),
          );
    } on MobileApiException catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ref.read(ertadFeedbackProvider.notifier).showError(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final session = ref.watch(shellSessionProvider);
    final writableChannels = session.liveChannels
        .where((c) => c['canPost'] == true && c['archived'] != true)
        .toList(growable: false);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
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
              _pickingChannel
                  ? shellTr(
                      context,
                      'feed_choose_chat',
                      fallback: 'Choose a chat to forward',
                    )
                  : shellTr(context, 'feed_share_title', fallback: 'Share'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            if (!_pickingChannel) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.repeat_rounded, color: p.primary),
                title: Text(
                  shellTr(
                    context,
                    'feed_share_quote',
                    fallback: 'Quote in feed',
                  ),
                ),
                subtitle: Text(
                  shellTr(
                    context,
                    'feed_share_quote_sub',
                    fallback: 'Add commentary and repost to your group',
                  ),
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  widget.onQuoteInFeed();
                },
              ),
              if (writableChannels.isNotEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.send_rounded, color: p.primary),
                  title: Text(
                    shellTr(
                      context,
                      'feed_share_chat',
                      fallback: 'Send to chat',
                    ),
                  ),
                  subtitle: Text(
                    shellTr(
                      context,
                      'feed_share_chat_sub',
                      fallback: 'Forward into a group or private chat',
                    ),
                  ),
                  onTap: () => setState(() => _pickingChannel = true),
                ),
              if (widget.post.publicShareable)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.ios_share_rounded, color: p.success),
                  title: Text(
                    shellTr(
                      context,
                      'feed_share_external',
                      fallback: 'External share',
                    ),
                  ),
                  subtitle: Text(
                    shellTr(
                      context,
                      'feed_share_external_sub',
                      fallback: 'Share public official announcement',
                    ),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                    SharePlus.instance.share(
                      ShareParams(
                        text:
                            'ERTAD · ${widget.post.unitName}\n\n${widget.post.body}',
                      ),
                    );
                  },
                ),
            ] else ...[
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: writableChannels.length,
                  itemBuilder: (_, i) {
                    final ch = writableChannels[i];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        ch['kind'] == 'direct'
                            ? Icons.lock_outline_rounded
                            : Icons.groups_outlined,
                        color: p.primary,
                      ),
                      title: Text(ch['title']?.toString() ?? 'Chat'),
                      trailing: _sending
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.chevron_right_rounded),
                      onTap: _sending ? null : () => _sendToChannel(ch),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
