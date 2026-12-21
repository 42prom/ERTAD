import client from "./client";
export interface MemberUnit {
  id: string;
  name: string;
}
export interface MemberPage<T> {
  items: T[];
  total: number;
  page: number;
  pageSize: number;
}
export interface DirectoryMembership {
  canChange?: boolean;
  id: string;
  unitId: string;
  unitName: string;
  positionId: string;
  positionName: string;
  status: string;
  validFrom: string;
  validUntil: string | null;
}
export interface MemberVerificationBadge {
  assuranceLevel: string;
  sodCscaVerified: boolean;
  citizenshipCountry: string;
  verifiedAt: string | null;
  hasWebAccount: boolean;
  hasPhone?: boolean;
  regionCode?: string;
  documentCount: number;
  activeDeviceCount: number;
  linkedGoogleCount: number;
}
export interface MemberEngagementSummary {
  verifiedTasksCount: number;
  votesCount: number;
}
export interface DirectoryMember {
  id: string;
  displayName: string | null;
  memberships: DirectoryMembership[];
  points: string | null;
  verificationStatus?: MemberVerificationBadge | null;
  engagement?: MemberEngagementSummary | null;
}
export interface MemberListPage extends MemberPage<DirectoryMember> {
  baseTotal?: number;
  verifiedTotal?: number;
  unverifiedTotal?: number;
  filteredVerifiedTotal?: number;
  matchedIdsPreview?: string[];
  serverSegmented?: boolean;
}
export interface MemberExportResult {
  items: DirectoryMember[];
  total: number;
  truncated: boolean;
}
export interface ServerSavedSegment {
  id: string;
  name: string;
  definition: Record<string, unknown>;
  createdAt: string;
  updatedAt: string;
}
export interface MemberListFilterParams {
  organizationId: string;
  unitId?: string;
  search: string;
  role: string;
  status: string;
  verification?: "all" | "verified" | "unverified";
  matchMode?: "all" | "any";
  sodCsca?: "all" | "yes" | "no";
  hasDevice?: "all" | "yes" | "no";
  hasGoogle?: "all" | "yes" | "no";
  hasWebAccount?: "all" | "yes" | "no";
  hasPhone?: "all" | "yes" | "no";
  regionCode?: string;
  minPoints?: string;
  maxPoints?: string;
  minVerifiedTasks?: string;
  minVotes?: string;
  joinedAfter?: string;
  joinedBefore?: string;
  sortBy?: "name" | "points" | "verification" | "devices" | "joined" | "tasks" | "votes";
  sortDir?: "asc" | "desc";
  pageSize?: number;
}
export interface MemberVerificationDocument {
  id: string;
  documentKind: "eid_card" | "passport" | "other";
  documentFingerprint?: string;
  issuingCountry: string;
  sodCscaVerified: boolean;
  livenessScore?: number | null;
  faceMatchScore?: number | null;
  portraitDataUrl: string | null;
  selfieDataUrl?: string | null;
  documentNumber?: string | null;
  personalNumber?: string | null;
  legalName?: string | null;
  dateOfBirth?: string | null;
  createdAt: string;
}
export interface MemberVerificationLogEntry {
  id: string;
  sessionKind: "enrollment" | "reauth";
  status: string;
  sodCscaVerified: boolean;
  livenessScore?: number | null;
  faceMatchScore?: number | null;
  createdAt: string;
}
export interface MemberVerificationSummary {
  assuranceLevel: string;
  citizenshipCountry: string;
  sodCscaVerified: boolean;
  livenessScore?: number | null;
  faceMatchScore?: number | null;
  verifiedAt: string | null;
  portraitDataUrl: string | null;
  documentCount?: number;
  activeDeviceCount?: number;
  linkedGoogleCount?: number;
  identityDisclosureGranted?: boolean;
  documents?: MemberVerificationDocument[];
  verificationLog?: MemberVerificationLogEntry[];
}
export interface MemberLinkedGoogle {
  id: string;
  emailHint: string;
  isPrimary: boolean;
  linkedAt: string;
}
export interface MemberTrustedDevice {
  id: string;
  deviceId?: string;
  platform: string;
  appId: string;
  verdict: string;
  status: string;
  lastAttestedAt: string | null;
  createdAt: string;
}
export interface MemberActivityLogEntry {
  id: string;
  category: "verification" | "work" | "points" | "audit";
  action: string;
  status: string;
  summary: string;
  occurredAt: string;
}
export interface MemberProfile360 {
  anonCode: string;
  hasWebAccount: boolean;
  webEmail: string;
  hasPhone: boolean;
  phoneNumber?: string;
  phoneHint: string;
  phoneUpdatedAt: string | null;
  linkedGoogleAccounts: MemberLinkedGoogle[];
  devices: MemberTrustedDevice[];
  activityLog: MemberActivityLogEntry[];
}
export interface MemberDetail extends DirectoryMember {
  canPropose: boolean;
  pointsScopes: MemberUnit[];
  verification?: MemberVerificationSummary | null;
  profile360?: MemberProfile360 | null;
  work: MemberPage<{
    id: string;
    title: string;
    status: string;
    progress: number;
  }> & { verified: number };
}
function compactParams(params: Record<string, unknown>): Record<string, unknown> {
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(params)) {
    if (v === undefined || v === null || v === "") continue;
    out[k] = v;
  }
  return out;
}
const get = async <T>(path: string, params: object) =>
  (await client.get<T>("/admin/members/" + path, { params })).data;
export const membersApi = {
  contexts: () => get<MemberUnit[]>("contexts", {}),
  units: (organizationId: string, search: string, page: number) =>
    get<MemberPage<MemberUnit>>("units", { organizationId, search, page }),
  list: (params: MemberListFilterParams & { page: number }) =>
    get<MemberListPage>("list", compactParams(params as unknown as Record<string, unknown>)),
  exportSegment: (params: MemberListFilterParams) =>
    get<MemberExportResult>(
      "export",
      compactParams({
        organizationId: params.organizationId,
        unitId: params.unitId,
        search: params.search,
        role: params.role,
        status: params.status,
        verification: params.verification,
        matchMode: params.matchMode,
        sodCsca: params.sodCsca,
        hasDevice: params.hasDevice,
        hasGoogle: params.hasGoogle,
        hasWebAccount: params.hasWebAccount,
        hasPhone: params.hasPhone,
        regionCode: params.regionCode,
        minPoints: params.minPoints,
        maxPoints: params.maxPoints,
        minVerifiedTasks: params.minVerifiedTasks,
        minVotes: params.minVotes,
        joinedAfter: params.joinedAfter,
        joinedBefore: params.joinedBefore,
        sortBy: params.sortBy,
        sortDir: params.sortDir,
      }),
    ),
  detail: (
    organizationId: string,
    memberId: string,
    unitId: string | undefined,
    page: number,
  ) => get<MemberDetail>("detail", { organizationId, memberId, unitId, page }),
  listSegments: (organizationId: string) =>
    get<{ items: ServerSavedSegment[] }>("segments", { organizationId }),
  saveSegment: async (payload: {
    organizationId: string;
    name: string;
    definition: Record<string, unknown>;
    segmentId?: string;
  }) => (await client.post<ServerSavedSegment>("/admin/members/segments", payload)).data,
  deleteSegment: async (organizationId: string, segmentId: string) =>
    (
      await client.delete<{ deleted: boolean; id: string }>(
        `/admin/members/segments/${encodeURIComponent(segmentId)}`,
        { params: { organizationId } },
      )
    ).data,
};
