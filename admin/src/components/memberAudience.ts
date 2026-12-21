import type { DirectoryMember, ServerSavedSegment } from "../api/members";

export type TriFilter = "all" | "yes" | "no";
export type SegmentMatchMode = "all" | "any";
export type MemberSortField =
  | "name"
  | "points"
  | "verification"
  | "devices"
  | "joined"
  | "tasks"
  | "votes";
export type MemberSortDir = "asc" | "desc";

export interface AudienceFacets {
  matchMode: SegmentMatchMode;
  sodCsca: TriFilter;
  hasDevice: TriFilter;
  hasGoogle: TriFilter;
  hasWebAccount: TriFilter;
  hasPhone: TriFilter;
  regionCode: string;
  minPoints: string;
  maxPoints: string;
  minVerifiedTasks: string;
  minVotes: string;
  joinedAfter: string;
  joinedBefore: string;
  sortBy: MemberSortField;
  sortDir: MemberSortDir;
}

export interface SavedMemberSegment {
  id: string;
  name: string;
  search: string;
  role: string;
  status: string;
  verification: "all" | "verified" | "unverified";
  unitId: string;
  unitName: string;
  facets: AudienceFacets;
  serverBacked?: boolean;
}

export interface TargetAudiencePayload {
  organizationId: string;
  unitId?: string;
  unitName?: string;
  count: number;
  memberIds: string[];
  label: string;
}

export const GEORGIA_REGION_OPTIONS: Array<{
  value: string;
  ka: string;
  en: string;
}> = [
  { value: "GE-TB", ka: "თბილისი", en: "Tbilisi" },
  { value: "GE-AJ", ka: "აჭარა", en: "Adjara" },
  { value: "GE-GU", ka: "გურია", en: "Guria" },
  { value: "GE-IM", ka: "იმერეთი", en: "Imereti" },
  { value: "GE-KA", ka: "კახეთი", en: "Kakheti" },
  { value: "GE-KK", ka: "ქვემო ქართლი", en: "Kvemo Kartli" },
  { value: "GE-MM", ka: "მცხეთა-მთიანეთი", en: "Mtskheta-Mtianeti" },
  {
    value: "GE-RL",
    ka: "რაჭა-ლეჩხუმი და ქვემო სვანეთი",
    en: "Racha-Lechkhumi & Kvemo Svaneti",
  },
  {
    value: "GE-SZ",
    ka: "სამეგრელო-ზემო სვანეთი",
    en: "Samegrelo-Zemo Svaneti",
  },
  { value: "GE-SJ", ka: "სამცხე-ჯავახეთი", en: "Samtskhe-Javakheti" },
  { value: "GE-SK", ka: "შიდა ქართლი", en: "Shida Kartli" },
  { value: "GE-AB", ka: "აფხაზეთი", en: "Abkhazia" },
];

export const DEFAULT_AUDIENCE_FACETS: AudienceFacets = {
  matchMode: "all",
  sodCsca: "all",
  hasDevice: "all",
  hasGoogle: "all",
  hasWebAccount: "all",
  hasPhone: "all",
  regionCode: "",
  minPoints: "",
  maxPoints: "",
  minVerifiedTasks: "",
  minVotes: "",
  joinedAfter: "",
  joinedBefore: "",
  sortBy: "name",
  sortDir: "asc",
};

export function regionLabel(code: string, language: "ka" | "en"): string {
  const match = GEORGIA_REGION_OPTIONS.find((r) => r.value === code);
  if (!match) return code;
  return language === "ka" ? match.ka : match.en;
}

function matchesTri(flag: boolean, filter: TriFilter): boolean {
  if (filter === "yes") return flag;
  if (filter === "no") return !flag;
  return true;
}

function parseNumericPoints(points: string | null): number | null {
  if (points === null || points.trim() === "") return null;
  const parsed = Number(points);
  return Number.isFinite(parsed) ? parsed : null;
}

function earliestJoinedMs(m: DirectoryMember): number {
  let minMs = Number.MAX_SAFE_INTEGER;
  for (const ms of m.memberships) {
    const t = Date.parse(ms.validFrom);
    if (Number.isFinite(t) && t < minMs) minMs = t;
  }
  return minMs === Number.MAX_SAFE_INTEGER ? 0 : minMs;
}

