import { beforeEach, expect, it, vi } from "vitest";
import {
  act,
  fireEvent,
  render,
  screen,
  waitFor,
} from "@testing-library/react";
import { MemoryRouter, useLocation } from "react-router-dom";
import Members from "../pages/Members";
import {
  membersApi,
  type DirectoryMember,
  type MemberDetail,
} from "../api/members";
vi.mock("../components/useConsolePreferences", () => ({
  useConsolePreferences: () => ({ language: "en" }),
}));
vi.mock("../api/members", () => ({
  membersApi: {
    contexts: vi.fn(),
    units: vi.fn(),
    list: vi.fn(),
    exportSegment: vi.fn(),
    detail: vi.fn(),
    listSegments: vi.fn(),
    saveSegment: vi.fn(),
    deleteSegment: vi.fn(),
  },
}));
const row: DirectoryMember = {
  id: "33333333-1234-4321-8123-012345678901",
  displayName: "Synthetic regional member",
  points: "17",
  memberships: [
    {
      id: "membership",
      unitId: "region",
      unitName: "Region A",
      positionId: "position",
      positionName: "Coordinator",
      status: "active",
      validFrom: "2026-01-01T00:00:00Z",
      validUntil: null,
    },
  ],
};
const detail: MemberDetail = {
  ...row,
  canPropose: true,
  pointsScopes: [{ id: "region", name: "Region A" }],
  work: {
    items: [
      {
        id: "task",
        title: "Synthetic task",
        status: "verified",
        progress: 100,
      },
    ],
    page: 1,
    pageSize: 25,
    total: 1,
    verified: 1,
  },
};
function Location() {
  const l = useLocation();
  return (
    <output data-testid="location">
      {JSON.stringify({ path: l.pathname, state: l.state })}
    </output>
  );
}
function mount() {
  return render(
    <MemoryRouter>
      <Members />
      <Location />
    </MemoryRouter>,
  );
}
beforeEach(() => {
  vi.resetAllMocks();
  window.localStorage.clear();
  vi.mocked(membersApi.contexts).mockResolvedValue([
    { id: "org", name: "ERTAD" },
  ]);
  vi.mocked(membersApi.units).mockResolvedValue({
    items: [{ id: "region", name: "Region A" }],
    total: 1,
    page: 1,
    pageSize: 25,
  });
  vi.mocked(membersApi.list).mockResolvedValue({
    items: [row],
    total: 1,
    page: 1,
    pageSize: 25,
  });
  vi.mocked(membersApi.detail).mockResolvedValue(detail);
  vi.mocked(membersApi.listSegments).mockResolvedValue({ items: [] });
  vi.mocked(membersApi.exportSegment).mockResolvedValue({
    items: [row],
    total: 1,
    truncated: false,
  });
});
it("loads the scoped directory and debounces name/role filters without putting protected terms in URLs", async () => {
  mount();
  await screen.findByRole("button", { name: row.displayName! });
  fireEvent.change(screen.getByLabelText("Name or full member code"), {
    target: { value: "Synthetic" },
  });
  fireEvent.change(screen.getByLabelText("Search role"), {
    target: { value: "Coordinator" },
  });
  await waitFor(() =>
    expect(membersApi.list).toHaveBeenLastCalledWith(
      expect.objectContaining({
        organizationId: "org",
        search: "Synthetic",
        role: "Coordinator",
        page: 1,
      }),
    ),
  );
  expect(screen.getByTestId("location")).not.toHaveTextContent("Synthetic");
  fireEvent.change(screen.getByLabelText("Unit and descendants"), {
    target: { value: "region" },
  });
  await waitFor(() =>
    expect(membersApi.list).toHaveBeenLastCalledWith(
      expect.objectContaining({ unitId: "region" }),
    ),
  );
});
it("shows restricted points rather than a false zero and uses only server-authorized profile actions", async () => {
  vi.mocked(membersApi.detail).mockResolvedValue({
    ...detail,
    points: null,
    pointsScopes: [],
    canPropose: false,
  });
  mount();
  fireEvent.click(
    await screen.findByRole("button", { name: row.displayName! }),
  );
  const heading = await screen.findByRole("heading", {
    name: row.displayName!,
  });
  await waitFor(() => expect(heading).toHaveFocus());
  expect(screen.getByText(/Points in visible scope: Restricted/)).toBeVisible();
  expect(screen.queryByRole("button", { name: "Propose position" })).toBeNull();
  expect(
    screen.queryByRole("button", { name: /Points and recognition/ }),
  ).toBeNull();
});
it("opens the existing contribution workflow with transient member and unit state", async () => {
  mount();
  fireEvent.click(
    await screen.findByRole("button", { name: row.displayName! }),
  );
  fireEvent.click(
    await screen.findByRole("button", {
      name: "Points and recognition · Region A",
    }),
  );
  expect(JSON.parse(screen.getByTestId("location").textContent!)).toEqual({
    path: "/contribution",
    state: {
      memberDirectory: {
        organizationId: "org",
        memberId: row.id,
        unitId: "region",
      },
    },
  });
});
it("clears loaded member details when scope is denied on refresh", async () => {
  mount();
  fireEvent.click(
    await screen.findByRole("button", { name: row.displayName! }),
  );
  await screen.findByRole("heading", { name: row.displayName! });
  vi.mocked(membersApi.detail).mockRejectedValue({ response: { status: 403 } });
  fireEvent.click(screen.getByRole("button", { name: "Refresh", exact: true }));
  await screen.findByRole("alert");
  expect(screen.queryByRole("heading", { name: row.displayName! })).toBeNull();
  expect(screen.queryByRole("button", { name: "Synthetic task" })).toBeNull();
});
it("discards a late detail response after returning to the list", async () => {
  let resolve!: (value: MemberDetail) => void;
  vi.mocked(membersApi.detail).mockReturnValue(
    new Promise((r) => {
      resolve = r;
    }),
  );
  mount();
  fireEvent.click(
    await screen.findByRole("button", { name: row.displayName! }),
  );
  fireEvent.click(await screen.findByRole("button", { name: "Back to list" }));
  await act(async () => resolve(detail));
  expect(screen.queryByRole("heading", { name: row.displayName! })).toBeNull();
});
it("keeps a promptly opened card visible when unchanged filter debounce settles", async () => {
  mount();
  fireEvent.click(await screen.findByRole("button", { name: row.displayName! }));
  await screen.findByRole("heading", { name: row.displayName! });
  await act(async () => { await new Promise((resolve) => setTimeout(resolve, 400)); });
  expect(screen.getByRole("heading", { name: row.displayName! })).toBeVisible();
});
it("renders unmasked Member 360 personal data, document claims, trusted devices, and unified View logs tab with filters", async () => {
  vi.mocked(membersApi.detail).mockResolvedValue({
    ...detail,
    verification: {
      assuranceLevel: "biometric_verified",
      citizenshipCountry: "GE",
      sodCscaVerified: true,
      livenessScore: 0.98,
      faceMatchScore: 0.92,
      verifiedAt: "2026-11-24T11:00:00Z",
      portraitDataUrl: "data:image/jpeg;base64,/9j/4AAQSkZJRg==",
      documentCount: 1,
      activeDeviceCount: 1,
      linkedGoogleCount: 1,
      documents: [
        {
          id: "doc-1",
          documentKind: "eid_card",
          issuingCountry: "GE",
          sodCscaVerified: true,
          livenessScore: 0.98,
          faceMatchScore: 0.92,
          portraitDataUrl: "data:image/jpeg;base64,/9j/4AAQSkZJRg==",
          documentNumber: "SYN123456",
          personalNumber: "00000000001",
          legalName: "Synthetic Citizen",
          dateOfBirth: "1990-01-01",
          createdAt: "2026-11-24T11:00:00Z",
        },
      ],
    },
    profile360: {
      anonCode: "#K4M9P2",
      hasWebAccount: true,
      webEmail: "member@example.test",
      hasPhone: true,
      phoneNumber: "+995599000001",
      phoneHint: "+995 5** ** ** 01",
      phoneUpdatedAt: "2026-11-24T10:00:00Z",
      linkedGoogleAccounts: [
        {
          id: "g-1",
          emailHint: "m***@gmail.com",
          isPrimary: true,
          linkedAt: "2026-11-24T10:00:00Z",
        },
      ],
      devices: [
        {
          id: "d-1",
          platform: "android",
          appId: "ge.ertad.mobile",
          verdict: "strong",
          status: "active",
          lastAttestedAt: "2026-11-24T12:00:00Z",
          createdAt: "2026-11-24T10:00:00Z",
        },
      ],
      activityLog: [
        {
          id: "ver:1",
          category: "verification",
          action: "eid_verification",
          status: "passed",
          summary: "face=92% · liveness=98%",
          occurredAt: "2026-11-24T11:00:00Z",
        },
        {
          id: "pts:1",
          category: "points",
          action: "award:manual",
          status: "+15",
          summary: "Field support",
          occurredAt: "2026-11-24T12:00:00Z",
        },
      ],
    },
  });
  mount();
  fireEvent.click(await screen.findByRole("button", { name: row.displayName! }));
  await screen.findByText("#K4M9P2");
  expect(screen.getByText("+995599000001")).toBeVisible();
  expect(screen.getByText("SYN123456")).toBeVisible();
  expect(screen.getByText("00000000001")).toBeVisible();
  expect(screen.getByText("member@example.test")).toBeVisible();
  fireEvent.click(screen.getByRole("button", { name: /View logs/i }));
  expect(screen.getByText("eid_verification")).toBeVisible();
  expect(screen.getByText("award:manual")).toBeVisible();
  fireEvent.click(screen.getByRole("button", { name: "Points" }));
  expect(screen.queryByText("eid_verification")).toBeNull();
  expect(screen.getByText("award:manual")).toBeVisible();
});
it("distinguishes denied access from an authorized empty result", async () => {
  vi.mocked(membersApi.contexts).mockResolvedValue([]);
  mount();
  await screen.findByText("You do not have permission to browse members.");
  expect(membersApi.list).not.toHaveBeenCalled();
  expect(screen.queryByText("No members match these filters.")).toBeNull();
});

