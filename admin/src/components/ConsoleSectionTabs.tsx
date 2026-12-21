import { Link, useLocation, useOutletContext } from "react-router-dom";
import type { InboxSummary } from "../api/inbox";
import type { PlatformAccess } from "../api/platform";
import type { ReviewContext } from "../api/reviews";
import type { UnitContext } from "../api/units";
import type { DecisionContext } from "../api/decisions";
import type { WorkContext } from "../api/work";
import type { WorkspaceSummary } from "../api/workspace";
import { useConsolePreferences } from "./useConsolePreferences";

export type ConsoleLayoutContext = {
  platformAccess: PlatformAccess | null;
  workContexts: WorkContext[];
  reviewContexts: ReviewContext[] | null;
  reviewCount: number | null;
  reviewError: boolean;
  unitContexts: UnitContext[];
  decisionContexts: DecisionContext[];
  workspaceSummary: WorkspaceSummary | null;
  inboxSummary: InboxSummary | null;
  inboxError: boolean;
  invitationContexts: { id: string; name: string }[];
  positionContexts: { id: string; name: string }[];
  collectiveContexts: WorkContext[];
  channelContexts: { id: string; name: string }[];
};

export type ConsoleTabItem = {
  to: string;
  label: string;
  badge?: number;
};

export function ConsoleSectionTabs({
  ariaLabel,
  items,
}: {
  ariaLabel: string;
  items: ConsoleTabItem[];
}) {
  const { pathname } = useLocation();
  if (items.length < 2) return null;
  return (
    <nav className="review-tabs mb-4" aria-label={ariaLabel}>
      {items.map((item) => (
        <Link
          key={item.to}
          to={item.to}
          aria-current={pathname === item.to ? "page" : undefined}
        >
          {item.label}
          {!!item.badge && (
            <span className="console-count ml-1.5" aria-hidden="true">
              {item.badge}
            </span>
          )}
        </Link>
      ))}
    </nav>
  );
}

export function MembersHubTabs() {
  const ctx = useOutletContext<ConsoleLayoutContext | null>();
  const { language } = useConsolePreferences();
  const t = (ka: string, en: string) => (language === "ka" ? ka : en);
  if (!ctx || !ctx.invitationContexts?.length) return null;
  return (
    <ConsoleSectionTabs
      ariaLabel={t("წევრები და მოწვევები", "Members and invitations")}
      items={[
        { to: "/members", label: t("წევრები", "Members") },
        { to: "/invitations", label: t("ვებმოწვევები", "Web invitations") },
      ]}
    />
  );
}

export function UnitsHubTabs() {
  const ctx = useOutletContext<ConsoleLayoutContext | null>();
  const { language } = useConsolePreferences();
  const t = (ka: string, en: string) => (language === "ka" ? ka : en);
  if (!ctx || !ctx.positionContexts?.length) return null;
  return (
    <ConsoleSectionTabs
      ariaLabel={t("ჯგუფები და პოზიციები", "Groups and positions")}
      items={[
        { to: "/units", label: t("ჯგუფები და რეგიონები", "Groups & regions") },
        { to: "/positions", label: t("პოზიციები და უფლებები", "Positions & permissions") },
      ]}
    />
  );
}

export function TasksHubTabs() {
  const ctx = useOutletContext<ConsoleLayoutContext | null>();
  const { language } = useConsolePreferences();
  const t = (ka: string, en: string) => (language === "ka" ? ka : en);
  if (!ctx || !ctx.workContexts?.length) return null;
  return (
    <ConsoleSectionTabs
      ariaLabel={t("დავალებები და ღონისძიებები", "Tasks and events")}
      items={[
        { to: "/tasks", label: t("დავალებები", "Tasks") },
        { to: "/events", label: t("ღონისძიებები", "Events") },
      ]}
    />
  );
}

export function RequestsHubTabs() {
  const ctx = useOutletContext<ConsoleLayoutContext | null>();
  const { language } = useConsolePreferences();
  const t = (ka: string, en: string) => (language === "ka" ? ka : en);
  if (!ctx) return null;
  const items: ConsoleTabItem[] = [];
  if (
    !ctx.platformAccess?.technicalAccount &&
    (!!ctx.inboxSummary?.contexts.length || ctx.inboxError)
  ) {
    items.push({
      to: "/inbox",
      label: t("შემოსული", "Inbox"),
      badge: ctx.inboxSummary?.unread || undefined,
    });
  }
  if (ctx.reviewCount !== null) {
    items.push({
      to: "/reviews",
      label: t("დანიშვნის განხილვა", "Appointments"),
      badge: ctx.reviewCount || undefined,
    });
  }
  if (ctx.collectiveContexts?.length) {
    items.push({
      to: "/approvals",
      label: t("დამტკიცებები", "Approvals"),
    });
  }
  return (
    <ConsoleSectionTabs
      ariaLabel={t("მოთხოვნების ცენტრი", "Requests center")}
      items={items}
    />
  );
}
