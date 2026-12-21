part of 'mobile_api_client.dart';

extension MobileApiFeedExtension on MobileApiClient {
  /// Fetches ranked/chronological unified Civic Stream items (`/mobile/feed`).
  Future<Map<String, dynamic>> fetchFeed({
    required String organizationId,
    String mode = 'for_you',
    String scope = 'all',
    String? tag,
    String? unitId,
    int page = 1,
    int limit = 20,
  }) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/mobile/feed',
        queryParameters: <String, dynamic>{
          'organizationId': organizationId,
          'mode': mode,
          'scope': scope,
          if (tag != null && tag.isNotEmpty) 'tag': tag,
          if (unitId != null && unitId.isNotEmpty) 'unitId': unitId,
          'page': page,
          'limit': limit,
        },
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  /// Fetches units and posting permissions for the feed composer (`/mobile/feed/units`).
  Future<Map<String, dynamic>> fetchFeedUnits({
    required String organizationId,
  }) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/mobile/feed/units',
        queryParameters: <String, dynamic>{'organizationId': organizationId},
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  /// Creates a new post or quote post in the Civic Feed (`/mobile/feed/posts`).
  Future<Map<String, dynamic>> createFeedPost({
    required String organizationId,
    required String unitId,
    required String body,
    String audienceScope = 'unit_only',
    String postKind = 'member',
    List<String> tags = const [],
    String? quotedPostId,
    String? attachmentId,
    bool publicShareable = false,
    String? idempotencyKey,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/mobile/feed/posts',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
          'unitId': unitId,
          'audienceScope': audienceScope,
          'postKind': postKind,
          'body': body,
          'tags': tags,
          if (quotedPostId != null && quotedPostId.isNotEmpty)
            'quotedPostId': quotedPostId,
          if (attachmentId != null && attachmentId.isNotEmpty)
            'attachmentId': attachmentId,
          'publicShareable': publicShareable,
        },
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  /// Edits an authored post within the 15-minute window (`/mobile/feed/posts/:id`).
  Future<Map<String, dynamic>> editFeedPost({
    required String organizationId,
    required String postId,
    required String body,
    List<String>? tags,
    String? idempotencyKey,
  }) async {
    try {
      final res = await _dio.patch<Map<String, dynamic>>(
        '/mobile/feed/posts/$postId',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
          'body': body,
          'tags': ?tags,
        },
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  /// Soft-deletes a post as author or moderator (`/mobile/feed/posts/:id`).
  Future<void> deleteFeedPost({
    required String organizationId,
    required String postId,
    String? idempotencyKey,
  }) async {
    try {
      await _dio.delete<Map<String, dynamic>>(
        '/mobile/feed/posts/$postId',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
        },
      );
    } catch (e) {
      _rethrow(e);
    }
  }

  /// Uploads an image attachment for a feed post (`/mobile/feed/attachments`).
  Future<Map<String, dynamic>> uploadFeedAttachment({
    required String organizationId,
    required Uint8List bytes,
    required String contentType,
    String? idempotencyKey,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/mobile/feed/attachments',
        queryParameters: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
        },
        data: bytes,
        options: Options(
          contentType: contentType,
          sendTimeout: const Duration(seconds: 60),
          receiveTimeout: const Duration(seconds: 60),
          headers: <String, dynamic>{'Content-Length': bytes.length},
        ),
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  /// Downloads EXIF-stripped image bytes for a feed post (`/mobile/feed/attachments/:id`).
  Future<Uint8List> downloadFeedAttachment({
    required String organizationId,
    required String attachmentId,
  }) async {
    try {
      final res = await _dio.get<List<int>>(
        '/mobile/feed/attachments/$attachmentId',
        queryParameters: <String, dynamic>{'organizationId': organizationId},
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      return Uint8List.fromList(res.data ?? const <int>[]);
    } catch (e) {
      _rethrow(e);
    }
  }

  Future<Map<String, dynamic>> toggleFeedReaction({
    required String organizationId,
    required String postId,
    required String emoji,
    String? idempotencyKey,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/mobile/feed/posts/$postId/react',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
          'emoji': emoji,
        },
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  Future<Map<String, dynamic>> toggleFeedBookmark({
    required String organizationId,
    required String postId,
    String? idempotencyKey,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/mobile/feed/posts/$postId/bookmark',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
        },
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  Future<Map<String, dynamic>> ackFeedPost({
    required String organizationId,
    required String postId,
    String? idempotencyKey,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/mobile/feed/posts/$postId/ack',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
        },
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  Future<Map<String, dynamic>> fetchFeedComments({
    required String organizationId,
    required String postId,
    int page = 1,
  }) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/mobile/feed/posts/$postId/comments',
        queryParameters: <String, dynamic>{
          'organizationId': organizationId,
          'page': page,
        },
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  Future<Map<String, dynamic>> createFeedComment({
    required String organizationId,
    required String postId,
    required String body,
    String? parentCommentId,
    String? idempotencyKey,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/mobile/feed/posts/$postId/comments',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
          'body': body,
          if (parentCommentId != null && parentCommentId.isNotEmpty)
            'parentCommentId': parentCommentId,
        },
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  Future<void> deleteFeedComment({
    required String organizationId,
    required String postId,
    required String commentId,
    String? idempotencyKey,
  }) async {
    try {
      await _dio.delete<Map<String, dynamic>>(
        '/mobile/feed/posts/$postId/comments/$commentId',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
        },
      );
    } catch (e) {
      _rethrow(e);
    }
  }

  Future<Map<String, dynamic>> pinFeedPost({
    required String organizationId,
    required String postId,
    required bool pinned,
    String? idempotencyKey,
  }) async {
    try {
      return await _withDevStepUpRetry(() async {
        final res = await _dio.post<Map<String, dynamic>>(
          '/mobile/feed/posts/$postId/pin',
          data: <String, dynamic>{
            'organizationId': organizationId,
            'key': idempotencyKey ?? newIdempotencyKey(),
            'pinned': pinned,
          },
        );
        return Map<String, dynamic>.from(res.data ?? const {});
      });
    } catch (e) {
      _rethrow(e);
    }
  }

  Future<void> reportFeedPost({
    required String organizationId,
    required String postId,
    required String category,
    String? commentId,
    String? idempotencyKey,
  }) async {
    try {
      await _dio.post<Map<String, dynamic>>(
        '/mobile/feed/posts/$postId/report',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'key': idempotencyKey ?? newIdempotencyKey(),
          'category': category,
          if (commentId != null && commentId.isNotEmpty) 'commentId': commentId,
        },
      );
    } catch (e) {
      _rethrow(e);
    }
  }

  Future<void> recordFeedImpressions({
    required String organizationId,
    required List<String> postIds,
  }) async {
    if (postIds.isEmpty) return;
    try {
      await _dio.post<Map<String, dynamic>>(
        '/mobile/feed/impressions',
        data: <String, dynamic>{
          'organizationId': organizationId,
          'postIds': postIds.take(50).toList(growable: false),
        },
      );
    } catch (_) {
      // Batch impression telemetry is best-effort and never blocks feed UX.
    }
  }

  /// Fetches member notification & anti-fatigue feed preferences (`/mobile/account/notifications`).
  Future<Map<String, dynamic>> fetchNotificationPreferences() async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        '/mobile/account/notifications',
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }

  /// Updates anti-fatigue Civic Feed alert mode and quiet hours (`/mobile/account/notifications`).
  Future<Map<String, dynamic>> updateNotificationPreferences({
    String? feedMode,
    bool? quietHoursEnabled,
    int? quietStartHour,
    int? quietEndHour,
  }) async {
    try {
      final res = await _dio.post<Map<String, dynamic>>(
        '/mobile/account/notifications',
        data: <String, dynamic>{
          'feedMode': ?feedMode,
          'quietHoursEnabled': ?quietHoursEnabled,
          'quietStartHour': ?quietStartHour,
          'quietEndHour': ?quietEndHour,
        },
      );
      return Map<String, dynamic>.from(res.data ?? const {});
    } catch (e) {
      _rethrow(e);
    }
  }
}