it("filters and sorts 2-member small audiences without k>=10 hiding and updates live count", async () => {
  const secondMember: DirectoryMember = {
    id: "44444444-1234-4321-8123-012345678902",
    displayName: "Verified Top Member",
    points: "42",
    verificationStatus: {
      assuranceLevel: "biometric_verified",
      sodCscaVerified: true,
      citizenshipCountry: "GE",
      verifiedAt: "2026-12-01T00:00:00Z",
      hasWebAccount: true,
      documentCount: 1,
      activeDeviceCount: 1,
      linkedGoogleCount: 1,
    },
    memberships: row.memberships,
  };
  vi.mocked(membersApi.list).mockResolvedValue({
    items: [row, secondMember],
    total: 2,
    page: 1,
    pageSize: 25,
    verifiedTotal: 1,
    unverifiedTotal: 1,
  });
  mount();
  await screen.findByRole("button", { name: "Verified Top Member" });
  expect(screen.getByTestId("live-audience-count")).toHaveTextContent("2");

  // Sort by points descending
  fireEvent.change(screen.getByLabelText("Sort by"), { target: { value: "points" } });
  fireEvent.change(screen.getByLabelText("Sort order"), { target: { value: "desc" } });
  const rowsAfterSort = screen.getAllByRole("row");
  expect(rowsAfterSort[1]).toHaveTextContent("Verified Top Member");

  // Filter down to 1 member using Min points and SOD/CSCA (works cleanly below k=10)
  fireEvent.change(screen.getByLabelText("Min points"), { target: { value: "30" } });
  fireEvent.change(screen.getByLabelText("SOD/CSCA"), { target: { value: "yes" } });
  expect(screen.getByTestId("live-audience-count")).toHaveTextContent("1");
  expect(screen.queryByRole("button", { name: row.displayName! })).toBeNull();
  expect(screen.getByRole("button", { name: "Verified Top Member" })).toBeVisible();
});

