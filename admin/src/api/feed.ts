import client from "./client";

export interface FeedAuthorSummary {
  memberId: string;
  memberCode: string;
  optIn: boolean;
  roleKind: "coordinator" | "member" | string;
  label: string;
}

export interface FeedQuotedPostSummary {
  id: string;
  unitId: string;
  unitName: string;
  audienceScope: "unit_only" | "unit_and_descendants";
  postKind: string;
  body: string;
  tags: string[];
  createdAt: string;
  author: FeedAuthorSummary;
}

export interface FeedAttachmentMeta {
  id: string;
  mediaType: string;
  width?: number | null;
  height?: number | null;
  durationMs?: number | null;
}

export interface FeedPost {
  id: string;
  unitId: string;
  unitName: string;
  audienceScope: "unit_only" | "unit_and_descendants";
  postKind: "member" | "official" | "quote";
  isOfficial: boolean;
  body: string;
  tags: string[];
  isPinned: boolean;
  publicShareable: boolean;
  editedAt: string | null;
  removed: boolean;
  createdAt: string;
  mine: boolean;
  author: FeedAuthorSummary;
  reactions: Record<string, number>;
  myReactions: string[];
  reactionsCount: number;
  commentsCount: number;
  acksCount: number;
  myAck: boolean;
  myBookmarked: boolean;
  viewsCount: number;
  attachmentIds: string[];
  attachments?: FeedAttachmentMeta[];
  quotedPost: FeedQuotedPostSummary | null;
  promotedDecisionId: string | null;
  promotedWorkId: string | null;
  canManage: boolean;
  canModerate: boolean;
  canEdit: boolean;
}

export interface FeedCard {
  id: string;
  kind: "post" | "poll" | "task" | "event";
  unitId: string;
  unitName: string;
  createdAt: string;
  isPinned: boolean;
  isOfficial: boolean;
  tags: string[];
  score: number;
  payload: Record<string, unknown>;
}

export interface FeedUnitOption {
  id: string;
  name: string;
  canPostUnit: boolean;
  canPostDescendants: boolean;
  canModerate: boolean;
}

export interface FeedComment {
  id: string;
  postId: string;
  parentCommentId: string | null;
  body: string;
  mine: boolean;
  canDelete: boolean;
  author: FeedAuthorSummary;
  createdAt: string;
}

export interface FeedReport {
  id: string;
  postId: string;
  commentId: string | null;
  unitId: string;
  category: "spam" | "abuse" | "privacy" | "other";
  excerpt: string;
  createdAt: string;
}

export interface UnifiedFeedResponse {
  items: FeedCard[];
  page: number;
  limit: number;
  total: number;
  hasMore: boolean;
  caughtUpAfterId: string | null;
  mode: "for_you" | "latest";
  scope: "all" | "my_unit" | "official" | "action" | "saved";
}

export const feedApi = {
  units: async (
    organizationId: string,
  ): Promise<{ items: FeedUnitOption[]; restricted: boolean }> =>
    (
      await client.get("/admin/feed/units", {
        params: { organizationId },
      })
    ).data,

  list: async (params: {
    organizationId: string;
    mode?: "for_you" | "latest";
    scope?: "all" | "my_unit" | "official" | "action" | "saved";
    tag?: string;
    unitId?: string;
    page?: number;
    limit?: number;
  }): Promise<UnifiedFeedResponse> =>
    (await client.get("/admin/feed", { params })).data,

  createPost: async (input: {
    organizationId: string;
    key: string;
    unitId: string;
    audienceScope: "unit_only" | "unit_and_descendants";
    postKind: "member" | "official" | "quote";
    body: string;
    tags?: string[];
    attachmentId?: string;
    publicShareable?: boolean;
  }): Promise<FeedPost> =>
    (await client.post("/admin/feed/posts", input)).data,

  deletePost: async (input: {
    organizationId: string;
    id: string;
    key: string;
  }): Promise<{ id: string; removed: boolean }> =>
    (
      await client.delete(`/admin/feed/posts/${input.id}`, {
        params: { organizationId: input.organizationId, key: input.key },
      })
    ).data,

  pinPost: async (input: {
    organizationId: string;
    id: string;
    key: string;
    pinned: boolean;
  }): Promise<FeedPost> =>
    (
      await client.post(`/admin/feed/posts/${input.id}/pin`, {
        organizationId: input.organizationId,
        key: input.key,
        pinned: input.pinned,
      })
    ).data,

  promotePost: async (input: {
    organizationId: string;
    id: string;
    key: string;
    decisionId?: string;
    workId?: string;
  }): Promise<FeedPost> =>
    (
      await client.post(`/admin/feed/posts/${input.id}/promote`, {
        organizationId: input.organizationId,
        key: input.key,
        ...(input.decisionId ? { decisionId: input.decisionId } : {}),
        ...(input.workId ? { workId: input.workId } : {}),
      })
    ).data,

  uploadAttachment: async (
    organizationId: string,
    key: string,
    file: File,
  ): Promise<{ id: string; mediaType: string; width?: number | null; height?: number | null }> =>
    (
      await client.post("/admin/feed/attachments", file, {
        params: { organizationId, key },
        headers: { "Content-Type": file.type || "image/png" },
        timeout: 60_000,
      })
    ).data,

  downloadAttachmentBlob: async (
    organizationId: string,
    attachmentId: string,
  ): Promise<Blob> =>
    (
      await client.get(`/admin/feed/attachments/${attachmentId}`, {
        params: { organizationId },
        responseType: "blob",
        timeout: 60_000,
      })
    ).data,

  comments: async (
    organizationId: string,
    postId: string,
    page = 1,
  ): Promise<{ items: FeedComment[]; total: number; page: number }> =>
    (
      await client.get(`/admin/feed/posts/${postId}/comments`, {
        params: { organizationId, page },
      })
    ).data,

  reports: async (
    organizationId: string,
    page = 1,
  ): Promise<{ items: FeedReport[]; total: number; page: number }> =>
    (
      await client.get("/admin/feed/reports", {
        params: { organizationId, page },
      })
    ).data,

  resolveReport: async (input: {
    organizationId: string;
    reportId: string;
    key: string;
    outcome: "keep" | "remove";
  }): Promise<{ reportId: string; outcome: "keep" | "remove" }> =>
    (
      await client.post(`/admin/feed/reports/${input.reportId}/resolve`, {
        organizationId: input.organizationId,
        key: input.key,
        outcome: input.outcome,
      })
    ).data,
};
