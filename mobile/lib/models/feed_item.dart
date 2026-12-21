enum FeedMode {
  forYou('for_you'),
  latest('latest');

  const FeedMode(this.apiValue);
  final String apiValue;
}

enum FeedScope {
  all('all'),
  myUnit('my_unit'),
  official('official'),
  action('action'),
  saved('saved');

  const FeedScope(this.apiValue);
  final String apiValue;
}

class FeedAuthor {
  final String memberId;
  final String memberCode;
  final bool optIn;
  final String roleKind;
  final String label;

  const FeedAuthor({
    required this.memberId,
    required this.memberCode,
    required this.optIn,
    required this.roleKind,
    required this.label,
  });

  factory FeedAuthor.fromJson(Map<String, dynamic> json) {
    return FeedAuthor(
      memberId: json['memberId']?.toString() ?? '',
      memberCode: json['memberCode']?.toString() ?? '',
      optIn: json['optIn'] == true,
      roleKind: json['roleKind']?.toString() ?? 'member',
      label: json['label']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'memberId': memberId,
        'memberCode': memberCode,
        'optIn': optIn,
        'roleKind': roleKind,
        'label': label,
      };
}

class FeedQuotedPost {
  final String id;
  final String unitId;
  final String unitName;
  final String audienceScope;
  final String postKind;
  final String body;
  final List<String> tags;
  final String createdAt;
  final FeedAuthor author;

  const FeedQuotedPost({
    required this.id,
    required this.unitId,
    required this.unitName,
    required this.audienceScope,
    required this.postKind,
    required this.body,
    required this.tags,
    required this.createdAt,
    required this.author,
  });

