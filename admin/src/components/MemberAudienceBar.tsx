import { useMemo, useState } from "react";
import {
  Bookmark,
  CalendarDays,
  CheckSquare,
  Download,
  Filter,
  MessageSquare,
  Newspaper,
  Plus,
  SlidersHorizontal,
  Vote,
  X,
} from "lucide-react";
import type { DirectoryMember } from "../api/members";
import {
  DEFAULT_AUDIENCE_FACETS,
  GEORGIA_REGION_OPTIONS,
  regionLabel,
  type AudienceFacets,
  type MemberSortDir,
  type MemberSortField,
  type SavedMemberSegment,
  type SegmentMatchMode,
  type TargetAudiencePayload,
  type TriFilter,
} from "./memberAudience";
import Button from "./ui/Button";
import Input from "./ui/Input";
import Select from "./ui/Select";

interface MemberAudienceBarProps {
  language: "ka" | "en";
  organizationId: string;
  unitId?: string;
  unitName?: string;
  search: string;
  role: string;
  status: string;
  verification: "all" | "verified" | "unverified";
  totalCount: number;
  baseTotalCount?: number;
  filteredVerifiedCount?: number;
  matchedIdsPreview?: string[];
  serverSegmented?: boolean;
  filteredMembers: DirectoryMember[];
  facets: AudienceFacets;
  savedSegments: SavedMemberSegment[];
  onSaveSegment: (name: string) => Promise<void> | void;
  onDeleteSegment: (id: string) => Promise<void> | void;
  onFacetsChange: (next: AudienceFacets) => void;
  onApplySegment: (seg: SavedMemberSegment) => void;
  onTargetAction: (
    destination: "/decisions?create=1" | "/tasks" | "/events" | "/channels" | "/feed",
    payload: TargetAudiencePayload,
  ) => void;
  onExportCsv: () => void;
  exporting?: boolean;
  canLaunchDecision?: boolean;
  canAssignTask?: boolean;
  canScheduleEvent?: boolean;
  canMessage?: boolean;
  canPostFeed?: boolean;
}

function fmtCount(n: number): string {
  return n >= 1000 ? n.toLocaleString("en-US") : String(n);
}