export function normalizeAudienceFacets(raw: unknown): AudienceFacets {
  const f = raw && typeof raw === "object" ? (raw as Partial<AudienceFacets>) : {};
  const validTri = (v: unknown): TriFilter =>
    v === "yes" || v === "no" ? v : "all";
  const validSort: MemberSortField[] = [
    "name",
    "points",
    "verification",
    "devices",
    "joined",
    "tasks",
    "votes",
  ];
  return {
    matchMode: f.matchMode === "any" ? "any" : "all",
    sodCsca: validTri(f.sodCsca),
    hasDevice: validTri(f.hasDevice),
    hasGoogle: validTri(f.hasGoogle),
    hasWebAccount: validTri(f.hasWebAccount),
    hasPhone: validTri(f.hasPhone),
    regionCode: typeof f.regionCode === "string" ? f.regionCode : "",
    minPoints: typeof f.minPoints === "string" ? f.minPoints : "",
    maxPoints: typeof f.maxPoints === "string" ? f.maxPoints : "",
    minVerifiedTasks:
      typeof f.minVerifiedTasks === "string" ? f.minVerifiedTasks : "",
    minVotes: typeof f.minVotes === "string" ? f.minVotes : "",
    joinedAfter: typeof f.joinedAfter === "string" ? f.joinedAfter : "",
    joinedBefore: typeof f.joinedBefore === "string" ? f.joinedBefore : "",
    sortBy: validSort.includes(f.sortBy as MemberSortField)
      ? (f.sortBy as MemberSortField)
      : "name",
    sortDir: f.sortDir === "desc" ? "desc" : "asc",
  };
}

export function normalizeSavedSegment(raw: unknown): SavedMemberSegment | null {
  if (!raw || typeof raw !== "object") return null;
  const s = raw as Partial<SavedMemberSegment>;
  if (typeof s.id !== "string" || typeof s.name !== "string" || !s.name.trim()) {
    return null;
  }
  return {
    id: s.id,
    name: s.name,
    search: typeof s.search === "string" ? s.search : "",
    role: typeof s.role === "string" ? s.role : "",
    status: typeof s.status === "string" ? s.status : "active",
    verification:
      s.verification === "verified" || s.verification === "unverified"
        ? s.verification
        : "all",
    unitId: typeof s.unitId === "string" ? s.unitId : "",
    unitName: typeof s.unitName === "string" ? s.unitName : "",
    facets: normalizeAudienceFacets(s.facets),
    serverBacked: Boolean(s.serverBacked),
  };
}

export function serverSegmentToSaved(row: ServerSavedSegment): SavedMemberSegment {
  const def = row.definition ?? {};
  return {
    id: row.id,
    name: row.name,
    search: typeof def.search === "string" ? def.search : "",
    role: typeof def.role === "string" ? def.role : "",
    status: typeof def.status === "string" ? def.status : "active",
    verification:
      def.verification === "verified" || def.verification === "unverified"
        ? def.verification
        : "all",
    unitId: typeof def.unitId === "string" ? def.unitId : "",
    unitName: typeof def.unitName === "string" ? def.unitName : "",
    facets: normalizeAudienceFacets(def.facets),
    serverBacked: true,
  };
}