it("saves, re-applies, deletes custom segments and triggers 1-click targeting actions", async () => {
  const verifiedRow: DirectoryMember = {
    ...row,
    points: "25",
    verificationStatus: {
      assuranceLevel: "biometric_verified",
      sodCscaVerified: true,
      citizenshipCountry: "GE",
      verifiedAt: "2026-12-01T00:00:00Z",
      hasWebAccount: true,
      documentCount: 1,
      activeDeviceCount: 1,
      linkedGoogleCount: 1,
    },
  };
  vi.mocked(membersApi.list).mockResolvedValue({
    items: [verifiedRow],
    total: 1,
    page: 1,
    pageSize: 25,
  });
  mount();
  await screen.findByRole("button", { name: row.displayName! });

  fireEvent.change(screen.getByLabelText("Min points"), { target: { value: "20" } });
  fireEvent.change(screen.getByLabelText("Segment name"), { target: { value: "VIP Testers" } });
  fireEvent.click(screen.getByRole("button", { name: "Save segment" }));
  expect(await screen.findByRole("button", { name: "VIP Testers" })).toBeVisible();

  fireEvent.click(screen.getByRole("button", { name: "Reset filters" }));
  expect((screen.getByLabelText("Min points") as HTMLInputElement).value).toBe("");

  fireEvent.click(screen.getByRole("button", { name: "VIP Testers" }));
  expect((screen.getByLabelText("Min points") as HTMLInputElement).value).toBe("20");

  // Trigger 1-Click Targeting to Decisions without leaking protected terms in URL
  fireEvent.click(screen.getByRole("button", { name: "Launch decision" }));
  const loc = screen.getByTestId("location").textContent ?? "";
  expect(loc).toContain('"path":"/decisions"');
  expect(loc).toContain('"count":1');
  expect(loc).toContain(row.id);

  // Delete saved segment
  fireEvent.click(screen.getByRole("button", { name: "Delete segment VIP Testers" }));
  expect(screen.queryByRole("button", { name: "VIP Testers" })).toBeNull();
});