export default function MemberAudienceBar({
  language,
  organizationId,
  unitId,
  unitName,
  verification,
  totalCount,
  baseTotalCount,
  filteredVerifiedCount,
  matchedIdsPreview,
  serverSegmented = false,
  filteredMembers,
  facets,
  savedSegments,
  onSaveSegment,
  onDeleteSegment,
  onFacetsChange,
  onApplySegment,
  onTargetAction,
  onExportCsv,
  exporting = false,
  canLaunchDecision = true,
  canAssignTask = true,
  canScheduleEvent = true,
  canMessage = true,
  canPostFeed = true,
}: MemberAudienceBarProps) {
  const t = (ka: string, en: string) => (language === "ka" ? ka : en);
  const [expanded, setExpanded] = useState(true);
  const [segmentName, setSegmentName] = useState("");
  const [savingSegment, setSavingSegment] = useState(false);

  const liveCount = serverSegmented ? totalCount : filteredMembers.length;
  const scopeTotal =
    serverSegmented && typeof baseTotalCount === "number"
      ? baseTotalCount
      : totalCount;

  const { verifiedCount, verifiedPct } = useMemo(() => {
    if (liveCount === 0) {
      return { verifiedCount: 0, verifiedPct: 0 };
    }
    const ver =
      serverSegmented && typeof filteredVerifiedCount === "number"
        ? filteredVerifiedCount
        : filteredMembers.filter(
            (m) => m.verificationStatus?.assuranceLevel === "biometric_verified",
          ).length;
    return {
      verifiedCount: ver,
      verifiedPct: Math.round((ver / liveCount) * 100),
    };
  }, [filteredMembers, filteredVerifiedCount, liveCount, serverSegmented]);

  const activeFacetPills = useMemo(() => {
    const tr = (ka: string, en: string) => (language === "ka" ? ka : en);
    const pills: Array<{ key: string; label: string; clear: () => void }> = [];
    if (facets.matchMode === "any") {
      pills.push({
        key: "mode",
        label: tr("ლოგიკა: OR", "Logic: OR"),
        clear: () => onFacetsChange({ ...facets, matchMode: "all" }),
      });
    }
    if (facets.regionCode) {
      pills.push({
        key: "region",
        label: `${tr("რეგიონი", "Region")}: ${regionLabel(facets.regionCode, language)}`,
        clear: () => onFacetsChange({ ...facets, regionCode: "" }),
      });
    }
    if (facets.sodCsca !== "all") {
      pills.push({
        key: "sod",
        label: `SOD/CSCA: ${facets.sodCsca}`,
        clear: () => onFacetsChange({ ...facets, sodCsca: "all" }),
      });
    }
    if (facets.hasDevice !== "all") {
      pills.push({
        key: "dev",
        label: `${tr("მოწყობილობა", "Device")}: ${facets.hasDevice}`,
        clear: () => onFacetsChange({ ...facets, hasDevice: "all" }),
      });
    }
    if (facets.hasGoogle !== "all") {
      pills.push({
        key: "google",
        label: `Google: ${facets.hasGoogle}`,
        clear: () => onFacetsChange({ ...facets, hasGoogle: "all" }),
      });
    }
    if (facets.hasWebAccount !== "all") {
      pills.push({
        key: "web",
        label: `${tr("ვებ-ანგარიში", "Web")}: ${facets.hasWebAccount}`,
        clear: () => onFacetsChange({ ...facets, hasWebAccount: "all" }),
      });
    }
    if (facets.hasPhone !== "all") {
      pills.push({
        key: "phone",
        label: `${tr("ტელეფონი", "Phone")}: ${facets.hasPhone}`,
        clear: () => onFacetsChange({ ...facets, hasPhone: "all" }),
      });
    }
    if (facets.minPoints.trim()) {
      pills.push({
        key: "minPts",
        label: `${tr("მინ. ქულა", "Min pts")}: ${facets.minPoints}`,
        clear: () => onFacetsChange({ ...facets, minPoints: "" }),
      });
    }
    if (facets.maxPoints.trim()) {
      pills.push({
        key: "maxPts",
        label: `${tr("მაქს. ქულა", "Max pts")}: ${facets.maxPoints}`,
        clear: () => onFacetsChange({ ...facets, maxPoints: "" }),
      });
    }
    if (facets.minVerifiedTasks.trim()) {
      pills.push({
        key: "minTasks",
        label: `${tr("მინ. დავალება", "Min tasks")}: ${facets.minVerifiedTasks}`,
        clear: () => onFacetsChange({ ...facets, minVerifiedTasks: "" }),
      });
    }
    if (facets.minVotes.trim()) {
      pills.push({
        key: "minVotes",
        label: `${tr("მინ. ხმა", "Min votes")}: ${facets.minVotes}`,
        clear: () => onFacetsChange({ ...facets, minVotes: "" }),
      });
    }
    if (facets.joinedAfter.trim()) {
      pills.push({
        key: "after",
        label: `${tr("წევრობა -დან", "Joined ≥")}: ${facets.joinedAfter}`,
        clear: () => onFacetsChange({ ...facets, joinedAfter: "" }),
      });
    }
    if (facets.joinedBefore.trim()) {
      pills.push({
        key: "before",
        label: `${tr("წევრობა -მდე", "Joined ≤")}: ${facets.joinedBefore}`,
        clear: () => onFacetsChange({ ...facets, joinedBefore: "" }),
      });
    }
    return pills;
  }, [facets, onFacetsChange, language]);

  const builtInPresets: SavedMemberSegment[] = [
    {
      id: "preset-verified-active",
      name: t("ვერიფიცირებული აქტიური", "Verified active"),
      search: "",
      role: "",
      status: "active",
      verification: "verified",
      unitId: unitId ?? "",
      unitName: unitName ?? "",
      facets: { ...DEFAULT_AUDIENCE_FACETS, sortBy: "points", sortDir: "desc" },
    },
    {
      id: "preset-unverified",
      name: t("არავერიფიცირებული", "Unverified"),
      search: "",
      role: "",
      status: "active",
      verification: "unverified",
      unitId: unitId ?? "",
      unitName: unitName ?? "",
      facets: DEFAULT_AUDIENCE_FACETS,
    },
    {
      id: "preset-top-points",
      name: t("ტოპ ქულები", "Top points"),
      search: "",
      role: "",
      status: "active",
      verification: "all",
      unitId: unitId ?? "",
      unitName: unitName ?? "",
      facets: { ...DEFAULT_AUDIENCE_FACETS, sortBy: "points", sortDir: "desc" },
    },
    {
      id: "preset-engaged",
      name: t("აქტიური მონაწილეები", "Engaged voters"),
      search: "",
      role: "",
      status: "active",
      verification: "all",
      unitId: unitId ?? "",
      unitName: unitName ?? "",
      facets: {
        ...DEFAULT_AUDIENCE_FACETS,
        matchMode: "any",
        minVerifiedTasks: "1",
        minVotes: "1",
        sortBy: "votes",
        sortDir: "desc",
      },
    },
  ];

  const handleSave = async () => {
    const clean = segmentName.trim();
    if (!clean || !organizationId || savingSegment) return;
    setSavingSegment(true);
    try {
      await onSaveSegment(clean);
      setSegmentName("");
    } finally {
      setSavingSegment(false);
    }
  };

  const buildPayload = (): TargetAudiencePayload => ({
    organizationId,
    unitId,
    unitName,
    count: liveCount,
    memberIds:
      serverSegmented && matchedIdsPreview && matchedIdsPreview.length > 0
        ? matchedIdsPreview
        : filteredMembers.map((m) => m.id),
    label: [
      unitName || t("სრული ფარგლები", "Full scope"),
      verification !== "all" ? verification : null,
      ...activeFacetPills.map((p) => p.label),
    ]
      .filter(Boolean)
      .join(" · "),
  });

  const triOptions = [
    { value: "all", label: t("ყველა", "All") },
    { value: "yes", label: t("კი", "Yes") },
    { value: "no", label: t("არა", "No") },
  ];

  const regionOptions = [
    { value: "", label: t("ყველა რეგიონი", "All regions") },
    ...GEORGIA_REGION_OPTIONS.map((r) => ({
      value: r.value,
      label: language === "ka" ? r.ka : r.en,
    })),
  ];

  return (
    <div className="mt-4 space-y-3 rounded-xl border border-[var(--border)] bg-[var(--elevated)] p-4">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div className="flex flex-wrap items-center gap-3">
          <div className="flex items-center gap-2 text-sm font-semibold text-[var(--text)]">
            <Filter size={16} aria-hidden="true" />
            <span>{t("აუდიტორიის სეგმენტი", "Live audience")}:</span>
            <span
              data-testid="live-audience-count"
              className="inline-flex items-center rounded-full bg-primary-600 px-2.5 py-0.5 text-xs font-bold text-white"
            >
              {fmtCount(liveCount)}
            </span>
            <span className="text-xs font-normal text-[var(--muted)]">
              {t(
                `სულ ${fmtCount(scopeTotal)}-დან (2+ წევრზე შეზღუდვის გარეშე)`,
                `of ${fmtCount(scopeTotal)} total (no minimum threshold)`,
              )}
            </span>
          </div>
          {liveCount > 0 && (
            <div className="flex items-center gap-2 text-xs text-[var(--muted)]">
              <div
                aria-hidden="true"
                className="h-2 w-20 overflow-hidden rounded-full bg-[var(--surface)] border border-[var(--border)]"
              >
                <div
                  className="h-full bg-emerald-500 transition-all"
                  style={{ width: `${verifiedPct}%` }}
                />
              </div>
              <span>
                {verifiedPct}% {t("ვერიფიცირებული", "verified")} (
                {fmtCount(verifiedCount)}/{fmtCount(liveCount)})
              </span>
            </div>
          )}
        </div>
        <Button
          type="button"
          size="sm"
          variant="ghost"
          onClick={() => setExpanded((v) => !v)}
        >
          <SlidersHorizontal size={14} aria-hidden="true" />
          {expanded
            ? t("სეგმენტაციის ჩაკეცვა", "Hide segmentation")
            : t("სეგმენტაცია და სორტირება", "Segmentation & sorting")}
        </Button>
      </div>

      {activeFacetPills.length > 0 && (
        <div className="flex flex-wrap items-center gap-1.5">
          {activeFacetPills.map((pill) => (
            <button
              key={pill.key}
              type="button"
              onClick={pill.clear}
              className="inline-flex items-center gap-1 rounded-full border border-[var(--border)] bg-[var(--surface)] px-2.5 py-0.5 text-xs text-[var(--text)] hover:border-primary-500"
            >
              <span>{pill.label}</span>
              <X size={12} aria-hidden="true" />
            </button>
          ))}
          <button
            type="button"
            onClick={() => onFacetsChange(DEFAULT_AUDIENCE_FACETS)}
            className="text-xs font-medium text-primary-600 hover:underline px-1.5"
          >
            {t("სეგმენტის გასუფთავება", "Clear segment facets")}
          </button>
        </div>
      )}

      <div className="flex flex-wrap items-center gap-2 border-t border-[var(--border)] pt-3">
        <span className="inline-flex items-center gap-1 text-xs font-semibold text-[var(--muted)]">
          <Bookmark size={13} aria-hidden="true" />
          {t("სეგმენტები:", "Segments:")}
        </span>
        {builtInPresets.map((preset) => (
          <Button
            key={preset.id}
            type="button"
            size="sm"
            variant="secondary"
            onClick={() => onApplySegment(preset)}
          >
            {preset.name}
          </Button>
        ))}
        {savedSegments.map((seg) => (
          <div
            key={seg.id}
            className="inline-flex items-center overflow-hidden rounded-lg border border-[var(--border)] bg-[var(--surface)]"
          >
            <button
              type="button"
              onClick={() => onApplySegment(seg)}
              className="px-2.5 py-1 text-xs font-medium text-[var(--text)] hover:bg-[var(--elevated)]"
            >
              {seg.name}
            </button>
            <button
              type="button"
              aria-label={`${t("სეგმენტის წაშლა", "Delete segment")} ${seg.name}`}
              onClick={() => void onDeleteSegment(seg.id)}
              className="px-1.5 py-1 text-[var(--muted)] hover:text-red-500 border-l border-[var(--border)]"
            >
              <X size={12} aria-hidden="true" />
            </button>
          </div>
        ))}
        <div className="flex items-end gap-1.5 ml-auto">
          <Input
            label={t("სეგმენტის სახელი", "Segment name")}
            value={segmentName}
            maxLength={80}
            placeholder={t("მაგ: თბილისი eID 10+", "e.g. Verified 10+ pts")}
            onChange={(e) => setSegmentName(e.target.value)}
          />
          <Button
            type="button"
            size="sm"
            variant="secondary"
            disabled={!segmentName.trim() || savingSegment}
            onClick={() => void handleSave()}
          >
            <Plus size={14} aria-hidden="true" />
            {t("შენახვა", "Save segment")}
          </Button>
        </div>
      </div>

      {expanded && (
        <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4 border-t border-[var(--border)] pt-3">
          <Select
            label={t("პირობების ლოგიკა", "Match logic")}
            value={facets.matchMode}
            onChange={(e) =>
              onFacetsChange({
                ...facets,
                matchMode: e.target.value as SegmentMatchMode,
              })
            }
            options={[
              {
                value: "all",
                label: t("ყველა პირობა (AND)", "Match ALL (AND)"),
              },
              {
                value: "any",
                label: t("ნებისმიერი პირობა (OR)", "Match ANY (OR)"),
              },
            ]}
          />
          <Select
            label={t("რეგიონი", "Region")}
            value={facets.regionCode}
            onChange={(e) =>
              onFacetsChange({ ...facets, regionCode: e.target.value })
            }
            options={regionOptions}
          />
          <Select
            label="SOD/CSCA"
            value={facets.sodCsca}
            onChange={(e) =>
              onFacetsChange({
                ...facets,
                sodCsca: e.target.value as TriFilter,
              })
            }
            options={triOptions}
          />
          <Select
            label={t("სანდო მოწყობილობა", "Trusted device")}
            value={facets.hasDevice}
            onChange={(e) =>
              onFacetsChange({
                ...facets,
                hasDevice: e.target.value as TriFilter,
              })
            }
            options={triOptions}
          />
          <Select
            label={t("მიბმული Google", "Linked Google")}
            value={facets.hasGoogle}
            onChange={(e) =>
              onFacetsChange({
                ...facets,
                hasGoogle: e.target.value as TriFilter,
              })
            }
            options={triOptions}
          />
          <Select
            label={t("ვებ-ანგარიში", "Web account")}
            value={facets.hasWebAccount}
            onChange={(e) =>
              onFacetsChange({
                ...facets,
                hasWebAccount: e.target.value as TriFilter,
              })
            }
            options={triOptions}
          />
          <Select
            label={t("ტელეფონი", "Phone")}
            value={facets.hasPhone}
            onChange={(e) =>
              onFacetsChange({
                ...facets,
                hasPhone: e.target.value as TriFilter,
              })
            }
            options={triOptions}
          />
          <Input
            label={t("მინ. ქულა", "Min points")}
            type="number"
            value={facets.minPoints}
            onChange={(e) =>
              onFacetsChange({ ...facets, minPoints: e.target.value })
            }
          />
          <Input
            label={t("მაქს. ქულა", "Max points")}
            type="number"
            value={facets.maxPoints}
            onChange={(e) =>
              onFacetsChange({ ...facets, maxPoints: e.target.value })
            }
          />
          <Input
            label={t("მინ. დავალება", "Min verified tasks")}
            type="number"
            min={0}
            value={facets.minVerifiedTasks}
            onChange={(e) =>
              onFacetsChange({ ...facets, minVerifiedTasks: e.target.value })
            }
          />
          <Input
            label={t("მინ. ხმა", "Min votes")}
            type="number"
            min={0}
            value={facets.minVotes}
            onChange={(e) =>
              onFacetsChange({ ...facets, minVotes: e.target.value })
            }
          />
          <Input
            label={t("წევრობა (-დან)", "Joined after")}
            type="date"
            value={facets.joinedAfter}
            onChange={(e) =>
              onFacetsChange({ ...facets, joinedAfter: e.target.value })
            }
          />
          <Input
            label={t("წევრობა (-მდე)", "Joined before")}
            type="date"
            value={facets.joinedBefore}
            onChange={(e) =>
              onFacetsChange({ ...facets, joinedBefore: e.target.value })
            }
          />
          <Select
            label={t("დახარისხება", "Sort by")}
            value={facets.sortBy}
            onChange={(e) =>
              onFacetsChange({
                ...facets,
                sortBy: e.target.value as MemberSortField,
              })
            }
            options={[
              { value: "name", label: t("სახელით", "Name") },
              { value: "points", label: t("ქულებით", "Points") },
              { value: "tasks", label: t("დავალებებით", "Verified tasks") },
              { value: "votes", label: t("ხმებით", "Votes") },
              { value: "verification", label: t("ვერიფიკაციით", "Verification") },
              { value: "devices", label: t("მოწყობილობებით", "Devices") },
              { value: "joined", label: t("წევრობის თარიღით", "Joined date") },
            ]}
          />
          <Select
            label={t("მიმართულება", "Sort order")}
            value={facets.sortDir}
            onChange={(e) =>
              onFacetsChange({
                ...facets,
                sortDir: e.target.value as MemberSortDir,
              })
            }
            options={[
              { value: "asc", label: t("ზრდადობით (A→Z / 0→9)", "Ascending") },
              { value: "desc", label: t("კლებადობით (Z→A / 9→0)", "Descending") },
            ]}
          />
        </div>
      )}

      <div className="flex flex-wrap items-center gap-2 border-t border-[var(--border)] pt-3">
        <span className="text-xs font-semibold text-[var(--muted)] mr-1">
          {t("სეგმენტზე მოქმედება:", "Target segment:")}
        </span>
        {canLaunchDecision && (
          <Button
            type="button"
            size="sm"
            variant="primary"
            disabled={liveCount === 0}
            onClick={() => onTargetAction("/decisions?create=1", buildPayload())}
          >
            <Vote size={14} aria-hidden="true" />
            {t("კენჭისყრის გაშვება", "Launch decision")}
          </Button>
        )}
        {canAssignTask && (
          <Button
            type="button"
            size="sm"
            variant="secondary"
            disabled={liveCount === 0}
            onClick={() => onTargetAction("/tasks", buildPayload())}
          >
            <CheckSquare size={14} aria-hidden="true" />
            {t("დავალების დანიშვნა", "Assign task")}
          </Button>
        )}
        {canScheduleEvent && (
          <Button
            type="button"
            size="sm"
            variant="secondary"
            disabled={liveCount === 0}
            onClick={() => onTargetAction("/events", buildPayload())}
          >
            <CalendarDays size={14} aria-hidden="true" />
            {t("ღონისძიების დაგეგმვა", "Schedule event")}
          </Button>
        )}
        {canMessage && (
          <Button
            type="button"
            size="sm"
            variant="secondary"
            disabled={liveCount === 0}
            onClick={() => onTargetAction("/channels", buildPayload())}
          >
            <MessageSquare size={14} aria-hidden="true" />
            {t("შეტყობინება / განცხადება", "Message segment")}
          </Button>
        )}
        {canPostFeed && (
          <Button
            type="button"
            size="sm"
            variant="secondary"
            disabled={liveCount === 0}
            onClick={() => onTargetAction("/feed", buildPayload())}
          >
            <Newspaper size={14} aria-hidden="true" />
            {t("ფიდში პოსტი", "Post to Feed")}
          </Button>
        )}
        <Button
          type="button"
          size="sm"
          variant="ghost"
          disabled={liveCount === 0 || exporting}
          onClick={onExportCsv}
        >
          <Download size={14} aria-hidden="true" />
          {exporting
            ? t("ექსპორტი...", "Exporting...")
            : t("სეგმენტის CSV", "Export segment CSV")}
        </Button>
      </div>
    </div>
  );
}
