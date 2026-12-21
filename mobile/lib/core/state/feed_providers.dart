import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/feed_item.dart';
import '../../models/poll.dart';
import '../network/media_cache_service.dart';
import '../network/mobile_api_client.dart';
import 'offline_action_queue.dart';
import 'shell_providers.dart';

@immutable
class CivicFeedState {
  final FeedMode mode;
  final FeedScope scope;
  final String? activeTag;
  final List<FeedItem> items;
  final List<FeedUnitOption> units;
  final bool restricted;
  final int page;
  final int total;
  final bool hasMore;
  final String? caughtUpAfterId;
  final int pendingOfflineCount;
  final bool isLoading;
  final bool isLoadingMore;
  final String? errorMessage;

  const CivicFeedState({
    this.mode = FeedMode.forYou,
    this.scope = FeedScope.all,
    this.activeTag,
    this.items = const [],
    this.units = const [],
    this.restricted = false,
    this.page = 1,
    this.total = 0,
    this.hasMore = false,
    this.caughtUpAfterId,
    this.pendingOfflineCount = 0,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.errorMessage,
  });

  CivicFeedState copyWith({
    FeedMode? mode,
    FeedScope? scope,
    String? activeTag,
    bool clearTag = false,
    List<FeedItem>? items,
    List<FeedUnitOption>? units,
    bool? restricted,
    int? page,
    int? total,
    bool? hasMore,
    String? caughtUpAfterId,
    bool clearCaughtUp = false,
    int? pendingOfflineCount,
    bool? isLoading,
    bool? isLoadingMore,
    String? errorMessage,
    bool clearError = false,
  }) {
    return CivicFeedState(
      mode: mode ?? this.mode,
      scope: scope ?? this.scope,
      activeTag: clearTag ? null : (activeTag ?? this.activeTag),
      items: items ?? this.items,
      units: units ?? this.units,
      restricted: restricted ?? this.restricted,
      page: page ?? this.page,
      total: total ?? this.total,
      hasMore: hasMore ?? this.hasMore,
      caughtUpAfterId: clearCaughtUp
          ? null
          : (caughtUpAfterId ?? this.caughtUpAfterId),
      pendingOfflineCount: pendingOfflineCount ?? this.pendingOfflineCount,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class CivicFeedNotifier extends StateNotifier<CivicFeedState> {
  static const int _maxCachedImages = 20;
  static const int _pageSize = 20;

  final Ref _ref;
  final MobileApiClient _api;
  final Set<String> _pendingImpressions = <String>{};
  final Map<String, Uint8List> _imageCache = <String, Uint8List>{};
  final Map<String, Future<Uint8List?>> _imageInFlight =
      <String, Future<Uint8List?>>{};
  Timer? _impressionTimer;
  String _lastOrgKey = '';
  String _lastMemberId = '';
  bool _lastAuthenticated = false;
  List<FeedItem>? _demoItems;

  CivicFeedNotifier(this._ref, this._api) : super(const CivicFeedState()) {
    Future<void>.microtask(() {
      if (mounted) onSessionChanged(_ref.read(shellSessionProvider));
    });
  }

  ShellSessionState get _session => _ref.read(shellSessionProvider);

  bool get _isLiveOrg =>
      _session.isLiveConnected &&
      _session.activeOrgId.isNotEmpty &&
      !_session.activeOrgId.startsWith('org-');

  @override
  void dispose() {
    _impressionTimer?.cancel();
    super.dispose();
  }

  void onSessionChanged(ShellSessionState session) {
    final wasAuthenticated = _lastAuthenticated;
    final accountChanged =
        session.memberId != _lastMemberId ||
        session.isAuthenticated != _lastAuthenticated;
    if (accountChanged) {
      _lastMemberId = session.memberId;
      _lastAuthenticated = session.isAuthenticated;
      _pendingImpressions.clear();
      _imageCache.clear();
      _imageInFlight.clear();
      _demoItems = null;
      _impressionTimer?.cancel();
      state = const CivicFeedState();
    }
    final key =
        '${session.memberId}:${session.isAuthenticated}:${session.activeOrgId}:${session.isLiveConnected}:${session.devPersona.name}';
    if (key == _lastOrgKey) return;
    _lastOrgKey = key;
    if (!session.isAuthenticated && (kReleaseMode || wasAuthenticated)) {
      _lastOrgKey = '';
      return;
    }
    _pendingImpressions.clear();
    refresh();
  }

  Future<void> setMode(FeedMode mode) async {
    if (state.mode == mode) return;
    state = state.copyWith(mode: mode, clearError: true);
    await refresh();
  }

  Future<void> setScope(FeedScope scope) async {
    if (state.scope == scope) return;
    state = state.copyWith(scope: scope, clearError: true);
    await refresh();
  }

  Future<void> setTagFilter(String? tag) async {
    final normalized = tag?.trim().toLowerCase();
    if (normalized == null || normalized.isEmpty) {
      if (state.activeTag == null) return;
      state = state.copyWith(clearTag: true, clearError: true);
    } else {
      if (state.activeTag == normalized) return;
      state = state.copyWith(activeTag: normalized, clearError: true);
    }
    await refresh();
  }

  OfflineActionQueue _offlineQueueFor(String orgId) =>
      OfflineActionQueue(namespace: 'feed_${_session.memberNamespace}_$orgId');

  bool _isTransientOfflineError(Object error) {
    if (error is MobileApiException) {
      final code = error.statusCode ?? 0;
      return code == 0 || code >= 500 || code == 429;
    }
    return true;
  }

  Future<void> _enqueueOfflineFeedAction({
    required String key,
    required String kind,
    required Map<String, dynamic> payload,
  }) async {
    final queue = _offlineQueueFor(_session.activeOrgId);
    final nextCount = await queue.enqueue(
      OfflineQueuedAction(
        idempotencyKey: key,
        kind: kind,
        organizationId: _session.activeOrgId,
        payload: payload,
        createdAtIso: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    if (mounted) state = state.copyWith(pendingOfflineCount: nextCount);
  }

  Future<void> refresh() async {
    await flushImpressions();
    final session = _session;
    if (session.activeOrgId.startsWith('org-') ||
        (!kReleaseMode &&
            !session.isAuthenticated &&
            !session.isLiveConnected &&
            !session.hasOrganization)) {
      _loadDemoFeed(session);
      return;
    }
    if (!session.isAuthenticated ||
        !session.hasOrganization ||
        session.activeOrgId.isEmpty) {
      state = state.copyWith(
        items: const [],
        units: const [],
        hasMore: false,
        total: 0,
        pendingOfflineCount: 0,
        isLoading: false,
        clearCaughtUp: true,
        clearError: true,
      );
      return;
    }
    if (!session.isLiveConnected) {
      final cached = await _restoreCache(session.activeOrgId);
      final qCount = await _offlineQueueFor(session.activeOrgId)
          .count()
          .catchError((_) => 0);
      if (!mounted) return;
      state = state.copyWith(
        items: cached,
        pendingOfflineCount: qCount,
        hasMore: false,
        isLoading: false,
        isLoadingMore: false,
      );
      return;
    }

    state = state.copyWith(isLoading: true, clearError: true);
    int pendingOffline = state.pendingOfflineCount;
    try {
      final queue = _offlineQueueFor(session.activeOrgId);
      final flushRes = await queue.flushDetailed(_api);
      pendingOffline = flushRes.remaining;
    } catch (_) {
      // Keep queued actions untouched when connectivity is still offline.
      pendingOffline = await _offlineQueueFor(session.activeOrgId).count();
    }
    try {
      final results = await Future.wait<Map<String, dynamic>>([
        _api.fetchFeed(
          organizationId: session.activeOrgId,
          mode: state.mode.apiValue,
          scope: state.scope.apiValue,
          tag: state.activeTag,
          page: 1,
          limit: _pageSize,
        ),
        _api.fetchFeedUnits(organizationId: session.activeOrgId),
      ]);
      if (!mounted) return;
      final feedRes = FeedPageResult.fromJson(results[0]);
      final rawUnits = (results[1]['items'] as List?) ?? const [];
      final units = rawUnits
          .whereType<Map>()
          .map((e) => FeedUnitOption.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false);

      state = state.copyWith(
        items: feedRes.items,
        units: units,
        restricted: results[1]['restricted'] == true,
        page: 1,
        total: feedRes.total,
        hasMore: feedRes.hasMore,
        caughtUpAfterId: feedRes.caughtUpAfterId,
        clearCaughtUp: feedRes.caughtUpAfterId == null,
        pendingOfflineCount: pendingOffline,
        isLoading: false,
        isLoadingMore: false,
      );
      unawaited(_persistCache(session.activeOrgId, feedRes));
    } on MobileApiException catch (e) {
      if (!mounted) return;
      final cached = await _restoreCache(session.activeOrgId);
      if (!mounted) return;
      state = state.copyWith(
        items: state.items.isNotEmpty ? state.items : cached,
        pendingOfflineCount: pendingOffline,
        isLoading: false,
        errorMessage: e.message,
      );
    } catch (_) {
      if (!mounted) return;
      final cached = await _restoreCache(session.activeOrgId);
      if (!mounted) return;
      state = state.copyWith(
        items: state.items.isNotEmpty ? state.items : cached,
        pendingOfflineCount: pendingOffline,
        isLoading: false,
      );
    }
  }

  Future<void> loadMore() async {
    if (state.isLoading || state.isLoadingMore || !state.hasMore || !_isLiveOrg) {
      return;
    }
    final nextPage = state.page + 1;
    state = state.copyWith(isLoadingMore: true);
    try {
      final res = await _api.fetchFeed(
        organizationId: _session.activeOrgId,
        mode: state.mode.apiValue,
        scope: state.scope.apiValue,
        tag: state.activeTag,
        page: nextPage,
        limit: _pageSize,
      );
      if (!mounted) return;
      final parsed = FeedPageResult.fromJson(res);
      final seenIds = state.items.map((e) => e.id).toSet();
      final merged = [
        ...state.items,
        ...parsed.items.where((item) => !seenIds.contains(item.id)),
      ];
      state = state.copyWith(
        items: merged,
        page: nextPage,
        total: parsed.total,
        hasMore: parsed.hasMore,
        caughtUpAfterId: parsed.caughtUpAfterId ?? state.caughtUpAfterId,
        isLoadingMore: false,
      );
    } catch (_) {
      if (!mounted) return;
      state = state.copyWith(isLoadingMore: false);
    }
  }

  Future<void> createPost({
    required String unitId,
    required String body,
    String audienceScope = 'unit_only',
    String postKind = 'member',
    List<String> tags = const [],
    String? quotedPostId,
    String? attachmentId,
    bool publicShareable = false,
  }) async {
    if (!_isLiveOrg) {
      final created = FeedPostData(
        id: 'demo-post-${DateTime.now().microsecondsSinceEpoch}',
        unitId: unitId,
        unitName: _session.groups.isNotEmpty
            ? _session.groups.first.unitName
            : 'Group',
        audienceScope: audienceScope,
        postKind: postKind,
        isOfficial: postKind == 'official',
        body: body,
        tags: tags,
        isPinned: false,
        publicShareable: publicShareable,
        createdAt: DateTime.now().toUtc().toIso8601String(),
        mine: true,
        author: const FeedAuthor(
          memberId: 'demo-self',
          memberCode: 'DEM001',
          optIn: false,
          roleKind: 'member',
          label: 'You',
        ),
        reactions: const {},
        myReactions: const [],
        reactionsCount: 0,
        commentsCount: 0,
        acksCount: 0,
        myAck: false,
        myBookmarked: false,
        viewsCount: 1,
        attachmentIds: const [],
        canManage: false,
        canModerate: false,
        canEdit: true,
      );
      final item = FeedItem(
        id: created.id,
        kind: 'post',
        unitId: unitId,
        unitName: created.unitName,
        createdAt: created.createdAt,
        isPinned: false,
        isOfficial: created.isOfficial,
        tags: tags,
        score: 10.0,
        rawPayload: created.toJson(),
        postData: created,
      );
      final currentDemo = _demoItems ?? state.items;
      _demoItems = [item, ...currentDemo];
      state = state.copyWith(items: [item, ...state.items]);
      return;
    }

    final key = _api.newIdempotencyKey();
    try {
      await _api.createFeedPost(
        organizationId: _session.activeOrgId,
        unitId: unitId,
        body: body,
        audienceScope: audienceScope,
        postKind: postKind,
        tags: tags,
        quotedPostId: quotedPostId,
        attachmentId: attachmentId,
        publicShareable: publicShareable,
        idempotencyKey: key,
      );
      await refresh();
    } catch (e) {
      if (!_isTransientOfflineError(e)) rethrow;
      await _enqueueOfflineFeedAction(
        key: key,
        kind: 'feed_post',
        payload: <String, dynamic>{
          'unitId': unitId,
          'body': body,
          'audienceScope': audienceScope,
          'postKind': postKind,
          'tags': tags,
          'quotedPostId': ?quotedPostId,
          'attachmentId': ?attachmentId,
          'publicShareable': publicShareable,
        },
      );
      final unitName = state.units
          .where((u) => u.id == unitId)
          .map((u) => u.name)
          .firstOrNull ??
          (_session.groups.isNotEmpty ? _session.groups.first.unitName : 'Group');
      final pendingPost = FeedPostData(
        id: 'offline-$key',
        unitId: unitId,
        unitName: unitName,
        audienceScope: audienceScope,
        postKind: postKind,
        isOfficial: postKind == 'official',
        body: body,
        tags: tags,
        isPinned: false,
        publicShareable: publicShareable,
        createdAt: DateTime.now().toUtc().toIso8601String(),
        mine: true,
        author: const FeedAuthor(
          memberId: 'self-pending',
          memberCode: 'SYNC',
          optIn: false,
          roleKind: 'member',
          label: 'You',
        ),
        reactions: const {},
        myReactions: const [],
        reactionsCount: 0,
        commentsCount: 0,
        acksCount: 0,
        myAck: false,
        myBookmarked: false,
        viewsCount: 1,
        attachmentIds: const [],
        canManage: false,
        canModerate: false,
        canEdit: false,
      );
      if (mounted) {
        state = state.copyWith(
          items: [
            FeedItem(
              id: pendingPost.id,
              kind: 'post',
              unitId: unitId,
              unitName: unitName,
              createdAt: pendingPost.createdAt,
              isPinned: false,
              isOfficial: pendingPost.isOfficial,
              tags: tags,
              score: 100.0,
              rawPayload: pendingPost.toJson(),
              postData: pendingPost,
            ),
            ...state.items,
          ],
        );
      }
    }
  }

  Future<void> editPost({
    required String postId,
    required String body,
    List<String>? tags,
  }) async {
    if (!_isLiveOrg) return;
    final res = await _api.editFeedPost(
      organizationId: _session.activeOrgId,
      postId: postId,
      body: body,
      tags: tags,
    );
    _replacePost(FeedPostData.fromJson(res));
  }

  Future<void> deletePost(String postId) async {
    if (!_isLiveOrg) {
      _demoItems = (_demoItems ?? state.items)
          .where((i) => i.id != postId)
          .toList(growable: false);
      state = state.copyWith(
        items: state.items.where((i) => i.id != postId).toList(growable: false),
      );
      return;
    }
    await _api.deleteFeedPost(
      organizationId: _session.activeOrgId,
      postId: postId,
    );
    if (!mounted) return;
    state = state.copyWith(
      items: state.items.where((i) => i.id != postId).toList(growable: false),
    );
  }

  Future<void> toggleReaction(String postId, String emoji) async {
    final idx = state.items.indexWhere(
      (i) => i.kind == 'post' && i.postData?.id == postId,
    );
    if (idx < 0) return;
    final prevPost = state.items[idx].postData!;
    final nextMy = List<String>.from(prevPost.myReactions);
    final nextCounts = Map<String, int>.from(prevPost.reactions);
    var delta = 0;
    if (nextMy.contains(emoji)) {
      nextMy.remove(emoji);
      final count = (nextCounts[emoji] ?? 1) - 1;
      if (count <= 0) {
        nextCounts.remove(emoji);
      } else {
        nextCounts[emoji] = count;
      }
      delta = -1;
    } else {
      nextMy.add(emoji);
      nextCounts[emoji] = (nextCounts[emoji] ?? 0) + 1;
      delta = 1;
    }

    _replacePost(
      prevPost.copyWith(
        myReactions: nextMy,
        reactions: nextCounts,
        reactionsCount: (prevPost.reactionsCount + delta).clamp(0, 999999),
      ),
    );

    if (!_isLiveOrg) return;
    final key = _api.newIdempotencyKey();
    try {
      final res = await _api.toggleFeedReaction(
        organizationId: _session.activeOrgId,
        postId: postId,
        emoji: emoji,
        idempotencyKey: key,
      );
      if (res['post'] is Map && mounted) {
        _replacePost(
          FeedPostData.fromJson(
            Map<String, dynamic>.from(res['post'] as Map),
          ),
        );
      }
    } catch (e) {
      if (_isTransientOfflineError(e)) {
        await _enqueueOfflineFeedAction(
          key: key,
          kind: 'feed_react',
          payload: <String, dynamic>{'postId': postId, 'emoji': emoji},
        );
        return;
      }
      if (mounted) _replacePost(prevPost);
      rethrow;
    }
  }

  Future<void> toggleBookmark(String postId) async {
    final idx = state.items.indexWhere(
      (i) => i.kind == 'post' && i.postData?.id == postId,
    );
    if (idx < 0) return;
    final prevPost = state.items[idx].postData!;
    final nextVal = !prevPost.myBookmarked;
    _replacePost(prevPost.copyWith(myBookmarked: nextVal));
    if (!nextVal && state.scope == FeedScope.saved) {
      state = state.copyWith(
        items: state.items
            .where((i) => i.postData?.id != postId)
            .toList(growable: false),
      );
    }

    if (!_isLiveOrg) return;
    final key = _api.newIdempotencyKey();
    try {
      await _api.toggleFeedBookmark(
        organizationId: _session.activeOrgId,
        postId: postId,
        idempotencyKey: key,
      );
    } catch (e) {
      if (_isTransientOfflineError(e)) {
        await _enqueueOfflineFeedAction(
          key: key,
          kind: 'feed_bookmark',
          payload: <String, dynamic>{'postId': postId},
        );
        return;
      }
      if (mounted) _replacePost(prevPost);
      rethrow;
    }
  }

  Future<void> ackPost(String postId) async {
    final idx = state.items.indexWhere(
      (i) => i.kind == 'post' && i.postData?.id == postId,
    );
    if (idx < 0) return;
    final prevPost = state.items[idx].postData!;
    if (prevPost.myAck) return;
    _replacePost(
      prevPost.copyWith(myAck: true, acksCount: prevPost.acksCount + 1),
    );

    if (!_isLiveOrg) return;
    final key = _api.newIdempotencyKey();
    try {
      final res = await _api.ackFeedPost(
        organizationId: _session.activeOrgId,
        postId: postId,
        idempotencyKey: key,
      );
      if (mounted && res['acksCount'] is num) {
        _replacePost(
          prevPost.copyWith(
            myAck: true,
            acksCount: (res['acksCount'] as num).toInt(),
          ),
        );
      }
    } catch (e) {
      if (_isTransientOfflineError(e)) {
        await _enqueueOfflineFeedAction(
          key: key,
          kind: 'feed_ack',
          payload: <String, dynamic>{'postId': postId},
        );
        return;
      }
      if (mounted) _replacePost(prevPost);
      rethrow;
    }
  }

  Future<void> pinPost(String postId, {required bool pinned}) async {
    if (!_isLiveOrg) return;
    await _api.pinFeedPost(
      organizationId: _session.activeOrgId,
      postId: postId,
      pinned: pinned,
    );
    await refresh();
  }

  Future<void> reportPost(String postId, String category) async {
    if (!_isLiveOrg) return;
    await _api.reportFeedPost(
      organizationId: _session.activeOrgId,
      postId: postId,
      category: category,
    );
  }

  Future<FeedComment?> addComment({
    required String postId,
    required String body,
    String? parentCommentId,
  }) async {
    if (!_isLiveOrg) return null;
    final key = _api.newIdempotencyKey();
    try {
      final res = await _api.createFeedComment(
        organizationId: _session.activeOrgId,
        postId: postId,
        body: body,
        parentCommentId: parentCommentId,
        idempotencyKey: key,
      );
      incrementCommentCount(postId, 1);
      return FeedComment.fromJson(res);
    } catch (e) {
      if (!_isTransientOfflineError(e)) rethrow;
      await _enqueueOfflineFeedAction(
        key: key,
        kind: 'feed_comment',
        payload: <String, dynamic>{
          'postId': postId,
          'body': body,
          if (parentCommentId != null && parentCommentId.isNotEmpty)
            'parentCommentId': parentCommentId,
        },
      );
      incrementCommentCount(postId, 1);
      return FeedComment(
        id: 'offline-$key',
        postId: postId,
        parentCommentId: parentCommentId,
        body: body,
        mine: true,
        canDelete: false,
        author: const FeedAuthor(
          memberId: 'self-pending',
          memberCode: 'SYNC',
          optIn: false,
          roleKind: 'member',
          label: 'You',
        ),
        createdAt: DateTime.now().toUtc().toIso8601String(),
      );
    }
  }

  void incrementCommentCount(String postId, int delta) {
    final idx = state.items.indexWhere(
      (i) => i.kind == 'post' && i.postData?.id == postId,
    );
    if (idx < 0) return;
    final post = state.items[idx].postData!;
    _replacePost(
      post.copyWith(
        commentsCount: (post.commentsCount + delta).clamp(0, 999999),
      ),
    );
  }

  static final RegExp _uuidRe = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  void markPostSeen(String postId) {
    if (!_isLiveOrg ||
        !_session.isBiometricGateCleared ||
        !_uuidRe.hasMatch(postId)) {
      return;
    }
    if (_pendingImpressions.contains(postId)) return;
    _pendingImpressions.add(postId);
    _impressionTimer ??= Timer(const Duration(seconds: 8), () {
      _impressionTimer = null;
      unawaited(flushImpressions());
    });
  }

  Future<void> flushImpressions() async {
    _impressionTimer?.cancel();
    _impressionTimer = null;
    if (!_isLiveOrg ||
        !_session.isBiometricGateCleared ||
        _pendingImpressions.isEmpty) {
      _pendingImpressions.clear();
      return;
    }
    final batch = _pendingImpressions.take(50).toList(growable: false);
    _pendingImpressions.clear();
    await _api.recordFeedImpressions(
      organizationId: _session.activeOrgId,
      postIds: batch,
    );
  }

  Future<Uint8List?> loadAttachmentBytes(
    String orgId,
    String attachmentId, {
    String ext = 'webp',
  }) {
    final key = '$orgId:$attachmentId';
    final cached = _imageCache[key] ?? MediaCacheService.instance.getMemory(key);
    if (cached != null) return Future.value(cached);
    final existing = _imageInFlight[key];
    if (existing != null) return existing;

    final future = () async {
      try {
        final diskBytes = await MediaCacheService.instance.getBytes(key, ext: ext);
        if (diskBytes != null && diskBytes.isNotEmpty) {
          _imageCache[key] = diskBytes;
          return diskBytes;
        }
        final bytes = await _api.downloadFeedAttachment(
          organizationId: orgId,
          attachmentId: attachmentId,
        );
        if (_imageCache.length >= _maxCachedImages) {
          _imageCache.remove(_imageCache.keys.first);
        }
        _imageCache[key] = bytes;
        await MediaCacheService.instance.putBytes(key, bytes, ext: ext);
        return bytes;
      } catch (_) {
        return null;
      } finally {
        _imageInFlight.remove(key);
      }
    }();
    _imageInFlight[key] = future;
    return future;
  }

  Future<File?> loadAttachmentFile(
    String orgId,
    String attachmentId, {
    String ext = 'mp4',
  }) async {
    final key = '$orgId:$attachmentId';
    final existing = await MediaCacheService.instance.getCachedFile(key, ext: ext);
    if (existing != null) return existing;
    try {
      final bytes = await _api.downloadFeedAttachment(
        organizationId: orgId,
        attachmentId: attachmentId,
      );
      if (bytes.isEmpty) return null;
      return await MediaCacheService.instance.putBytes(key, bytes, ext: ext);
    } catch (_) {
      return null;
    }
  }

  void _replacePost(FeedPostData updated) {
    if (_demoItems != null) {
      _demoItems = _demoItems!
          .map(
            (item) => (item.kind == 'post' && item.postData?.id == updated.id)
                ? item.copyWithPost(updated)
                : item,
          )
          .toList(growable: false);
    }
    final next = state.items
        .map(
          (item) => (item.kind == 'post' && item.postData?.id == updated.id)
              ? item.copyWithPost(updated)
              : item,
        )
        .toList(growable: false);
    state = state.copyWith(items: next);
  }

  Future<void> _persistCache(String orgId, FeedPageResult page) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = jsonEncode(<String, dynamic>{
        'items': page.items.map((e) => e.toJson()).toList(growable: false),
        'caughtUpAfterId': page.caughtUpAfterId,
      });
      await prefs.setString(
        'ertad_feed_cache_v1_${_session.memberNamespace}_$orgId',
        payload,
      );
    } catch (_) {
      // Cache persistence is best-effort.
    }
  }

  Future<List<FeedItem>> _restoreCache(String orgId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(
        'ertad_feed_cache_v1_${_session.memberNamespace}_$orgId',
      );
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return FeedPageResult.fromJson(decoded).items;
    } catch (_) {
      return const [];
    }
  }

  void _loadDemoFeed(ShellSessionState session) {
    final now = DateTime.now().toUtc();
    final demoUnits = const <FeedUnitOption>[
      FeedUnitOption(
        id: 'demo-unit-1',
        name: 'Saburtalo Group',
        canPostUnit: true,
        canPostDescendants: true,
        canModerate: true,
      ),
    ];

    final demoPost = FeedPostData(
      id: 'demo-post-1',
      unitId: demoUnits.first.id,
      unitName: demoUnits.first.name,
      audienceScope: 'unit_and_descendants',
      postKind: 'official',
      isOfficial: true,
      body:
          'Welcome to the ERTAD Civic Stream — share updates, review polls, and join active local initiatives.',
      tags: const ['civic', 'community'],
      isPinned: true,
      publicShareable: false,
      createdAt: now.subtract(const Duration(hours: 1)).toIso8601String(),
      mine: false,
      author: const FeedAuthor(
        memberId: 'demo-coord',
        memberCode: 'C8M2K4',
        optIn: false,
        roleKind: 'coordinator',
        label: 'Group Coordinator #C8M2K4',
      ),
      reactions: const {'heart': 4, 'confirm': 2},
      myReactions: const [],
      reactionsCount: 6,
      commentsCount: 1,
      acksCount: 3,
      myAck: false,
      myBookmarked: false,
      viewsCount: 12,
      attachmentIds: const [],
      canManage: session.isGroupManager,
      canModerate: session.isGroupManager,
      canEdit: false,
    );

    _demoItems ??= <FeedItem>[
      FeedItem(
        id: demoPost.id,
        kind: 'post',
        unitId: demoPost.unitId,
        unitName: demoPost.unitName,
        createdAt: demoPost.createdAt,
        isPinned: true,
        isOfficial: true,
        tags: demoPost.tags,
        score: 42.0,
        rawPayload: demoPost.toJson(),
        postData: demoPost,
      ),
      ...session.livePolls
          .where((Poll p) => !p.isClosed)
          .map(
            (Poll p) => FeedItem(
              id: 'poll:${p.id}',
              kind: 'poll',
              unitId: demoUnits.first.id,
              unitName: demoUnits.first.name,
              createdAt: p.endAt ?? now.toUtc().toIso8601String(),
              isPinned: false,
              isOfficial: true,
              tags: const [],
              score: 30.0,
              rawPayload: <String, dynamic>{
                'id': p.id,
                'unitId': demoUnits.first.id,
                'unitName': demoUnits.first.name,
                'kind': p.type,
                'title': p.title,
                'description': p.description ?? '',
                'options': p.options.map((o) => o.text).toList(growable: false),
                'privacy': 'anonymous',
                'status': p.participationStatus ?? 'open',
                'closesAt': p.endAt ?? now.add(const Duration(days: 1)).toUtc().toIso8601String(),
                'voted': p.hasVoted,
                'canVote': !p.hasVoted && !p.isClosed,
                'quorum': 1,
                'version': 1,
              },
            ),
          ),
      ...session.liveWorkItems.map(
        (w) => FeedItem(
          id: 'task:${w['id']}',
          kind: 'task',
          unitId: w['unitId']?.toString() ?? demoUnits.first.id,
          unitName: w['unitName']?.toString() ?? demoUnits.first.name,
          createdAt: now.subtract(const Duration(hours: 3)).toIso8601String(),
          isPinned: false,
          isOfficial: true,
          tags: const [],
          score: 25.0,
          rawPayload: w,
        ),
      ),
    ];

    final allItems = _demoItems!;

    final filtered = allItems.where((item) {
      if (state.activeTag != null && !item.tags.contains(state.activeTag)) {
        return false;
      }
      return switch (state.scope) {
        FeedScope.all => true,
        FeedScope.myUnit => true,
        FeedScope.official => item.kind == 'post' && item.isOfficial,
        FeedScope.action => item.kind != 'post',
        FeedScope.saved => item.postData?.myBookmarked == true,
      };
    }).toList(growable: false);

    state = state.copyWith(
      items: filtered,
      units: demoUnits,
      page: 1,
      total: filtered.length,
      hasMore: false,
      isLoading: false,
      clearCaughtUp: true,
      clearError: true,
    );
  }
}

final civicFeedProvider =
    StateNotifierProvider<CivicFeedNotifier, CivicFeedState>((ref) {
      final notifier = CivicFeedNotifier(ref, ref.read(mobileApiClientProvider));
      ref.listen<ShellSessionState>(shellSessionProvider, (_, next) {
        notifier.onSessionChanged(next);
      });
      return notifier;
    });