it("supports AND/OR combinator filtering across phone, region, tasks, votes and joined dates", async () => {
  const memberA: DirectoryMember = {
    id: "55555555-1234-4321-8123-012345678901",
    displayName: "Tbilisi Phone Member",
    points: "10",
    verificationStatus: {
      assuranceLevel: "biometric_verified",
      sodCscaVerified: true,
      citizenshipCountry: "GE",
      verifiedAt: "2026-12-01T00:00:00Z",
      hasWebAccount: false,
      hasPhone: true,
      regionCode: "GE-TB",
      documentCount: 1,
      activeDeviceCount: 1,
      linkedGoogleCount: 1,
    },
    engagement: { verifiedTasksCount: 3, votesCount: 0 },
    memberships: [
      {
        ...row.memberships[0],
        validFrom: "2026-06-01T00:00:00Z",
      },
    ],
  };
  const memberB: DirectoryMember = {
    id: "55555555-1234-4321-8123-012345678902",
    displayName: "Kakheti Voter Member",
    points: "5",
    verificationStatus: {
      assuranceLevel: "unverified",
      sodCscaVerified: false,
      citizenshipCountry: "",
      verifiedAt: null,
      hasWebAccount: false,
      hasPhone: false,
      regionCode: "GE-KA",
      documentCount: 0,
      activeDeviceCount: 0,
      linkedGoogleCount: 1,
    },
    engagement: { verifiedTasksCount: 0, votesCount: 4 },
    memberships: [
      {
        ...row.memberships[0],
        validFrom: "2026-01-15T00:00:00Z",
      },
    ],
  };
  vi.mocked(membersApi.list).mockResolvedValue({
    items: [memberA, memberB],
    total: 2,
    page: 1,
    pageSize: 25,
  });
  mount();
  await screen.findByRole("button", { name: "Tbilisi Phone Member" });

  // AND mode: region=GE-TB AND minVotes=2 -> 0 match
  fireEvent.change(screen.getByLabelText("Region"), { target: { value: "GE-TB" } });
  fireEvent.change(screen.getByLabelText("Min votes"), { target: { value: "2" } });
  expect(screen.getByTestId("live-audience-count")).toHaveTextContent("0");

  // OR mode: region=GE-TB OR minVotes=2 -> both match
  fireEvent.change(screen.getByLabelText("Match logic"), { target: { value: "any" } });
  expect(screen.getByTestId("live-audience-count")).toHaveTextContent("2");
  expect(screen.getByRole("button", { name: "Tbilisi Phone Member" })).toBeVisible();
  expect(screen.getByRole("button", { name: "Kakheti Voter Member" })).toBeVisible();

  // Sort by Votes desc -> Kakheti Voter Member first
  fireEvent.change(screen.getByLabelText("Sort by"), { target: { value: "votes" } });
  fireEvent.change(screen.getByLabelText("Sort order"), { target: { value: "desc" } });
  expect(screen.getAllByRole("row")[1]).toHaveTextContent("Kakheti Voter Member");

  // Clear and test Phone + Joined after
  fireEvent.click(screen.getByRole("button", { name: "Reset filters" }));
  fireEvent.change(screen.getByLabelText("Phone"), { target: { value: "yes" } });
  fireEvent.change(screen.getByLabelText("Joined after"), {
    target: { value: "2026-05-01" },
  });
  expect(screen.getByTestId("live-audience-count")).toHaveTextContent("1");
  expect(screen.getByRole("button", { name: "Tbilisi Phone Member" })).toBeVisible();
  expect(screen.queryByRole("button", { name: "Kakheti Voter Member" })).toBeNull();
});

