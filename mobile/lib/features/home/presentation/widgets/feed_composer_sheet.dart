import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/feedback/ertad_feedback.dart';
import '../../../../core/network/mobile_api_client.dart';
import '../../../../core/shell/shell_l10n.dart';
import '../../../../core/state/feed_providers.dart';
import '../../../../core/state/shell_providers.dart';
import '../../../../core/theme/ertad_theme.dart';
import '../../../../core/widgets/ertad_ui.dart';
import '../../../../models/feed_item.dart';

Future<void> showFeedComposerSheet(
  BuildContext context, {
  FeedPostData? editingPost,
  FeedPostData? quotedPost,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _FeedComposerSheet(
      editingPost: editingPost,
      quotedPost: quotedPost,
    ),
  );
}

class _FeedComposerSheet extends ConsumerStatefulWidget {
  final FeedPostData? editingPost;
  final FeedPostData? quotedPost;

  const _FeedComposerSheet({
    this.editingPost,
    this.quotedPost,
  });

  @override
  ConsumerState<_FeedComposerSheet> createState() => _FeedComposerSheetState();
}

class _FeedComposerSheetState extends ConsumerState<_FeedComposerSheet> {
  late final TextEditingController _bodyCtrl;
  late final TextEditingController _tagsCtrl;
  String? _selectedUnitId;
  bool _descendantBroadcast = false;
  bool _publicShareable = false;
  Uint8List? _photoBytes;
  String? _photoMime;
  String? _mediaLabel;
  bool get _isVideoSelected => (_photoMime ?? '').startsWith('video/');
  bool _submitting = false;
  String? _error;

  bool get _isEditing => widget.editingPost != null;
  bool get _isQuoting => widget.quotedPost != null;

  bool get _quoteMustStayInUnit =>
      _isQuoting && widget.quotedPost!.audienceScope == 'unit_only';

  @override
  void initState() {
    super.initState();
    _bodyCtrl = TextEditingController(text: widget.editingPost?.body ?? '');
    _tagsCtrl = TextEditingController(
      text: widget.editingPost != null && widget.editingPost!.tags.isNotEmpty
          ? widget.editingPost!.tags.map((t) => '#$t').join(', ')
          : '',
    );
    final units = ref.read(civicFeedProvider).units;
    if (_quoteMustStayInUnit) {
      _selectedUnitId = widget.quotedPost!.unitId;
    } else {
      final postable = units.where((u) => u.canPostUnit || u.canPostDescendants);
      _selectedUnitId = postable.isNotEmpty
          ? postable.first.id
          : (units.isNotEmpty ? units.first.id : null);
    }
  }

  @override
  void dispose() {
    _bodyCtrl.dispose();
    _tagsCtrl.dispose();
    super.dispose();
  }

  FeedUnitOption? _selectedUnit(List<FeedUnitOption> units) {
    for (final u in units) {
      if (u.id == _selectedUnitId) return u;
    }
    return units.isNotEmpty ? units.first : null;
  }

  List<String> _parseTags(String raw) {
    final tokens = raw
        .split(RegExp(r'[\s,]+'))
        .map((e) => e.trim().replaceFirst(RegExp(r'^#+'), '').toLowerCase())
        .where((e) => e.length >= 2 && e.length <= 32)
        .toList(growable: false);
    final unique = <String>[];
    for (final t in tokens) {
      if (!unique.contains(t) && unique.length < 2) unique.add(t);
    }
    return unique;
  }

  Future<void> _pickMedia() async {
    if (_submitting || _isEditing) return;
    final choice = await showErtadChoiceSheet<String>(
      context,
      title: shellTr(context, 'feed_add_media', fallback: 'Add photo or video'),
      icon: Icons.perm_media_outlined,
      options: [
        ErtadSelectOption<String>(
          value: 'gallery_photo',
          label: shellTr(
            context,
            'media_gallery_photo',
            fallback: 'Photo from gallery',
          ),
          icon: Icons.photo_library_outlined,
        ),
        ErtadSelectOption<String>(
          value: 'camera_photo',
          label: shellTr(
            context,
            'media_camera_photo',
            fallback: 'Take photo',
          ),
          icon: Icons.photo_camera_outlined,
        ),
        ErtadSelectOption<String>(
          value: 'gallery_video',
          label: shellTr(
            context,
            'media_gallery_video',
            fallback: 'Short video (up to 60s)',
          ),
          icon: Icons.videocam_outlined,
        ),
      ],
    );
    if (!mounted || choice == null) return;
    final picker = ImagePicker();
    if (choice == 'gallery_video') {
      final picked = await picker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(seconds: 60),
      );
      if (picked == null || !mounted) return;
      final bytes = await picked.readAsBytes();
      if (!mounted || bytes.isEmpty) return;
      if (bytes.length > 25 * 1024 * 1024) {
        setState(() {
          _error = shellTr(
            context,
            'media_video_too_large',
            fallback: 'Video must be 25 MB or smaller',
          );
        });
        return;
      }
      final lower = picked.path.toLowerCase();
      final mime = lower.endsWith('.webm') ? 'video/webm' : 'video/mp4';
      setState(() {
        _error = null;
        _photoBytes = bytes;
        _photoMime = mime;
        _mediaLabel = picked.name;
      });
      return;
    }

