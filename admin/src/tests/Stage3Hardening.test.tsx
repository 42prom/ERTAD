import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { createMemoryRouter, MemoryRouter, RouterProvider } from "react-router-dom";
import { stepUpWithOptionalTotp } from "../components/stepUp";
import Tasks from "../pages/Tasks";
import Channels from "../pages/Channels";
import Layout from "../components/Layout";
import { authApi } from "../api/client";
import { workApi, type WorkDetail } from "../api/work";
import { channelsApi, type Channel, type ChannelThread } from "../api/channels";
import { workspaceApi } from "../api/workspace";
import { demoApi } from "../api/demo";

vi.mock("../components/ConsolePreferences", () => ({ default: () => null }));
vi.mock("../components/TaskRecognition", () => ({ default: () => null }));
vi.mock("../components/TaskEvidence", () => ({ default: () => null }));
vi.mock("../components/TaskMaterials", () => ({ default: () => null }));
vi.mock("../components/TaskConversation", () => ({ default: () => null }));
vi.mock("../components/WorkNeeds", () => ({ default: () => null }));
vi.mock("../components/WorkFunding", () => ({ default: () => null }));
vi.mock("../components/WorkOversight", () => ({
  default: () => null,
  WorkOverviewStats: () => null,
}));
vi.mock("../components/useConsolePreferences", () => ({
  useConsolePreferences: () => ({
    language: "en",
    theme: "light",
    setLanguage: vi.fn(),
    setTheme: vi.fn(),
  }),
}));
vi.mock("../api/client", async () => {
  const actual = await vi.importActual<typeof import("../api/client")>("../api/client");
  return {
    ...actual,
    authApi: {
      ...actual.authApi,
      stepUp: vi.fn().mockResolvedValue({ ok: true, stepUpExpiresAt: "2099-01-01T00:05:00Z" }),
    },
  };
});
vi.mock("../api/work", () => ({
  workApi: {
    contexts: vi.fn(),
    units: vi.fn(),
    list: vi.fn(),
    detail: vi.fn(),
    write: vi.fn(),
    ack: vi.fn(),
    overview: vi.fn().mockResolvedValue(null),
  },
}));
vi.mock("../api/channels", () => ({
  channelsApi: {
    contexts: vi.fn(),
    units: vi.fn(),
    list: vi.fn(),
    thread: vi.fn(),
    reports: vi.fn(),
    restrictions: vi.fn(),
    restriction: vi.fn(),
    work: vi.fn().mockResolvedValue({ id: null, canCreate: false }),
    write: vi.fn(),
    uploadAttachment: vi.fn(),
  },
}));
vi.mock("../api/workspace", () => ({
  workspaceApi: {
    bootstrap: vi.fn(),
  },
}));
vi.mock("../api/demo", () => ({
  demoApi: {
    scenario: vi.fn().mockRejectedValue(new Error("Not demo")),
    stepUp: vi.fn().mockResolvedValue({}),
  },
}));

const sampleTask: WorkDetail = {
  id: "task-parent-1",
  unitId: "region",
  unitName: "Region",
  parentId: null,
  title: "Parent task",
  description: "Top-level mobilization task",
  roleLabel: "Organizer",
  priority: "normal",
  capacity: 2,
  used: 0,
  verified: 0,
  deadline: "2099-01-01T00:00:00Z",
  status: "open",
  version: 3,
  actorId: "member",
  unread: 0,
  canManage: true,
  canVerify: true,
  canParticipate: true,
  assignments: [],
  events: [],
  children: [],
};

const sampleChannel: Channel = {
  id: "ch-1",
  unitId: "unit",
  title: "Scoped channel",
  archived: false,
  version: 2,
  lastSeq: 8,
  readSeq: 1,
  muted: false,
  unread: 1,
  reports: 0,
  canPost: true,
  canManage: false,
  canModerate: false,
};

const sampleThread: ChannelThread = {
  channel: sampleChannel,
  hasOlder: false,
  items: [
    {
      id: "msg-1",
      seq: 8,
      body: "Hello channel",
      removed: false,
      mine: false,
      authorTag: 3,
      replySeq: null,
      createdAt: "2026-10-20T12:00:00Z",
    },
  ],
};

beforeEach(() => {
  vi.clearAllMocks();
  vi.mocked(demoApi.scenario).mockRejectedValue(new Error("Not demo"));
  vi.mocked(workApi.contexts).mockResolvedValue([{ id: "org", name: "Org" }]);
  vi.mocked(workApi.units).mockResolvedValue([
    { id: "region", name: "Region", parentId: null, canCreate: true },
    { id: "district", name: "District", parentId: "region", canCreate: true },
  ]);
  vi.mocked(workApi.list).mockResolvedValue({
    items: [sampleTask],
    total: 1,
    page: 1,
    pageSize: 25,
  });
  vi.mocked(workApi.detail).mockResolvedValue(sampleTask);
  vi.mocked(channelsApi.contexts).mockResolvedValue([{ id: "org", name: "ERTAD" }]);
  vi.mocked(channelsApi.units).mockResolvedValue({ items: [], page: 1 });
  vi.mocked(channelsApi.list).mockResolvedValue({
    items: [sampleChannel],
    total: 1,
    page: 1,
  });
  vi.mocked(channelsApi.thread).mockResolvedValue(sampleThread);
  vi.mocked(channelsApi.restrictions).mockResolvedValue({
    items: [],
    total: 0,
    page: 1,
  });
  vi.mocked(channelsApi.reports).mockResolvedValue({
    items: [],
    total: 0,
    page: 1,
  });
});