it("renders 100k+ server-segmented live estimator, server-saved segments, and 1-click /events targeting", async () => {
  vi.mocked(membersApi.listSegments).mockResolvedValue({
    items: [
      {
        id: "seg-srv-1",
        name: "Server VIP",
        definition: {
          search: "",
          role: "",
          status: "active",
          verification: "verified",
          unitId: "",
          unitName: "",
          facets: { regionCode: "GE-TB", matchMode: "all" },
        },
        createdAt: "2026-12-01T00:00:00Z",
        updatedAt: "2026-12-01T00:00:00Z",
      },
    ],
  });
  vi.mocked(membersApi.saveSegment).mockResolvedValue({
    id: "seg-srv-2",
    name: "Saved Campaign",
    definition: {
      search: "",
      role: "",
      status: "active",
      verification: "all",
      unitId: "",
      unitName: "",
      facets: {},
    },
    createdAt: "2026-12-02T00:00:00Z",
    updatedAt: "2026-12-02T00:00:00Z",
  });
  vi.mocked(membersApi.deleteSegment).mockResolvedValue({
    deleted: true,
    id: "seg-srv-2",
  });
  vi.mocked(membersApi.list).mockResolvedValue({
    items: [row],
    total: 102450,
    baseTotal: 120000,
    filteredVerifiedTotal: 81960,
    matchedIdsPreview: [row.id],
    serverSegmented: true,
    page: 1,
    pageSize: 25,
  });

  mount();
  await screen.findByRole("button", { name: row.displayName! });
  expect(screen.getByTestId("live-audience-count")).toHaveTextContent("102,450");
  expect(screen.getByText("Server VIP")).toBeVisible();

  // Save a server-backed segment
  fireEvent.change(screen.getByLabelText("Segment name"), {
    target: { value: "Saved Campaign" },
  });
  fireEvent.click(screen.getByRole("button", { name: "Save segment" }));
  await screen.findByRole("button", { name: "Saved Campaign" });
  expect(membersApi.saveSegment).toHaveBeenCalledWith(
    expect.objectContaining({ organizationId: "org", name: "Saved Campaign" }),
  );

  // Trigger 1-Click Targeting to /events
  fireEvent.click(screen.getByRole("button", { name: "Schedule event" }));
  const loc = screen.getByTestId("location").textContent ?? "";
  expect(loc).toContain('"path":"/events"');
  expect(loc).toContain('"count":102450');

  // Delete server-backed segment
  fireEvent.click(
    screen.getByRole("button", { name: "Delete segment Saved Campaign" }),
  );
  await waitFor(() => {
    expect(membersApi.deleteSegment).toHaveBeenCalledWith("org", "seg-srv-2");
  });
});
