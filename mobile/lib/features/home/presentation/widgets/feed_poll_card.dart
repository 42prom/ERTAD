import 'package:flutter/material.dart';

import '../../../../core/network/mobile_mappers.dart';
import '../../../../core/shell/shell_l10n.dart';
import '../../../../core/theme/ertad_theme.dart';
import '../../../../core/widgets/ertad_ui.dart';
import '../../../../models/feed_item.dart';
import '../../../../screens/dashboard/poll_card.dart';

class FeedPollCard extends StatelessWidget {
  final FeedItem item;
  final Future<void> Function() onActionComplete;

  const FeedPollCard({
    super.key,
    required this.item,
    required this.onActionComplete,
  });

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final poll = decisionJsonToPoll(item.rawPayload);

    return ErtadSurfaceCard(
      borderColor: p.primary.withValues(alpha: p.isDark ? 0.42 : 0.30),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ErtadStatusPill(
                label: shellTr(context, 'nav_polls', fallback: 'Polls'),
                icon: Icons.how_to_vote_rounded,
                tone: ErtadTone.primary,
              ),
              if (item.unitName.isNotEmpty)
                ErtadStatusPill(label: item.unitName, tone: ErtadTone.neutral),
            ],
          ),
          const SizedBox(height: 10),
          PollCard(
            poll: poll,
            showTypeBadge: false,
            onVoteComplete: () {
              onActionComplete();
            },
          ),
        ],
      ),
    );
  }
}