    final picked = await picker.pickImage(
      source: choice == 'camera_photo'
          ? ImageSource.camera
          : ImageSource.gallery,
      imageQuality: 85,
      maxWidth: 1600,
    );
    if (picked == null || !mounted) return;
    final bytes = await picked.readAsBytes();
    if (!mounted || bytes.isEmpty) return;
    if (bytes.length > 5 * 1024 * 1024) {
      setState(() {
        _error = shellTr(
          context,
          'media_photo_too_large',
          fallback: 'Photo must be 5 MB or smaller',
        );
      });
      return;
    }
    final lower = picked.path.toLowerCase();
    final mime = lower.endsWith('.png')
        ? 'image/png'
        : lower.endsWith('.webp')
            ? 'image/webp'
            : 'image/jpeg';
    setState(() {
      _error = null;
      _photoBytes = bytes;
      _photoMime = mime;
      _mediaLabel = picked.name;
    });
  }

  Future<void> _submit(List<FeedUnitOption> units) async {
    final text = _bodyCtrl.text.trim();
    if (text.isEmpty || _submitting) return;
    final unit = _selectedUnit(units);
    if (unit == null) return;

    setState(() {
      _submitting = true;
      _error = null;
    });

    final tags = _parseTags(_tagsCtrl.text);
    final session = ref.read(shellSessionProvider);
    final isLive =
        session.isLiveConnected && !session.activeOrgId.startsWith('org-');

    try {
      if (_isEditing) {
        await ref
            .read(civicFeedProvider.notifier)
            .editPost(postId: widget.editingPost!.id, body: text, tags: tags);
        if (!mounted) return;
        Navigator.of(context).pop();
        ref
            .read(ertadFeedbackProvider.notifier)
            .showSuccess(
              shellTr(
                context,
                'feed_post_updated',
                fallback: 'Post updated',
              ),
            );
        return;
      }

      String? attachmentId;
      if (isLive && _photoBytes != null && _photoMime != null) {
        final uploadRes = await ref
            .read(mobileApiClientProvider)
            .uploadFeedAttachment(
              organizationId: session.activeOrgId,
              bytes: _photoBytes!,
              contentType: _photoMime!,
            );
        attachmentId = uploadRes['id']?.toString();
      }

      final allowOfficial =
          !_quoteMustStayInUnit && unit.canPostDescendants && _descendantBroadcast;
      await ref
          .read(civicFeedProvider.notifier)
          .createPost(
            unitId: unit.id,
            body: text,
            audienceScope: allowOfficial ? 'unit_and_descendants' : 'unit_only',
            postKind: _isQuoting
                ? 'quote'
                : (allowOfficial ? 'official' : 'member'),
            tags: tags,
            quotedPostId: widget.quotedPost?.id,
            attachmentId: attachmentId,
            publicShareable: allowOfficial && _publicShareable,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      ref
          .read(ertadFeedbackProvider.notifier)
          .showSuccess(
            shellTr(context, 'feed_post_created', fallback: 'Post published'),
          );
    } on MobileApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = shellTr(
          context,
          'unexpected_view_error',
          fallback: 'Could not publish post',
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.ertad;
    final units = ref.watch(civicFeedProvider).units;
    final currentUnit = _selectedUnit(units);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    final title = _isEditing
        ? shellTr(context, 'feed_composer_title_edit', fallback: 'Edit post')
        : _isQuoting
        ? shellTr(
            context,
            'feed_composer_title_quote',
            fallback: 'Quote in feed',
          )
        : shellTr(context, 'feed_composer_title_new', fallback: 'New post');

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ErtadModalSheetHeader(
              icon: _isEditing
                  ? Icons.edit_outlined
                  : (_isQuoting ? Icons.format_quote_rounded : Icons.edit_note_rounded),
              title: title,
              closeTooltip: shellTr(context, 'close', fallback: 'Close'),
            ),
            if (!_isEditing && units.length > 1 && !_quoteMustStayInUnit) ...[
              const SizedBox(height: 8),
              ErtadSelectField<String>(
                label: shellTr(context, 'switch_group', fallback: 'Group'),
                value: currentUnit?.id,
                hasSelection: currentUnit != null,
                sheetIcon: Icons.groups_rounded,
                enabled: !_submitting,
                options: units
                    .where((u) => u.canPostUnit || u.canPostDescendants)
                    .map(
                      (u) => ErtadSelectOption<String>(
                        value: u.id,
                        label: u.name,
                      ),
                    )
                    .toList(growable: false),
                onChanged: (val) => setState(() {
                  _selectedUnitId = val;
                  _descendantBroadcast = false;
                  _publicShareable = false;
                }),
              ),
            ],
            if (!_isEditing &&
                !_quoteMustStayInUnit &&
                (currentUnit?.canPostDescendants ?? false)) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  shellTr(
                    context,
                    'feed_scope_descendants',
                    fallback: 'Region & subgroups (Official)',
                  ),
                ),
                value: _descendantBroadcast,
                onChanged: _submitting
                    ? null
                    : (v) => setState(() {
                        _descendantBroadcast = v;
                        if (!v) _publicShareable = false;
                      }),
              ),
              if (_descendantBroadcast)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    shellTr(
                      context,
                      'feed_public_share_toggle',
                      fallback: 'Allow external sharing',
                    ),
                  ),
                  value: _publicShareable,
                  onChanged: _submitting
                      ? null
                      : (v) => setState(() => _publicShareable = v),
                ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _bodyCtrl,
              minLines: 4,
              maxLines: 8,
              maxLength: 2000,
              decoration: InputDecoration(
                hintText: shellTr(
                  context,
                  'feed_composer_hint',
                  fallback: 'Share an update or idea with your group...',
                ),
                filled: true,
                fillColor: p.elevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(color: p.hairline),
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _tagsCtrl,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.tag_rounded, size: 18),
                hintText: shellTr(
                  context,
                  'feed_tags_hint',
                  fallback: 'Tags (max 2, comma-separated)',
                ),
                filled: true,
                fillColor: p.elevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: p.hairline),
                ),
              ),
            ),
            if (_isQuoting && widget.quotedPost != null) ...[
              const SizedBox(height: 12),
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
                      '${widget.quotedPost!.author.label} · ${widget.quotedPost!.unitName}',
                      style: Theme.of(
                        context,
                      ).textTheme.labelMedium?.copyWith(color: p.primary),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      widget.quotedPost!.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
            if (_photoBytes != null) ...[
              const SizedBox(height: 12),
              Stack(
                children: [
                  if (_isVideoSelected)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      decoration: BoxDecoration(
                        color: p.elevated,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: p.hairline),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.videocam_rounded,
                            color: p.primary,
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _mediaLabel ?? 'Video',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodyMedium
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                                Text(
                                  '${(_photoBytes!.length / (1024 * 1024)).toStringAsFixed(1)} MB · $_photoMime',
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(color: p.muted),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 36),
                        ],
                      ),
                    )
                  else
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(
                        _photoBytes!,
                        height: 160,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: IconButton.filledTonal(
                      tooltip: shellTr(context, 'close', fallback: 'Close'),
                      onPressed: () => setState(() {
                        _photoBytes = null;
                        _photoMime = null;
                        _mediaLabel = null;
                      }),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              ErtadStateBanner(
                icon: Icons.error_outline_rounded,
                tone: ErtadTone.danger,
                message: _error!,
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                if (!_isEditing)
                  OutlinedButton.icon(
                    onPressed: _submitting ? null : _pickMedia,
                    icon: const Icon(Icons.perm_media_outlined, size: 18),
                    label: Text(
                      shellTr(context, 'feed_add_media', fallback: 'Media'),
                    ),
                  ),
                const Spacer(),
                FilledButton(
                  onPressed: _submitting ? null : () => _submit(units),
                  child: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          shellTr(
                            context,
                            _isEditing ? 'feed_save_btn' : 'feed_post_btn',
                            fallback: _isEditing ? 'Save' : 'Publish',
                          ),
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