export function applyAudienceFacets(
  items: DirectoryMember[],
  facets: AudienceFacets,
  verification: "all" | "verified" | "unverified" = "all",
): DirectoryMember[] {
  const minVal = facets.minPoints.trim() !== "" ? Number(facets.minPoints.trim()) : null;
  const maxVal = facets.maxPoints.trim() !== "" ? Number(facets.maxPoints.trim()) : null;
  const hasMin = minVal !== null && Number.isFinite(minVal);
  const hasMax = maxVal !== null && Number.isFinite(maxVal);

  const minTasksVal =
    facets.minVerifiedTasks.trim() !== ""
      ? Number(facets.minVerifiedTasks.trim())
      : null;
  const hasMinTasks = minTasksVal !== null && Number.isFinite(minTasksVal);

  const minVotesVal =
    facets.minVotes.trim() !== "" ? Number(facets.minVotes.trim()) : null;
  const hasMinVotes = minVotesVal !== null && Number.isFinite(minVotesVal);

  const joinedAfterMs = facets.joinedAfter.trim()
    ? Date.parse(`${facets.joinedAfter.trim()}T00:00:00Z`)
    : null;
  const hasJoinedAfter =
    joinedAfterMs !== null && Number.isFinite(joinedAfterMs);

  const joinedBeforeMs = facets.joinedBefore.trim()
    ? Date.parse(`${facets.joinedBefore.trim()}T23:59:59.999Z`)
    : null;
  const hasJoinedBefore =
    joinedBeforeMs !== null && Number.isFinite(joinedBeforeMs);

  const filtered = items.filter((m) => {
    const vs = m.verificationStatus;
    const checks: boolean[] = [];

    if (verification !== "all") {
      const isVer = vs?.assuranceLevel === "biometric_verified";
      checks.push(verification === "verified" ? isVer : !isVer);
    }
    if (facets.sodCsca !== "all") {
      checks.push(matchesTri(Boolean(vs?.sodCscaVerified), facets.sodCsca));
    }
    if (facets.hasDevice !== "all") {
      checks.push(
        matchesTri((vs?.activeDeviceCount ?? 0) > 0, facets.hasDevice),
      );
    }
    if (facets.hasGoogle !== "all") {
      checks.push(
        matchesTri((vs?.linkedGoogleCount ?? 0) > 0, facets.hasGoogle),
      );
    }
    if (facets.hasWebAccount !== "all") {
      checks.push(
        matchesTri(Boolean(vs?.hasWebAccount), facets.hasWebAccount),
      );
    }
    if (facets.hasPhone !== "all") {
      checks.push(matchesTri(Boolean(vs?.hasPhone), facets.hasPhone));
    }
    if (facets.regionCode) {
      checks.push((vs?.regionCode ?? "") === facets.regionCode);
    }
    if (hasMin) {
      const pts = parseNumericPoints(m.points);
      checks.push(pts !== null && pts >= minVal);
    }
    if (hasMax) {
      const pts = parseNumericPoints(m.points);
      checks.push(pts !== null && pts <= maxVal);
    }
    if (hasMinTasks) {
      checks.push((m.engagement?.verifiedTasksCount ?? 0) >= minTasksVal);
    }
    if (hasMinVotes) {
      checks.push((m.engagement?.votesCount ?? 0) >= minVotesVal);
    }
    if (hasJoinedAfter) {
      const j = earliestJoinedMs(m);
      checks.push(j > 0 && j >= joinedAfterMs);
    }
    if (hasJoinedBefore) {
      const j = earliestJoinedMs(m);
      checks.push(j > 0 && j <= joinedBeforeMs);
    }

    if (checks.length === 0) return true;
    return facets.matchMode === "any"
      ? checks.some(Boolean)
      : checks.every(Boolean);
  });

  const dir = facets.sortDir === "asc" ? 1 : -1;
  return [...filtered].sort((a, b) => {
    switch (facets.sortBy) {
      case "points": {
        const pa = parseNumericPoints(a.points) ?? -Infinity;
        const pb = parseNumericPoints(b.points) ?? -Infinity;
        if (pa !== pb) return (pa - pb) * dir;
        break;
      }
      case "verification": {
        const va =
          a.verificationStatus?.assuranceLevel === "biometric_verified" ? 1 : 0;
        const vb =
          b.verificationStatus?.assuranceLevel === "biometric_verified" ? 1 : 0;
        if (va !== vb) return (va - vb) * dir;
        break;
      }
      case "devices": {
        const da = a.verificationStatus?.activeDeviceCount ?? 0;
        const db = b.verificationStatus?.activeDeviceCount ?? 0;
        if (da !== db) return (da - db) * dir;
        break;
      }
      case "tasks": {
        const ta = a.engagement?.verifiedTasksCount ?? 0;
        const tb = b.engagement?.verifiedTasksCount ?? 0;
        if (ta !== tb) return (ta - tb) * dir;
        break;
      }
      case "votes": {
        const va = a.engagement?.votesCount ?? 0;
        const vb = b.engagement?.votesCount ?? 0;
        if (va !== vb) return (va - vb) * dir;
        break;
      }
      case "joined": {
        const ja = earliestJoinedMs(a);
        const jb = earliestJoinedMs(b);
        if (ja !== jb) return (ja - jb) * dir;
        break;
      }
      case "name":
      default:
        break;
    }
    const na = (a.displayName ?? a.id).toLowerCase();
    const nb = (b.displayName ?? b.id).toLowerCase();
    return na.localeCompare(nb) * dir;
  });
}

function storageKey(orgId: string): string {
  return `ertad_member_segments:${orgId}`;
}

export function loadSavedSegments(orgId: string): SavedMemberSegment[] {
  if (!orgId) return [];
  try {
    const raw = window.localStorage.getItem(storageKey(orgId));
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    return parsed
      .map(normalizeSavedSegment)
      .filter((x): x is SavedMemberSegment => x !== null);
  } catch {
    return [];
  }
}

export function persistSavedSegments(
  orgId: string,
  segments: SavedMemberSegment[],
): void {
  if (!orgId) return;
  try {
    window.localStorage.setItem(storageKey(orgId), JSON.stringify(segments));
  } catch {
    // Ignore quota or storage restriction in restricted environments
  }
}
