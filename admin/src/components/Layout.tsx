import { isAxiosError } from "axios";
import { FormEvent, useCallback, useEffect, useRef, useState } from "react";
import {
  Outlet,
  Link,
  Navigate,
  useLocation,
  useNavigate,
} from "react-router-dom";
import {
  LayoutDashboard,
  Users,
  ListTodo,
  Award,
  ChevronRight,
  LogOut,
  Menu,
  X,
  Bell,
  Vote,
  MessageSquare,
  Newspaper,
  Shield,
  Search,
} from "lucide-react";
import { clsx } from "clsx";
import {
  ADMIN_STEP_UP_EVENT,
  ADMIN_STEP_UP_GRANTED_EVENT,
  authApi,
  type AdminStepUpEventDetail,
} from "../api/client";
import type { AdminUser } from "../types";
import { useConsolePreferences } from "./useConsolePreferences";
import ConsolePreferences from "./ConsolePreferences";
import CommandPalette, { type CommandPaletteNavItem } from "./CommandPalette";
import { type ReviewContext } from "../api/reviews";
import { type UnitContext } from "../api/units";
import { type DecisionContext } from "../api/decisions";
import { type WorkContext } from "../api/work";
import { inboxApi, type InboxSummary } from "../api/inbox";
import { platformHubs, platformSections, platformPath } from "./platformSections";
import { type ConsoleLayoutContext } from "./ConsoleSectionTabs";
import { type PlatformAccess } from "../api/platform";
import { workspaceApi, type WorkspaceSummary } from "../api/workspace";
import { useRealtimeStream, type RealtimeSignal } from "../api/realtime";

function samePlatformAccess(
  a: PlatformAccess | null | undefined,
  b: PlatformAccess | null | undefined,
): boolean {
  if (!a || !b) return false;
  return (
    a.technicalAccount === b.technicalAccount &&
    a.validUntil === b.validUntil &&
    a.permissions.join("\0") === b.permissions.join("\0")
  );
}

