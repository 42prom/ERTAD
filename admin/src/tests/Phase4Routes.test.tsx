import { describe, it, expect, vi, beforeEach } from "vitest";
import { render, screen, waitFor } from "@testing-library/react";
import { Outlet } from "react-router-dom";
import { authApi } from "../api/client";

vi.mock("../components/Layout", () => ({
  default: () => (
    <div data-testid="mock-layout">
      <Outlet />
    </div>
  ),
}));
vi.mock("../pages/Platform", () => ({
  default: () => <div data-testid="dest-platform">Platform</div>,
}));
vi.mock("../pages/Decisions", () => ({
  default: () => <div data-testid="dest-decisions">Decisions</div>,
}));
vi.mock("../pages/Channels", () => ({
  default: () => <div data-testid="dest-channels">Channels</div>,
}));
vi.mock("../pages/Inbox", () => ({
  default: () => <div data-testid="dest-inbox">Inbox</div>,
}));
vi.mock("../pages/Workspace", () => ({
  default: () => <div data-testid="dest-workspace">Workspace</div>,
}));

import App from "../App";

describe("Phase 4 legacy route cleanup & redirects", () => {
  beforeEach(() => {
    vi.restoreAllMocks();
    sessionStorage.clear();
    vi.spyOn(authApi, "me").mockResolvedValue({
      csrfToken: "csrf-test",
      user: {
        id: "user-1",
        email: "op@ertad.local",
        role: "superadmin",
      },
    } as never);
  });

  const cases: Array<{ from: string; expectedPath: string; testId: string }> = [
    { from: "/settings/security", expectedPath: "/platform", testId: "dest-platform" },
    { from: "/drafts", expectedPath: "/decisions?view=draft", testId: "dest-decisions" },
    { from: "/messages", expectedPath: "/channels", testId: "dest-channels" },
    { from: "/tickets", expectedPath: "/inbox", testId: "dest-inbox" },
    { from: "/logs", expectedPath: "/platform", testId: "dest-platform" },
  ];

  for (const c of cases) {
    it(`redirects retired route ${c.from} cleanly to ${c.expectedPath}`, async () => {
      window.history.pushState({}, "", c.from);
      render(<App />);
      await waitFor(() => {
        expect(screen.getByTestId(c.testId)).toBeInTheDocument();
      });
      expect(window.location.pathname + window.location.search).toBe(c.expectedPath);
    });
  }
});
