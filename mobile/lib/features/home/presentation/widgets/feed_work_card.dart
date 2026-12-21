import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/shell/shell_l10n.dart';
import '../../../../core/state/shell_providers.dart';
import '../../../../core/theme/ertad_theme.dart';
import '../../../../core/widgets/ertad_ui.dart';
import '../../../../models/feed_item.dart';
import '../../../tasks/presentation/event_detail_screen.dart';
import '../../../tasks/presentation/work_detail_screen.dart';

class FeedWorkCard extends ConsumerWidget {
  final FeedItem item;
  final VoidCallback? onOpenTasksTab;
  final Future<void> Function() onActionComplete;

  const FeedWorkCard({
    super.key,
    required this.item,
    this.onOpenTasksTab,
    required this.onActionComplete,
  });

  Future<void> _openDetail(
    BuildContext context,
    ShellSessionState session,
  ) async {
    final orgId = session.activeOrgId;
    if (!session.isLiveConnected || orgId.startsWith('org-') || orgId.isEmpty) {
      onOpenTasksTab?.call();
      return;
    }
    if (item.kind == 'event') {
      await showEventDetailSheet(
        context,
        organizationId: orgId,
        initialEvent: item.rawPayload,
      );
    } else {
      await showWorkDetailSheet(
        context,
        organizationId: orgId,
        initialWork: item.rawPayload,
      );
    }
    await onActionComplete();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.ertad;
    final session = ref.watch(shellSessionProvider);
    final isEvent = item.kind == 'event';
    final data = item.rawPayload;
    final title =
        data['title']?.toString() ??
        shellTr(
          context,
          isEvent ? 'src_event' : 'src_work',
          fallback: isEvent ? 'Event' : 'Task',
        );
    final description = data['description']?.toString().trim() ?? '';
    final location = data['location']?.toString().trim() ?? '';
    final used = (data['used'] as num?)?.toInt() ?? 0;
    final capacity = (data['capacity'] as num?)?.toInt();
    final goingCount = (data['goingCount'] as num?)?.toInt() ?? 0;
    final deadlineRaw =
        (isEvent ? data['startsAt'] : data['deadline'])?.toString() ?? '';
    final parsedDate = DateTime.tryParse(deadlineRaw)?.toLocal();

    return ErtadSurfaceCard(
      onTap: () => _openDetail(context, session),
      borderColor: p.success.withValues(alpha: p.isDark ? 0.36 : 0.25),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ErtadStatusPill(
                label: shellTr(
                  context,
                  isEvent ? 'src_event' : 'src_work',
                  fallback: isEvent ? 'Event' : 'Task',
                ),
                icon: isEvent
                    ? Icons.event_available_rounded
                    : Icons.task_alt_rounded,
                tone: ErtadTone.success,
              ),
              if (item.unitName.isNotEmpty)
                ErtadStatusPill(label: item.unitName, tone: ErtadTone.neutral),
            ],
          ),
          const SizedBox(height: 10),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              description,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          if (location.isNotEmpty || parsedDate != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (parsedDate != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.schedule_rounded, size: 15, color: p.muted),
                      const SizedBox(width: 4),
                      Text(
                        formatShellDateTime(context, parsedDate),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                if (location.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.place_outlined, size: 15, color: p.muted),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          location,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  isEvent
                      ? '$goingCount ${shellTr(context, 'msg_members_count_suffix', fallback: 'participants')}'
                      : capacity != null
                      ? '$used / $capacity'
                      : '',
                  style: Theme.of(
                    context,
                  ).textTheme.labelMedium?.copyWith(color: p.muted),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: FilledButton.tonalIcon(
                  onPressed: () => _openDetail(context, session),
                  icon: Icon(
                    isEvent
                        ? Icons.event_available_rounded
                        : Icons.arrow_forward_rounded,
                    size: 18,
                  ),
                  label: Text(
                    shellTr(
                      context,
                      isEvent ? 'open' : 'activity_ready',
                      fallback: isEvent ? 'RSVP' : 'Participate',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
