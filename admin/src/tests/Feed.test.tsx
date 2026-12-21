import { beforeEach, describe, expect, it, vi } from "vitest";
import { MemoryRouter } from "react-router-dom";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import Feed from "../pages/Feed";
import { workspaceApi } from "../api/workspace";
import { feedApi, type FeedPost, type FeedReport } from "../api/feed";

vi.mock("../components/useConsolePreferences", () => ({
  useConsolePreferences: () => ({ language: "en" }),
}));

vi.mock("../api/workspace", () => ({
  workspaceApi: {
    bootstrap: vi.fn(),
  },
}));

vi.mock("../api/feed", () => ({
  feedApi: {
    units: vi.fn(),
    list: vi.fn(),
    createPost: vi.fn(),
    pinPost: vi.fn(),
    deletePost: vi.fn(),
    promotePost: vi.fn(),
    uploadAttachment: vi.fn(),
    comments: vi.fn(),
    reports: vi.fn(),
    resolveReport: vi.fn(),
  },
}));

const SAMPLE_POST: FeedPost = {
  id: "post-1",
  unitId: "unit-1",
  unitName: "Saburtalo HQ",
  audienceScope: "unit_and_descendants",
  postKind: "official",
  isOfficial: true,
  body: "Official mobilization announcement",
  tags: ["civic"],
  isPinned: false,
  publicShareable: true,
  editedAt: null,
  removed: false,
  createdAt: "2026-12-15T06:00:00.000Z",
  mine: true,
  author: {
    memberId: "mem-1",
    memberCode: "MEM-001",
    optIn: false,
    roleKind: "coordinator",
    label: "Coordinator",
  },
  reactions: { endorse: 3 },
  myReactions: [],
  reactionsCount: 3,
  commentsCount: 1,
  acksCount: 2,
  myAck: false,
  myBookmarked: false,
  viewsCount: 14,
  attachmentIds: [],
  quotedPost: null,
  promotedDecisionId: null,
  promotedWorkId: null,
  canManage: true,
  canModerate: true,
  canEdit: true,
};

const SAMPLE_REPORT: FeedReport = {
  id: "rep-1",
  postId: "post-2",
  commentId: null,
  unitId: "unit-1",
  category: "spam",
  excerpt: "Off-topic promotional text",
  createdAt: "2026-12-15T07:00:00.000Z",
};

describe("Feed admin page", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.mocked(workspaceApi.bootstrap).mockResolvedValue({
      channels: [{ id: "org-1", name: "ERTAD Demo" }],
      units: [{ id: "unit-1", name: "Saburtalo HQ" }],
    } as never);
    vi.mocked(feedApi.units).mockResolvedValue({
      items: [
        {
          id: "unit-1",
          name: "Saburtalo HQ",
          canPostUnit: true,
          canPostDescendants: true,
          canModerate: true,
        },
      ],
      restricted: false,
    });
    vi.mocked(feedApi.list).mockResolvedValue({
      items: [
        {
          id: "post-1",
          kind: "post",
          unitId: "unit-1",
          unitName: "Saburtalo HQ",
          createdAt: SAMPLE_POST.createdAt,
          isPinned: false,
          isOfficial: true,
          tags: ["civic"],
          score: 10,
          payload: SAMPLE_POST as unknown as Record<string, unknown>,
        },
      ],
      page: 1,
      limit: 25,
      total: 1,
      hasMore: false,
      caughtUpAfterId: null,
      mode: "latest",
      scope: "all",
    });
    vi.mocked(feedApi.reports).mockResolvedValue({
      items: [SAMPLE_REPORT],
      total: 1,
      page: 1,
    });
    vi.mocked(feedApi.createPost).mockResolvedValue({
      ...SAMPLE_POST,
      id: "post-new",
      body: "New coordination update",
    });
    vi.mocked(feedApi.pinPost).mockResolvedValue({
      ...SAMPLE_POST,
      isPinned: true,
    });
    vi.mocked(feedApi.resolveReport).mockResolvedValue({
      reportId: "rep-1",
      outcome: "remove",
    });
  });

  it("renders Civic Feed, publishes a post, and toggles pin", async () => {
    render(
      <MemoryRouter>
        <Feed />
      </MemoryRouter>,
    );

    expect(
      await screen.findByText("Civic Feed & Moderation"),
    ).toBeInTheDocument();
    expect(
      await screen.findByText("Official mobilization announcement"),
    ).toBeInTheDocument();

    fireEvent.change(screen.getByLabelText("Post text"), {
      target: { value: "New coordination update" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Publish to Feed" }));

    await waitFor(() => {
      expect(feedApi.createPost).toHaveBeenCalledWith(
        expect.objectContaining({
          organizationId: "org-1",
          unitId: "unit-1",
          audienceScope: "unit_and_descendants",
          postKind: "official",
          body: "New coordination update",
        }),
      );
    });

    fireEvent.click(screen.getByRole("button", { name: "Pin" }));
    await waitFor(() => {
      expect(feedApi.pinPost).toHaveBeenCalledWith(
        expect.objectContaining({
          organizationId: "org-1",
          id: "post-1",
          pinned: true,
        }),
      );
    });
  });

  it("switches to Reports queue and removes reported content", async () => {
    render(
      <MemoryRouter>
        <Feed />
      </MemoryRouter>,
    );

    const reportsTab = await screen.findByRole("button", {
      name: /Reports \(1\)/i,
    });
    fireEvent.click(reportsTab);

    expect(
      await screen.findByText("Off-topic promotional text"),
    ).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: "Remove" }));
    fireEvent.click(screen.getByRole("button", { name: "Confirm remove" }));
    await waitFor(() => {
      expect(feedApi.resolveReport).toHaveBeenCalledWith(
        expect.objectContaining({
          organizationId: "org-1",
          reportId: "rep-1",
          outcome: "remove",
        }),
      );
    });
  });

  it("hides Post Composer and Reports tab for read-only viewers without post or moderate capabilities", async () => {
    vi.mocked(feedApi.units).mockResolvedValue({
      items: [
        {
          id: "unit-1",
          name: "Saburtalo HQ",
          canPostUnit: false,
          canPostDescendants: false,
          canModerate: false,
        },
      ],
      restricted: false,
    });
    vi.mocked(feedApi.reports).mockRejectedValue({ response: { status: 403 } });

    render(
      <MemoryRouter>
        <Feed />
      </MemoryRouter>,
    );

    expect(
      await screen.findByText("Official mobilization announcement"),
    ).toBeInTheDocument();
    expect(screen.queryByText("Publish Feed Post")).toBeNull();
    expect(screen.queryByRole("button", { name: /Reports/i })).toBeNull();
  });
});
