import { describe, it, expect, vi, beforeEach, afterEach } from "vitest";
import { render, screen, waitFor, act } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import type { AxiosAdapter } from "axios";
import apiClient, {
  ADMIN_AUTH_EXPIRED_EVENT,
  ADMIN_STEP_UP_EVENT,
  ADMIN_STEP_UP_GRANTED_EVENT,
  authApi,
  type AdminStepUpEventDetail,
} from "../api/client";
import {
  ConsolePreferencesContext,
  type Language,
} from "../components/useConsolePreferences";
import Login from "../pages/Login";
import Layout from "../components/Layout";
import Platform from "../pages/Platform";
import { platformApi } from "../api/platform";

describe("Phase 1 Web Admin architecture & UX fixes", () => {
  const originalAdapter = apiClient.defaults.adapter;

  beforeEach(() => {
    vi.restoreAllMocks();
    sessionStorage.clear();
  });

  afterEach(() => {
    apiClient.defaults.adapter = originalAdapter;
    vi.useRealTimers();
  });

  it("never retries HTTP 429 rate-limited GET requests and dispatches auth-expired on 401", async () => {
    let attempts = 0;
    const adapter: AxiosAdapter = async (config) => {
      attempts += 1;
      const err = Object.assign(new Error("Rate limited"), {
        isAxiosError: true,
        config,
        response: {
          status: 429,
          statusText: "Too Many Requests",
          headers: {},
          config,
          data: { error: { code: "RATE_LIMITED" } },
        },
      });
      throw err;
    };
    apiClient.defaults.adapter = adapter;

    await expect(apiClient.get("/admin/workspace/bootstrap")).rejects.toBeDefined();
    expect(attempts).toBe(1);

    const expiredListener = vi.fn();
    window.addEventListener(ADMIN_AUTH_EXPIRED_EVENT, expiredListener);
    sessionStorage.setItem("admin_csrf", "csrf-1");
    sessionStorage.setItem("admin_user", '{"id":"u1"}');

    apiClient.defaults.adapter = async (config) => {
      const err = Object.assign(new Error("Unauthorized"), {
        isAxiosError: true,
        config,
        response: {
          status: 401,
          statusText: "Unauthorized",
          headers: {},
          config,
          data: { error: { code: "UNAUTHORIZED" } },
        },
      });
      throw err;
    };

    await expect(apiClient.get("/admin/workspace/bootstrap")).rejects.toBeDefined();
    expect(expiredListener).toHaveBeenCalledTimes(1);
    expect(sessionStorage.getItem("admin_csrf")).toBeNull();
    expect(sessionStorage.getItem("admin_user")).toBeNull();
    window.removeEventListener(ADMIN_AUTH_EXPIRED_EVENT, expiredListener);
  });

  it("renders a visible KA / EN language switcher on Login without dangling totp label", async () => {
    const user = userEvent.setup();
    const setLanguage = vi.fn<(v: Language) => void>();

    render(
      <ConsolePreferencesContext.Provider
        value={{
          language: "en",
          theme: "dark",
          setLanguage,
          setTheme: () => {},
        }}
      >
        <MemoryRouter>
          <Login onLogin={() => {}} />
        </MemoryRouter>
      </ConsolePreferencesContext.Provider>,
    );

    const toggle = screen.getByRole("button", { name: /ენის შეცვლა ქართულზე|Switch language/i });
    expect(toggle).toBeVisible();
    await user.click(toggle);
    expect(setLanguage).toHaveBeenCalledWith("ka");
    expect(screen.queryByLabelText(/Authenticator \(TOTP\)/i)).toBeNull();
  });

  it("renders top-bar KA/EN switcher in Layout and supports password + TOTP in central Step-Up modal", async () => {
    const user = userEvent.setup();
    const setLanguage = vi.fn<(v: Language) => void>();
    const onLogout = vi.fn();
    const grantedSpy = vi.fn();
    window.addEventListener(ADMIN_STEP_UP_GRANTED_EVENT, grantedSpy);

    vi.spyOn(platformApi, "access").mockResolvedValue({
      technicalAccount: false,
      permissions: [],
      validUntil: null,
    });
    const stepUpSpy = vi
      .spyOn(authApi, "stepUp")
      .mockResolvedValue({ expiresAt: "2099-01-01T00:05:00Z" });
    vi.spyOn(authApi, "logout").mockResolvedValue();

    render(
      <ConsolePreferencesContext.Provider
        value={{
          language: "en",
          theme: "dark",
          setLanguage,
          setTheme: () => {},
        }}
      >
        <MemoryRouter initialEntries={["/account"]}>
          <Routes>
            <Route path="/" element={<Layout onLogout={onLogout} />}>
              <Route path="account" element={<div>Account Body</div>} />
            </Route>
            <Route path="/login" element={<div>Login Page</div>} />
          </Routes>
        </MemoryRouter>
      </ConsolePreferencesContext.Provider>,
    );

    const langBtn = await screen.findByRole("button", {
      name: /Switch language to Georgian/i,
    });
    await user.click(langBtn);
    expect(setLanguage).toHaveBeenCalledWith("ka");

    const resolved = vi.fn();
    act(() => {
      const detail: AdminStepUpEventDetail = {
        resolve: resolved,
        reject: () => {},
      };
      window.dispatchEvent(new CustomEvent(ADMIN_STEP_UP_EVENT, { detail }));
    });

    expect(
      await screen.findByText(/Approval remains valid for five minutes/i),
    ).toBeVisible();
    await user.click(screen.getByRole("button", { name: /Enter 2FA \(TOTP\) code/i }));
    await user.type(screen.getByLabelText("Password"), "synthetic-pass");
    await user.type(screen.getByLabelText(/Authenticator \(TOTP\)/i), "654321");
    await user.click(screen.getByRole("button", { name: /Confirm and continue/i }));

    await waitFor(() =>
      expect(stepUpSpy).toHaveBeenCalledWith("synthetic-pass", "654321"),
    );
    expect(resolved).toHaveBeenCalledTimes(1);
    expect(grantedSpy).toHaveBeenCalledTimes(1);

    await user.click(screen.getByRole("button", { name: "Logout" }));
    await waitFor(() => expect(onLogout).toHaveBeenCalledTimes(1));
    window.removeEventListener(ADMIN_STEP_UP_GRANTED_EVENT, grantedSpy);
  });

  it("shows 5 min step-up state on Platform and clears active badge automatically on expiry", async () => {
    vi.spyOn(platformApi, "access").mockResolvedValue({
      technicalAccount: true,
      permissions: ["platform.read", "platform.integrations.propose"],
      validUntil: "2099-01-01T00:00:00Z",
    });
    vi.spyOn(platformApi, "overview").mockResolvedValue({
      checkedAt: "2026-12-03T00:00:00Z",
      validUntil: "2099-01-01T00:00:00Z",
      migrations: 94,
      ownActiveSessions: 1,
      dependencies: { postgres: "ready", redis: "ready", storage: "ready" },
      mode: "development",
      productionEnabled: false,
      webMfa: "release_gate",
      externalCheckpoint: "not_activated",
    });

    render(
      <ConsolePreferencesContext.Provider
        value={{
          language: "en",
          theme: "dark",
          setLanguage: () => {},
          setTheme: () => {},
        }}
      >
        <MemoryRouter initialEntries={["/platform"]}>
          <Routes>
            <Route path="/platform/:section?" element={<Platform />} />
          </Routes>
        </MemoryRouter>
      </ConsolePreferencesContext.Provider>,
    );

    expect(
      await screen.findByRole("button", { name: /Unlock session \(5 min\)/i }),
    ).toBeVisible();
    expect(screen.queryByText(/15 min/i)).toBeNull();

    vi.useFakeTimers();
    const soonIso = new Date(Date.now() + 2000).toISOString();
    act(() => {
      window.dispatchEvent(
        new CustomEvent(ADMIN_STEP_UP_GRANTED_EVENT, {
          detail: { expiresAt: soonIso },
        }),
      );
    });

    expect(screen.getByText(/Step-Up active \(5 min\)/i)).toBeVisible();
    act(() => {
      vi.advanceTimersByTime(2500);
    });
    expect(
      screen.getByRole("button", { name: /Unlock session \(5 min\)/i }),
    ).toBeVisible();
  });
});