  factory FeedQuotedPost.fromJson(Map<String, dynamic> json) {
    return FeedQuotedPost(
      id: json['id']?.toString() ?? '',
      unitId: json['unitId']?.toString() ?? '',
      unitName: json['unitName']?.toString() ?? '',
      audienceScope: json['audienceScope']?.toString() ?? 'unit_only',
      postKind: json['postKind']?.toString() ?? 'member',
      body: json['body']?.toString() ?? '',
      tags: (json['tags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      createdAt: json['createdAt']?.toString() ?? '',
      author: FeedAuthor.fromJson(
        Map<String, dynamic>.from((json['author'] as Map?) ?? const {}),
      ),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'unitId': unitId,
        'unitName': unitName,
        'audienceScope': audienceScope,
        'postKind': postKind,
        'body': body,
        'tags': tags,
        'createdAt': createdAt,
        'author': author.toJson(),
      };
}

class FeedAttachmentMeta {
  final String id;
  final String mediaType;
  final int? width;
  final int? height;
  final int? durationMs;

  const FeedAttachmentMeta({
    required this.id,
    required this.mediaType,
    this.width,
    this.height,
    this.durationMs,
  });

  bool get isVideo => mediaType.startsWith('video/');

  String get cacheExt => switch (mediaType) {
        'video/mp4' => 'mp4',
        'video/webm' => 'webm',
        'image/webp' => 'webp',
        'image/jpeg' => 'jpg',
        _ => 'png',
      };

  double get clampedAspectRatio {
    if (width != null && height != null && height! > 0) {
      return (width! / height!).clamp(0.75, 1.78).toDouble();
    }
    return isVideo ? 16 / 9 : 16 / 10;
  }

  factory FeedAttachmentMeta.fromJson(Map<String, dynamic> json) {
    return FeedAttachmentMeta(
      id: json['id']?.toString() ?? '',
      mediaType: json['mediaType']?.toString() ?? 'image/webp',
      width: (json['width'] as num?)?.toInt(),
      height: (json['height'] as num?)?.toInt(),
      durationMs: (json['durationMs'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'mediaType': mediaType,
        if (width != null) 'width': width,
        if (height != null) 'height': height,
        if (durationMs != null) 'durationMs': durationMs,
      };
}

class FeedPostData {
  final String id;
  final String unitId;
  final String unitName;
  final String audienceScope;
  final String postKind;
  final bool isOfficial;
  final String body;
  final List<String> tags;
  final bool isPinned;
  final bool publicShareable;
  final String? editedAt;
  final String createdAt;
  final bool mine;
  final FeedAuthor author;
  final Map<String, int> reactions;
  final List<String> myReactions;
  final int reactionsCount;
  final int commentsCount;
  final int acksCount;
  final bool myAck;
  final bool myBookmarked;
  final int viewsCount;
  final List<String> attachmentIds;
  final List<FeedAttachmentMeta> attachments;
  final FeedQuotedPost? quotedPost;
  final String? promotedDecisionId;
  final String? promotedWorkId;
  final bool canManage;
  final bool canModerate;
  final bool canEdit;

  const FeedPostData({
    required this.id,
    required this.unitId,
    required this.unitName,
    required this.audienceScope,
    required this.postKind,
    required this.isOfficial,
    required this.body,
    required this.tags,
    required this.isPinned,
    required this.publicShareable,
    this.editedAt,
    required this.createdAt,
    required this.mine,
    required this.author,
    required this.reactions,
    required this.myReactions,
    required this.reactionsCount,
    required this.commentsCount,
    required this.acksCount,
    required this.myAck,
    required this.myBookmarked,
    required this.viewsCount,
    required this.attachmentIds,
    this.attachments = const [],
    this.quotedPost,
    this.promotedDecisionId,
    this.promotedWorkId,
    required this.canManage,
    required this.canModerate,
    required this.canEdit,
  });

  factory FeedPostData.fromJson(Map<String, dynamic> json) {
    final rawReacts = (json['reactions'] as Map?) ?? const {};
    final reactions = <String, int>{};
    for (final entry in rawReacts.entries) {
      reactions[entry.key.toString()] = (entry.value as num?)?.toInt() ?? 0;
    }
    return FeedPostData(
      id: json['id']?.toString() ?? '',
      unitId: json['unitId']?.toString() ?? '',
      unitName: json['unitName']?.toString() ?? '',
      audienceScope: json['audienceScope']?.toString() ?? 'unit_only',
      postKind: json['postKind']?.toString() ?? 'member',
      isOfficial: json['isOfficial'] == true || json['postKind'] == 'official',
      body: json['body']?.toString() ?? '',
      tags: (json['tags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      isPinned: json['isPinned'] == true,
      publicShareable: json['publicShareable'] == true,
      editedAt: json['editedAt']?.toString(),
      createdAt: json['createdAt']?.toString() ?? '',
      mine: json['mine'] == true,
      author: FeedAuthor.fromJson(
        Map<String, dynamic>.from((json['author'] as Map?) ?? const {}),
      ),
      reactions: reactions,
      myReactions:
          (json['myReactions'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
      reactionsCount: (json['reactionsCount'] as num?)?.toInt() ?? 0,
      commentsCount: (json['commentsCount'] as num?)?.toInt() ?? 0,
      acksCount: (json['acksCount'] as num?)?.toInt() ?? 0,
      myAck: json['myAck'] == true,
      myBookmarked: json['myBookmarked'] == true,
      viewsCount: (json['viewsCount'] as num?)?.toInt() ?? 0,
      attachmentIds:
          (json['attachmentIds'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
      attachments: (json['attachments'] as List?)
              ?.whereType<Map>()
              .map((m) => FeedAttachmentMeta.fromJson(Map<String, dynamic>.from(m)))
              .where((a) => a.id.isNotEmpty)
              .toList(growable: false) ??
          const [],
      quotedPost: json['quotedPost'] is Map
          ? FeedQuotedPost.fromJson(
              Map<String, dynamic>.from(json['quotedPost'] as Map),
            )
          : null,
      promotedDecisionId: json['promotedDecisionId']?.toString(),
      promotedWorkId: json['promotedWorkId']?.toString(),
      canManage: json['canManage'] == true,
      canModerate: json['canModerate'] == true,
      canEdit: json['canEdit'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'unitId': unitId,
        'unitName': unitName,
        'audienceScope': audienceScope,
        'postKind': postKind,
        'isOfficial': isOfficial,
        'body': body,
        'tags': tags,
        'isPinned': isPinned,
        'publicShareable': publicShareable,
        if (editedAt != null) 'editedAt': editedAt,
        'createdAt': createdAt,
        'mine': mine,
        'author': author.toJson(),
        'reactions': reactions,
        'myReactions': myReactions,
        'reactionsCount': reactionsCount,
        'commentsCount': commentsCount,
        'acksCount': acksCount,
        'myAck': myAck,
        'myBookmarked': myBookmarked,
        'viewsCount': viewsCount,
        'attachmentIds': attachmentIds,
        if (attachments.isNotEmpty)
          'attachments': attachments.map((e) => e.toJson()).toList(growable: false),
        if (quotedPost != null) 'quotedPost': quotedPost!.toJson(),
        if (promotedDecisionId != null)
          'promotedDecisionId': promotedDecisionId,
        if (promotedWorkId != null) 'promotedWorkId': promotedWorkId,
        'canManage': canManage,
        'canModerate': canModerate,
        'canEdit': canEdit,
      };

  FeedPostData copyWith({
    String? body,
    List<String>? tags,
    bool? isPinned,
    String? editedAt,
    Map<String, int>? reactions,
    List<String>? myReactions,
    int? reactionsCount,
    int? commentsCount,
    int? acksCount,
    bool? myAck,
    bool? myBookmarked,
  }) {
    return FeedPostData(
      id: id,
      unitId: unitId,
      unitName: unitName,
      audienceScope: audienceScope,
      postKind: postKind,
      isOfficial: isOfficial,
      body: body ?? this.body,
      tags: tags ?? this.tags,
      isPinned: isPinned ?? this.isPinned,
      publicShareable: publicShareable,
      editedAt: editedAt ?? this.editedAt,
      createdAt: createdAt,
      mine: mine,
      author: author,
      reactions: reactions ?? this.reactions,
      myReactions: myReactions ?? this.myReactions,
      reactionsCount: reactionsCount ?? this.reactionsCount,
      commentsCount: commentsCount ?? this.commentsCount,
      acksCount: acksCount ?? this.acksCount,
      myAck: myAck ?? this.myAck,
      myBookmarked: myBookmarked ?? this.myBookmarked,
      viewsCount: viewsCount,
      attachmentIds: attachmentIds,
      quotedPost: quotedPost,
      promotedDecisionId: promotedDecisionId,
      promotedWorkId: promotedWorkId,
      canManage: canManage,
      canModerate: canModerate,
      canEdit: canEdit,
    );
  }
}

class FeedComment {
  final String id;
  final String postId;
  final String? parentCommentId;
  final String body;
  final bool mine;
  final bool canDelete;
  final FeedAuthor author;
  final String createdAt;

  const FeedComment({
    required this.id,
    required this.postId,
    this.parentCommentId,
    required this.body,
    required this.mine,
    required this.canDelete,
    required this.author,
    required this.createdAt,
  });

  factory FeedComment.fromJson(Map<String, dynamic> json) {
    return FeedComment(
      id: json['id']?.toString() ?? '',
      postId: json['postId']?.toString() ?? '',
      parentCommentId: json['parentCommentId']?.toString(),
      body: json['body']?.toString() ?? '',
      mine: json['mine'] == true,
      canDelete: json['canDelete'] == true,
      author: FeedAuthor.fromJson(
        Map<String, dynamic>.from((json['author'] as Map?) ?? const {}),
      ),
      createdAt: json['createdAt']?.toString() ?? '',
    );
  }
}

class FeedUnitOption {
  final String id;
  final String name;
  final bool canPostUnit;
  final bool canPostDescendants;
  final bool canModerate;

  const FeedUnitOption({
    required this.id,
    required this.name,
    required this.canPostUnit,
    required this.canPostDescendants,
    required this.canModerate,
  });

  factory FeedUnitOption.fromJson(Map<String, dynamic> json) {
    return FeedUnitOption(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      canPostUnit: json['canPostUnit'] == true,
      canPostDescendants: json['canPostDescendants'] == true,
      canModerate: json['canModerate'] == true,
    );
  }
}

class FeedItem {
  final String id;
  final String kind; // 'post' | 'poll' | 'task' | 'event'
  final String unitId;
  final String unitName;
  final String createdAt;
  final bool isPinned;
  final bool isOfficial;
  final List<String> tags;
  final double score;
  final Map<String, dynamic> rawPayload;
  final FeedPostData? postData;

  const FeedItem({
    required this.id,
    required this.kind,
    required this.unitId,
    required this.unitName,
    required this.createdAt,
    required this.isPinned,
    required this.isOfficial,
    required this.tags,
    required this.score,
    required this.rawPayload,
    this.postData,
  });

  factory FeedItem.fromJson(Map<String, dynamic> json) {
    final kind = json['kind']?.toString() ?? 'post';
    final payload = Map<String, dynamic>.from(
      (json['payload'] as Map?) ?? const {},
    );
    return FeedItem(
      id: json['id']?.toString() ?? '',
      kind: kind,
      unitId: json['unitId']?.toString() ?? '',
      unitName: json['unitName']?.toString() ?? '',
      createdAt: json['createdAt']?.toString() ?? '',
      isPinned: json['isPinned'] == true,
      isOfficial: json['isOfficial'] == true,
      tags: (json['tags'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      score: (json['score'] as num?)?.toDouble() ?? 0.0,
      rawPayload: payload,
      postData: kind == 'post' ? FeedPostData.fromJson(payload) : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'unitId': unitId,
        'unitName': unitName,
        'createdAt': createdAt,
        'isPinned': isPinned,
        'isOfficial': isOfficial,
        'tags': tags,
        'score': score,
        'payload': postData != null ? postData!.toJson() : rawPayload,
      };

  FeedItem copyWithPost(FeedPostData updated) {
    return FeedItem(
      id: id,
      kind: kind,
      unitId: unitId,
      unitName: unitName,
      createdAt: createdAt,
      isPinned: updated.isPinned,
      isOfficial: updated.isOfficial,
      tags: updated.tags,
      score: score,
      rawPayload: updated.toJson(),
      postData: updated,
    );
  }
}

class FeedPageResult {
  final List<FeedItem> items;
  final int page;
  final int total;
  final bool hasMore;
  final String? caughtUpAfterId;

  const FeedPageResult({
    required this.items,
    required this.page,
    required this.total,
    required this.hasMore,
    this.caughtUpAfterId,
  });

  factory FeedPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = (json['items'] as List?) ?? const [];
    return FeedPageResult(
      items: rawItems
          .whereType<Map>()
          .map((e) => FeedItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: false),
      page: (json['page'] as num?)?.toInt() ?? 1,
      total: (json['total'] as num?)?.toInt() ?? 0,
      hasMore: json['hasMore'] == true,
      caughtUpAfterId: json['caughtUpAfterId']?.toString(),
    );
  }
}