export default function Layout({ onLogout }: { onLogout?: () => void }) {
  const location = useLocation();
  const navigate = useNavigate();
  const { language, theme, setLanguage, setTheme } = useConsolePreferences();
  const [paletteOpen, setPaletteOpen] = useState(false);
  const [navigation, setNavigation] = useState({
    pathname: location.pathname,
    open: false,
  });
  if (navigation.pathname !== location.pathname)
    setNavigation({ pathname: location.pathname, open: false });
  const navOpen = navigation.pathname === location.pathname && navigation.open;
  const setNavOpen = (open: boolean) =>
    setNavigation({ pathname: location.pathname, open });
  const [platformAccess, setPlatformAccess] = useState<PlatformAccess | null>(
    null,
  );
  const platformAccessRef = useRef<PlatformAccess | null>(null);
  useEffect(() => {
    platformAccessRef.current = platformAccess;
  }, [platformAccess]);
  const [reviewCount, setReviewCount] = useState<number | null>(null);
  const [inboxState, setInboxState] = useState<{
    access: PlatformAccess;
    summary: InboxSummary | null;
    error: boolean;
  } | null>(null);
  const inboxSummary = samePlatformAccess(inboxState?.access, platformAccess)
    ? inboxState?.summary
    : null;
  const inboxError =
    samePlatformAccess(inboxState?.access, platformAccess) &&
    !!inboxState?.error;

  const [reviewContexts, setReviewContexts] = useState<ReviewContext[] | null>(
    null,
  );
  const [reviewError, setReviewError] = useState(false);
  const [unitContexts, setUnitContexts] = useState<UnitContext[]>([]);
  const [invitationContexts, setInvitationContexts] = useState<
    { id: string; name: string }[]
  >([]);
  const [positionContexts, setPositionContexts] = useState<
    { id: string; name: string }[]
  >([]);
  const [workContexts, setWorkContexts] = useState<WorkContext[]>([]);
  const [collectiveContexts, setCollectiveContexts] = useState<WorkContext[]>(
    [],
  );
  const [channelContexts, setChannelContexts] = useState<
    { id: string; name: string }[]
  >([]);
  const [pointContexts, setPointContexts] = useState<WorkContext[]>([]);
  const [decisionContexts, setDecisionContexts] = useState<DecisionContext[]>(
    [],
  );
  const [memberContexts, setMemberContexts] = useState<
    { id: string; name: string }[]
  >([]);
  const [workspaceSummary, setWorkspaceSummary] =
    useState<WorkspaceSummary | null>(null);

  const bootstrapSequence = useRef(0);
  const mountedRef = useRef(true);
  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
    };
  }, []);

  const refreshBootstrap = useCallback(async () => {
    const current = ++bootstrapSequence.current;
    try {
      const data = await workspaceApi.bootstrap();
      if (!mountedRef.current || current !== bootstrapSequence.current) return;
      const technical = data.platformAccess;
      setPlatformAccess((prev) =>
        samePlatformAccess(prev, technical) ? prev : technical,
      );
      setUnitContexts(data.units);
      setMemberContexts(data.members);
      setPositionContexts(data.positions);
      setInvitationContexts(data.invitations);
      setDecisionContexts(data.decisions);
      setWorkContexts(data.work);
      setCollectiveContexts(data.collective);
      setPointContexts(data.points);
      setChannelContexts(data.channels);
      setReviewContexts(data.reviews);
      setReviewCount(data.reviewCount);
      setReviewError(false);
      setWorkspaceSummary(data.summary);
      if (!technical.technicalAccount) {
        setInboxState({ access: technical, summary: data.inbox, error: false });
      }
    } catch (err) {
      if (!mountedRef.current || current !== bootstrapSequence.current) return;
      const status = (err as { response?: { status?: number } })?.response?.status;
      if (platformAccessRef.current && (!status || status >= 500)) {
        setReviewError(true);
        return;
      }
      setPlatformAccess(null);
      setInvitationContexts([]);
      setUnitContexts([]);
      setMemberContexts([]);
      setPositionContexts([]);
      setDecisionContexts([]);
      setWorkContexts([]);
      setCollectiveContexts([]);
      setPointContexts([]);
      setChannelContexts([]);
      setReviewCount(null);
      setReviewContexts([]);
      setReviewError(true);
      setWorkspaceSummary(null);
    }
  }, []);

  useEffect(() => {
    let live = true;
    const initialTimer = window.setTimeout(() => {
      if (live) void refreshBootstrap();
    }, 0);
    const timer = window.setInterval(() => {
      void refreshBootstrap();
    }, 120_000);
    const onRefresh = () => void refreshBootstrap();
    window.addEventListener("focus", onRefresh);
    window.addEventListener("ertad-reviews-changed", onRefresh);
    return () => {
      live = false;
      window.clearTimeout(initialTimer);
      clearInterval(timer);
      window.removeEventListener("focus", onRefresh);
      window.removeEventListener("ertad-reviews-changed", onRefresh);
    };
  }, [refreshBootstrap]);

  useEffect(() => {
    if (!platformAccess || platformAccess.technicalAccount) return;
    let live = true;
    let sequence = 0;
    const updateInbox = async () => {
      const current = ++sequence;
      try {
        const summary = await inboxApi.summary();
        if (live && current === sequence) {
          setInboxState({ access: platformAccess, summary, error: false });
        }
      } catch {
        if (live && current === sequence) {
          setInboxState({ access: platformAccess, summary: null, error: true });
        }
      }
    };
    const events = ["ertad-work-changed", "ertad-inbox-changed"];
    for (const event of events) window.addEventListener(event, updateInbox);
    return () => {
      live = false;
      for (const event of events) window.removeEventListener(event, updateInbox);
    };
  }, [platformAccess]);

  const onRealtimeSignal = useCallback(
    (signal: RealtimeSignal) => {
      if (
        signal.topic === "workspace" ||
        signal.topic === "inbox" ||
        signal.topic === "review" ||
        signal.topic === "work" ||
        signal.topic === "event" ||
        signal.topic === "decision" ||
        signal.topic === "unit" ||
        signal.topic === "collective"
      ) {
        void refreshBootstrap();
      }
    },
    [refreshBootstrap],
  );
  useRealtimeStream(Boolean(platformAccess), onRealtimeSignal);

  useEffect(() => {
    const onKeyDown = (event: globalThis.KeyboardEvent) => {
      if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k") {
        event.preventDefault();
        setPaletteOpen((open) => !open);
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, []);

  const [stepUpRequest, setStepUpRequest] =
    useState<AdminStepUpEventDetail | null>(null);
  const [stepUpPassword, setStepUpPassword] = useState("");
  const [stepUpTotp, setStepUpTotp] = useState("");
  const [stepUpShowTotp, setStepUpShowTotp] = useState(false);
  const [stepUpError, setStepUpError] = useState("");
  const [stepUpLoading, setStepUpLoading] = useState(false);

  useEffect(() => {
    const handleStepUpRequired = (event: Event) => {
      const detail = (event as CustomEvent<AdminStepUpEventDetail>).detail;
      setStepUpError("");
      setStepUpPassword("");
      setStepUpTotp("");
      setStepUpShowTotp(false);
      setStepUpRequest(detail);
    };
    window.addEventListener(ADMIN_STEP_UP_EVENT, handleStepUpRequired);
    return () =>
      window.removeEventListener(ADMIN_STEP_UP_EVENT, handleStepUpRequired);
  }, []);

  const storedUser = sessionStorage.getItem("admin_user");
  let adminUser: AdminUser | null;
  try {
    adminUser = storedUser ? JSON.parse(storedUser) : null;
  } catch {
    adminUser = null;
  }

  const handleLogout = async () => {
    try {
      await authApi.logout();
    } finally {
      sessionStorage.removeItem("admin_csrf");
      sessionStorage.removeItem("admin_user");
      onLogout?.();
      navigate("/login", { replace: true });
    }
  };

  const submitStepUp = async (event: FormEvent) => {
    event.preventDefault();
    if (!stepUpRequest || !stepUpPassword) return;
    setStepUpLoading(true);
    setStepUpError("");
    try {
      const res = await authApi.stepUp(
        stepUpPassword,
        stepUpTotp.trim() || undefined,
      );
      window.dispatchEvent(
        new CustomEvent(ADMIN_STEP_UP_GRANTED_EVENT, {
          detail: { expiresAt: res.expiresAt },
        }),
      );
      const request = stepUpRequest;
      setStepUpRequest(null);
      setStepUpPassword("");
      setStepUpTotp("");
      setStepUpShowTotp(false);
      request.resolve();
    } catch (error: unknown) {
      const errCode = isAxiosError<{ error?: { code?: string; message?: string } }>(
        error,
      )
        ? error.response?.data?.error?.code
        : undefined;
      if (errCode === "MFA_REQUIRED" || errCode === "INVALID_MFA") {
        setStepUpShowTotp(true);
      }
      setStepUpError(
        (isAxiosError<{ error?: { message?: string } }>(error) &&
          error.response?.data?.error?.message) ||
          "Re-authentication failed",
      );
    } finally {
      setStepUpLoading(false);
    }
  };

  const cancelStepUp = useCallback(() => {
    stepUpRequest?.reject(
      new Error("Administrator cancelled re-authentication"),
    );
    setStepUpRequest(null);
    setStepUpPassword("");
    setStepUpTotp("");
    setStepUpShowTotp(false);
    setStepUpError("");
  }, [
    stepUpRequest,
    setStepUpRequest,
    setStepUpPassword,
    setStepUpTotp,
    setStepUpShowTotp,
    setStepUpError,
  ]);

  useEffect(() => {
    if (!stepUpRequest) return;
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        event.preventDefault();
        cancelStepUp();
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [stepUpRequest, cancelStepUp]);

  const getBreadcrumbs = () => {
    const paths = location.pathname.split("/").filter(Boolean);
    return paths.map((path, index) => ({
      label:
        (paths[0] === "platform" && index === 1
          ? platformSections.find((section) => section.key === path)?.[
              language === "ka" ? "ka" : "en"
            ]
          : undefined) ??
        (
          {
            dashboard: language === "ka" ? "სამუშაო სივრცე" : "Workspace",
            tasks: language === "ka" ? "დავალებები" : "Tasks",
            members: language === "ka" ? "წევრები" : "Members",
            invitations: language === "ka" ? "ვებმოწვევები" : "Web invitations",
            positions:
              language === "ka"
                ? "პოზიციები და უფლებები"
                : "Positions and permissions",
            account:
              language === "ka" ? "ანგარიშის უსაფრთხოება" : "Account security",
            platform:
              language === "ka" ? "სისტემის მართვა" : "System administration",
            events: language === "ka" ? "ღონისძიებები" : "Events",
            approvals: language === "ka" ? "დამტკიცებები" : "Approvals",
            contribution: language === "ka" ? "კონტრიბუცია" : "Contribution",
            reviews: language === "ka" ? "მოთხოვნები" : "Requests",
            inbox: language === "ka" ? "შემოსული მოთხოვნები" : "Inbox",
            feed: language === "ka" ? "სამოქალაქო ფიდი" : "Civic Feed",
            channels: language === "ka" ? "ჯგუფის არხები" : "Group channels",
            decisions: language === "ka" ? "კენჭისყრები" : "Polls",
            units:
              language === "ka" ? "ჯგუფები და რეგიონები" : "Groups and regions",
          } as Record<string, string>
        )[path] ??
        path.charAt(0).toUpperCase() + path.slice(1).replace("-", " "),
      path: `/${paths.slice(0, index + 1).join("/")}`,
    }));
  };

  const breadcrumbs = getBreadcrumbs();

  type NavGroupKey = "home" | "org" | "activity" | "comms" | "tech";

  const groupLabels: Record<NavGroupKey, string> = {
    home: language === "ka" ? "მთავარი" : "Overview",
    org: language === "ka" ? "ორგანიზაცია" : "Organization",
    activity: language === "ka" ? "აქტივობა" : "Operations",
    comms: language === "ka" ? "კომუნიკაცია" : "Communication",
    tech: language === "ka" ? "პლატფორმა" : "Platform",
  };

  const hasInboxTab =
    !platformAccess?.technicalAccount &&
    (!!inboxSummary?.contexts.length || inboxError);
  const requestsTarget = hasInboxTab
    ? "/inbox"
    : reviewCount !== null
      ? "/reviews"
      : "/approvals";
  const requestsBadge =
    (inboxSummary?.unread ?? 0) + (reviewCount ?? 0);

  const hubItems = platformAccess?.technicalAccount
    ? platformHubs
        .map((hub) => {
          const permittedSections = platformSections.filter(
            (s) =>
              s.hub === hub.key &&
              platformAccess.permissions.includes(s.permission),
          );
          if (!permittedSections.length) return null;
          return {
            path: platformPath(permittedSections[0].key),
            label: language === "ka" ? hub.ka : hub.en,
            icon: Shield,
            visible: true,
            group: "tech" as NavGroupKey,
            matchPaths: permittedSections.map((s) => platformPath(s.key)),
            badge: 0,
          };
        })
        .filter((item): item is NonNullable<typeof item> => item !== null)
    : [];

  type NavItem = {
    path: string;
    label: string;
    icon: typeof LayoutDashboard;
    visible: boolean;
    group: NavGroupKey;
    matchPaths?: string[];
    badge?: number;
  };

  const navItems: NavItem[] = (
    [
      {
        path: "/dashboard",
        label: language === "ka" ? "სამუშაო სივრცე" : "Workspace",
        icon: LayoutDashboard,
        visible: !platformAccess?.technicalAccount,
        group: "home" as NavGroupKey,
      },
      {
        path: memberContexts.length ? "/members" : "/invitations",
        label: language === "ka" ? "წევრები" : "Members",
        icon: Users,
        visible: !!memberContexts.length || invitationContexts.length > 0,
        group: "org" as NavGroupKey,
        matchPaths: ["/members", "/invitations"],
      },
      {
        path: unitContexts.length ? "/units" : "/positions",
        label: language === "ka" ? "ჯგუფები" : "Groups",
        icon: Users,
        visible: !!unitContexts.length || !!positionContexts.length,
        group: "org" as NavGroupKey,
        matchPaths: ["/units", "/positions"],
      },
      ...hubItems,
      {
        path: "/tasks",
        label: language === "ka" ? "დავალებები" : "Tasks & Events",
        icon: ListTodo,
        visible: !!workContexts.length,
        group: "activity" as NavGroupKey,
        matchPaths: ["/tasks", "/events"],
      },
      {
        path: "/decisions",
        label: language === "ka" ? "კენჭისყრები" : "Polls",
        icon: Vote,
        visible: !!decisionContexts.length,
        group: "activity" as NavGroupKey,
      },
      {
        path: "/contribution",
        label: language === "ka" ? "ქულები" : "Contribution",
        icon: Award,
        visible: !!pointContexts.length,
        group: "activity" as NavGroupKey,
      },
      {
        path: "/feed",
        label: language === "ka" ? "სამოქალაქო ფიდი" : "Civic Feed",
        icon: Newspaper,
        visible: !!channelContexts.length,
        group: "comms" as NavGroupKey,
      },
      {
        path: "/channels",
        label: language === "ka" ? "არხები" : "Channels",
        icon: MessageSquare,
        visible: !!channelContexts.length,
        group: "comms" as NavGroupKey,
      },
      {
        path: requestsTarget,
        label: language === "ka" ? "მოთხოვნები" : "Requests",
        icon: Bell,
        visible:
          hasInboxTab || reviewCount !== null || !!collectiveContexts.length,
        group: "comms" as NavGroupKey,
        matchPaths: ["/inbox", "/reviews", "/approvals"],
        badge: requestsBadge > 0 ? requestsBadge : 0,
      },
    ] satisfies NavItem[]
  ).filter((item) => item.visible);

  const navGroupOrder: NavGroupKey[] = platformAccess?.technicalAccount
    ? ["tech"]
    : ["home", "org", "activity", "comms"];
  const groupedNav = navGroupOrder
    .map((key) => ({
      key,
      title: groupLabels[key],
      items: navItems.filter((item) => item.group === key),
    }))
    .filter((g) => g.items.length > 0);

  const paletteItems: CommandPaletteNavItem[] = platformAccess?.technicalAccount
    ? platformSections
        .filter((s) => platformAccess.permissions.includes(s.permission))
        .map((s) => ({
          path: platformPath(s.key),
          label: language === "ka" ? s.ka : s.en,
          group: language === "ka" ? "პლატფორმა" : "Platform",
        }))
    : (() => {
        const modGroup = language === "ka" ? "მოდული" : "Module";
        const extra: CommandPaletteNavItem[] = [
          ...(workContexts.length > 0
            ? [
                {
                  path: "/events",
                  label: language === "ka" ? "ღონისძიებები" : "Events",
                  group: modGroup,
                },
              ]
            : []),
          ...(positionContexts.length > 0
            ? [
                {
                  path: "/positions",
                  label: language === "ka" ? "პოზიციები" : "Positions",
                  group: modGroup,
                },
              ]
            : []),
          ...(invitationContexts.length > 0
            ? [
                {
                  path: "/invitations",
                  label: language === "ka" ? "მოწვევები" : "Invitations",
                  group: modGroup,
                },
              ]
            : []),
          ...(reviewCount !== null
            ? [
                {
                  path: "/reviews",
                  label: language === "ka" ? "განხილვები" : "Reviews",
                  group: modGroup,
                },
              ]
            : []),
          ...(collectiveContexts.length > 0
            ? [
                {
                  path: "/approvals",
                  label: language === "ka" ? "დამტკიცებები" : "Approvals",
                  group: modGroup,
                },
              ]
            : []),
        ];
        const merged = [
          ...navItems.map((item) => ({
            path: item.path,
            label: item.label,
            group: modGroup,
          })),
          ...extra,
        ];
        const seen = new Set<string>();
        return merged.filter((item) => {
          if (seen.has(item.path)) return false;
          seen.add(item.path);
          return true;
        });
      })();

  const resolvedTheme: "light" | "dark" =
    theme === "dark"
      ? "dark"
      : theme === "light"
        ? "light"
        : typeof window !== "undefined" &&
            window.matchMedia?.("(prefers-color-scheme: dark)").matches
          ? "dark"
          : "light";

  return (
    <div
      className="ertad-console flex h-screen bg-[var(--background)] text-[var(--text)]"
      data-nav-open={navOpen}
    >
      {/* Sidebar */}
      <aside
        id="console-navigation"
        className="w-64 bg-[var(--surface)] border-r border-[var(--border)] flex flex-col"
      >
        <Link to="/dashboard" className="console-brand" aria-label="ERTAD">
          <img
            src="/ertad-icon.png"
            alt=""
            aria-hidden="true"
            className="console-brand-mark-img"
          />
          <span>
            <strong>ERTAD</strong>
            <small>
              {language === "ka" ? "მართვის პლატფორმა" : "Management console"}
            </small>
          </span>
        </Link>
        <nav
          className="console-nav"
          aria-label={language === "ka" ? "მთავარი მენიუ" : "Main navigation"}
        >
          {groupedNav.map((group) => (
            <div key={group.key} className="mb-3 last:mb-0">
              <p className="console-nav-caption">{group.title}</p>
              {group.items.map(({ path, label, icon: Icon, matchPaths, badge }) => {
                const isActive = matchPaths
                  ? matchPaths.includes(location.pathname)
                  : location.pathname === path;
                return (
                  <Link
                    key={path}
                    to={path}
                    className="console-nav-item"
                    aria-current={isActive ? "page" : undefined}
                  >
                    <Icon size={18} aria-hidden="true" />
                    <span>{label}</span>
                    {!!badge && (
                      <span className="console-count" aria-hidden="true">
                        {badge}
                      </span>
                    )}
                  </Link>
                );
              })}
            </div>
          ))}
        </nav>
        <div className="console-sidebar-tools">
          <ConsolePreferences />
          <span className="console-environment">
            {import.meta.env.DEV
              ? language === "ka"
                ? "სატესტო გარემო"
                : "Demo environment"
              : "ERTAD V1"}
          </span>
        </div>

        <div className="p-4 border-t border-[var(--border)]">
          <Link
            to="/account"
            className="inline-flex items-center min-h-11 text-sm text-[var(--primary)] underline"
          >
            {language === "ka" ? "ანგარიშის უსაფრთხოება" : "Account security"}
          </Link>
          <div className="console-account">
            <div className="flex items-center">
              <div className="w-8 h-8 bg-[var(--elevated)] border border-[var(--border)] rounded-full flex items-center justify-center">
                <span className="text-sm font-semibold text-[var(--primary)]">
                  {adminUser?.email?.[0]?.toUpperCase() || "A"}
                </span>
              </div>
              <div className="console-account-text">
                <p className="text-sm font-medium text-[var(--text)]">
                  {adminUser?.fullName ||
                    (language === "ka" ? "ადმინისტრატორი" : "Administrator")}
                </p>
                <p className="text-xs text-[var(--muted)]">
                  {adminUser?.email || ""}
                </p>
              </div>
            </div>
            <button
              onClick={handleLogout}
              className="p-2 text-[var(--muted)] hover:text-[var(--danger)] hover:bg-[var(--elevated)] rounded-lg transition-colors"
              title={language === "ka" ? "გასვლა" : "Logout"}
              aria-label={language === "ka" ? "გასვლა" : "Logout"}
            >
              <LogOut className="w-5 h-5" />
            </button>
          </div>
        </div>
      </aside>

      {/* Main Content */}
      <div className="flex-1 flex flex-col overflow-hidden">
        {/* Top Bar */}
        <header className="console-topbar bg-[var(--surface)] border-b border-[var(--border)]">
          <button
            type="button"
            className="console-menu"
            aria-controls="console-navigation"
            aria-expanded={navOpen}
            onClick={() => setNavOpen(!navOpen)}
          >
            {navOpen ? (
              <X size={20} aria-hidden="true" />
            ) : (
              <Menu size={20} aria-hidden="true" />
            )}
            <span className="sr-only">
              {language === "ka" ? "მენიუ" : "Menu"}
            </span>
          </button>
          <div className="console-breadcrumbs flex items-center text-sm text-[var(--muted)]">
            {breadcrumbs.map((crumb, index) => (
              <div key={crumb.path} className="flex items-center">
                {index > 0 && <ChevronRight className="w-4 h-4 mx-2" />}
                <Link
                  to={crumb.path}
                  className={clsx(
                    "hover:text-[var(--primary)]",
                    index === breadcrumbs.length - 1
                      ? "text-[var(--text)] font-medium"
                      : "text-[var(--muted)]",
                  )}
                >
                  {crumb.label}
                </Link>
              </div>
            ))}
          </div>
          {platformAccess && (
            <button
              type="button"
              className="console-command-trigger"
              onClick={() => setPaletteOpen(true)}
              aria-label={
                language === "ka"
                  ? "სწრაფი ნავიგაცია (Ctrl+K)"
                  : "Quick command palette (Ctrl+K)"
              }
            >
              <Search size={16} aria-hidden="true" />
              <span>{language === "ka" ? "ძიება" : "Search"}</span>
              <kbd aria-hidden="true">⌘K</kbd>
            </button>
          )}
          <button
            type="button"
            onClick={() => setLanguage(language === "ka" ? "en" : "ka")}
            aria-label={
              language === "ka"
                ? "ენის შეცვლა ინგლისურზე"
                : "Switch language to Georgian"
            }
            className="inline-flex min-h-9 items-center rounded-md border border-[var(--border)] bg-[var(--elevated)] px-2.5 text-xs font-semibold text-[var(--text)] hover:border-[var(--primary)]"
          >
            {language === "ka" ? "KA" : "EN"}
          </button>
          {!platformAccess?.technicalAccount &&
            (!!inboxSummary?.contexts.length || inboxError) && (
              <Link
                to="/inbox"
                className="console-inbox"
                aria-label={
                  language === "ka"
                    ? `შემოსული მოთხოვნები${inboxError ? " — განახლება საჭიროა" : ` — წაუკითხავი: ${inboxSummary?.unread ?? 0}`}`
                    : `Inbox${inboxError ? " — refresh required" : ` — unread: ${inboxSummary?.unread ?? 0}`}`
                }
              >
                <Bell size={19} aria-hidden="true" />
                {!!inboxSummary?.unread && (
                  <span aria-hidden="true">{inboxSummary.unread}</span>
                )}
              </Link>
            )}
        </header>

        {/* Page Content */}
        <main className="flex-1 overflow-auto">
          {location.pathname === "/account" ? (
            <Outlet />
          ) : !platformAccess ? (
            <div
              className="review-page"
              role={reviewError ? "alert" : "status"}
            >
              <p>
                {reviewError
                  ? language === "ka"
                    ? "წვდომა ვერ შემოწმდა. განაახლეთ გვერდი."
                    : "Could not check access. Refresh the page."
                  : language === "ka"
                    ? "წვდომა მოწმდება…"
                    : "Checking access…"}
              </p>
              {reviewError && (
                <p>
                  <Link className="subtle-link" to="/account">
                    {language === "ka"
                      ? "პირად ანგარიშზე და უსაფრთხოებაზე გადასვლა"
                      : "Open my account and security"}
                  </Link>
                </p>
              )}
            </div>
          ) : platformAccess.technicalAccount &&
            location.pathname !== "/platform" &&
            !location.pathname.startsWith("/platform/") ? (
            <Navigate to="/platform" replace />
          ) : !platformAccess.technicalAccount &&
            (location.pathname === "/platform" ||
              location.pathname.startsWith("/platform/")) ? (
            <Navigate to="/dashboard" replace />
          ) : (
            <Outlet
              context={
                {
                  platformAccess,
                  workContexts,
                  reviewContexts,
                  reviewCount,
                  reviewError,
                  unitContexts,
                  decisionContexts,
                  workspaceSummary,
                  inboxSummary: inboxSummary ?? null,
                  inboxError,
                  invitationContexts,
                  positionContexts,
                  collectiveContexts,
                  channelContexts,
                } satisfies ConsoleLayoutContext
              }
            />
          )}
        </main>
      </div>

      {paletteOpen && (
        <CommandPalette
          open={paletteOpen}
          onClose={() => setPaletteOpen(false)}
          language={language}
          items={paletteItems}
          urgent={workspaceSummary?.urgent ?? []}
          theme={resolvedTheme}
          onToggleTheme={() =>
            setTheme(resolvedTheme === "dark" ? "light" : "dark")
          }
          onToggleLanguage={() => setLanguage(language === "ka" ? "en" : "ka")}
        />
      )}

      {stepUpRequest && (
        <div
          className="fixed inset-0 z-50 flex items-center justify-center bg-slate-950/60 p-4"
          role="dialog"
          aria-modal="true"
          aria-labelledby="step-up-title"
        >
          <form
            onSubmit={submitStepUp}
            className="w-full max-w-md rounded-xl border border-[var(--border)] bg-[var(--surface)] p-6 text-[var(--text)] shadow-2xl"
          >
            <h2
              id="step-up-title"
              className="text-lg font-semibold text-[var(--text)]"
            >
              {language === "ka"
                ? "მოქმედების დადასტურება"
                : "Confirm sensitive operation"}
            </h2>
            <p className="mt-2 text-sm text-[var(--muted)]">
              {language === "ka"
                ? "ხელახლა შეიყვანე პაროლი. დადასტურება მოქმედებს ხუთი წუთით."
                : "Re-enter your password. Approval remains valid for five minutes."}
            </p>
            {stepUpError && (
              <div
                role="alert"
                className="mt-4 rounded-md border border-[var(--danger)] bg-[var(--elevated)] p-3 text-sm text-[var(--danger)]"
              >
                {stepUpError}
              </div>
            )}
            <label
              className="mt-5 block text-sm font-medium text-[var(--text)]"
              htmlFor="step-up-password"
            >
              {language === "ka" ? "პაროლი" : "Password"}
            </label>
            <input
              id="step-up-password"
              type="password"
              autoComplete="current-password"
              autoFocus
              required
              value={stepUpPassword}
              onChange={(event) => setStepUpPassword(event.target.value)}
              className="mt-1 block w-full rounded-md border border-[var(--border)] bg-[var(--elevated)] px-3 py-2 text-[var(--text)] shadow-sm"
            />
            <div className="mt-3">
              {!stepUpShowTotp ? (
                <button
                  type="button"
                  onClick={() => setStepUpShowTotp(true)}
                  className="text-xs text-[var(--primary)] underline"
                >
                  {language === "ka"
                    ? "მაქვს ორფაქტორიანი (TOTP) კოდი"
                    : "Enter 2FA (TOTP) code"}
                </button>
              ) : (
                <>
                  <label
                    className="block text-sm font-medium text-[var(--text)]"
                    htmlFor="step-up-totp"
                  >
                    {language === "ka" ? "TOTP კოდი" : "Authenticator (TOTP) code"}
                  </label>
                  <input
                    id="step-up-totp"
                    type="text"
                    autoComplete="one-time-code"
                    maxLength={16}
                    value={stepUpTotp}
                    onChange={(event) => setStepUpTotp(event.target.value)}
                    placeholder="123456"
                    className="mt-1 block w-full rounded-md border border-[var(--border)] bg-[var(--elevated)] px-3 py-2 text-[var(--text)] shadow-sm"
                  />
                </>
              )}
            </div>
            <div className="mt-6 flex justify-end gap-3">
              <button
                type="button"
                onClick={cancelStepUp}
                disabled={stepUpLoading}
                className="rounded-md border border-[var(--border)] bg-[var(--surface)] px-4 py-2 text-sm font-medium text-[var(--text)]"
              >
                {language === "ka" ? "გაუქმება" : "Cancel"}
              </button>
              <button
                type="submit"
                disabled={stepUpLoading || !stepUpPassword}
                className="rounded-md bg-primary-600 px-4 py-2 text-sm font-medium text-white disabled:opacity-50"
              >
                {stepUpLoading
                  ? language === "ka"
                    ? "მოწმდება…"
                    : "Verifying…"
                  : language === "ka"
                    ? "დადასტურება და გაგრძელება"
                    : "Confirm and continue"}
              </button>
            </div>
          </form>
        </div>
      )}
    </div>
  );
}