describe("Stage 3 Web Admin Hardening", () => {
  it("stepUpWithOptionalTotp omits blank TOTP and forwards trimmed TOTP", async () => {
    await stepUpWithOptionalTotp("secret-pw", "   ");
    expect(vi.mocked(authApi.stepUp)).toHaveBeenCalledWith("secret-pw");

    vi.mocked(authApi.stepUp).mockClear();
    await stepUpWithOptionalTotp("secret-pw", " 654321 ");
    expect(vi.mocked(authApi.stepUp)).toHaveBeenCalledWith("secret-pw", "654321");
  });

  it("Tasks keeps selected parent task intact when delegating", async () => {
    vi.mocked(workApi.write).mockResolvedValue({ id: "child-1", version: 1 });
    render(
      <MemoryRouter>
        <Tasks />
      </MemoryRouter>,
    );

    fireEvent.click(await screen.findByRole("button", { name: "Parent task", exact: true }));
    fireEvent.click(await screen.findByRole("button", { name: /Delegate/i }));

    fireEvent.change(screen.getByLabelText("Responsible unit"), {
      target: { value: "district" },
    });
    fireEvent.change(screen.getByLabelText("Title", { exact: true }), {
      target: { value: "Child subtask" },
    });
    fireEvent.change(screen.getByLabelText("Description and expected outcome"), {
      target: { value: "Child scope details" },
    });
    fireEvent.change(screen.getByLabelText(/Deadline/i), {
      target: { value: "2099-02-01T12:00" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Save task" }));

    await waitFor(() => {
      expect(vi.mocked(workApi.write)).toHaveBeenCalledWith(
        expect.objectContaining({
          operation: "delegate",
          id: "task-parent-1",
          title: "Child subtask",
        }),
      );
    });
  });

  it("Channels supports WebP/MP4 accept, hides reactions when read-only, and keeps thread on 4xx write failure", async () => {
    vi.mocked(channelsApi.thread).mockResolvedValueOnce({
      ...sampleThread,
      channel: { ...sampleChannel, canPost: false },
    });
    const { unmount } = render(
      <MemoryRouter initialEntries={["/channels"]}>
        <Channels />
      </MemoryRouter>,
    );

    fireEvent.click(await screen.findByRole("button", { name: /Scoped channel/ }));
    await screen.findByText("Hello channel");
    expect(screen.queryByRole("button", { name: /Add reaction/i })).toBeNull();
    unmount();

    vi.mocked(channelsApi.thread).mockResolvedValue(sampleThread);
    vi.mocked(channelsApi.write).mockRejectedValueOnce({
      response: { status: 400 },
    });
    const { container } = render(
      <MemoryRouter initialEntries={["/channels"]}>
        <Channels />
      </MemoryRouter>,
    );
    fireEvent.click(await screen.findByRole("button", { name: /Scoped channel/ }));
    const msgInput = await screen.findByLabelText("Message");
    const fileInput = container.querySelector('input[type="file"]') as HTMLInputElement;
    expect(fileInput.accept).toContain(".webp");
    expect(fileInput.accept).toContain(".mp4");

    fireEvent.change(msgInput, { target: { value: "Test post" } });
    fireEvent.click(screen.getByRole("button", { name: /^Send/i }));
    await waitFor(() => expect(vi.mocked(channelsApi.write)).toHaveBeenCalled());
    // Thread remains mounted on recoverable 4xx validation error
    expect(screen.getByLabelText("Message")).toBeInTheDocument();
  });

  it("Layout preserves access on transient 503 bootstrap failure while still revoking on 403", async () => {
    vi.mocked(workspaceApi.bootstrap).mockResolvedValueOnce({
      platformAccess: {
        technicalAccount: true,
        permissions: ["platform.read", "platform.network.read"],
        validUntil: null,
      },
      reviews: [],
      reviewCount: null,
      units: [],
      decisions: [],
      work: [],
      collective: [],
      points: [],
      channels: [],
      members: [],
      positions: [],
      invitations: [],
      inbox: { contexts: [], unread: 0, actionRequired: 0 },
      summary: {
        openWork: 0,
        offeredWork: 0,
        overdueWork: 0,
        upcomingEvents48h: 0,
        openDecisions: 0,
        pendingReviews: 0,
        pendingCollective: 0,
        schedule: [],
        urgent: [],
      },
    });
    const router = createMemoryRouter(
      [
        {
          element: <Layout />,
          children: [{ path: "/platform/:section?", element: <p>Technical content</p> }],
        },
      ],
      { initialEntries: ["/platform/network"] },
    );
    render(<RouterProvider router={router} />);
    await screen.findByText("Technical content");

    vi.mocked(workspaceApi.bootstrap).mockRejectedValueOnce({
      response: { status: 503 },
    });
    fireEvent(window, new Event("focus"));
    await waitFor(() => expect(vi.mocked(workspaceApi.bootstrap)).toHaveBeenCalledTimes(2));
    expect(screen.getByText("Technical content")).toBeInTheDocument();

    vi.mocked(workspaceApi.bootstrap).mockRejectedValueOnce({
      response: { status: 403 },
    });
    fireEvent(window, new Event("focus"));
    await screen.findByText("Could not check access. Refresh the page.");
  });
});
