export type PlatformHubKey = "system" | "access" | "network" | "integrations";

export const platformHubs: ReadonlyArray<{
  key: PlatformHubKey;
  ka: string;
  en: string;
}> = [
  { key: "system", ka: "სისტემა და აუდიტი", en: "System & Audit" },
  { key: "access", ka: "სესიები და წვდომა", en: "Sessions & Access" },
  { key: "network", ka: "ბიომეტრია და ქსელი", en: "Biometrics & Network" },
  {
    key: "integrations",
    ka: "ინტეგრაციები და ელფოსტა",
    en: "Integrations & Email",
  },
];

export const platformSections = [
  {
    key: "overview",
    hub: "system" as PlatformHubKey,
    permission: "platform.read",
    ka: "სისტემის მდგომარეობა",
    en: "System overview",
  },
  {
    key: "monitoring",
    hub: "system" as PlatformHubKey,
    permission: "platform.audit.read",
    ka: "უსაფრთხოების მონიტორინგი",
    en: "Security monitoring",
  },
  {
    key: "audit",
    hub: "system" as PlatformHubKey,
    permission: "platform.audit.read",
    ka: "ტექნიკური ჟურნალი",
    en: "Technical audit",
  },
  {
    key: "sessions",
    hub: "access" as PlatformHubKey,
    permission: "platform.sessions.read",
    ka: "ვებ-სესიები",
    en: "Web sessions",
  },
  {
    key: "accounts",
    hub: "access" as PlatformHubKey,
    permission: "platform.accounts.read",
    ka: "ვებ-ანგარიშების დაცვა",
    en: "Web account protection",
  },
  {
    key: "policy",
    hub: "access" as PlatformHubKey,
    permission: "platform.policy.read",
    ka: "სესიების პოლიტიკა",
    en: "Session policy",
  },
  {
    key: "limits",
    hub: "access" as PlatformHubKey,
    permission: "platform.limits.read",
    ka: "უსაფრთხოების ლიმიტები",
    en: "Security limits",
  },
  {
    key: "verification",
    hub: "network" as PlatformHubKey,
    permission: "platform.verification.read",
    ka: "ბიომეტრია და მოწყობილობები",
    en: "Biometrics & devices",
  },
  {
    key: "network",
    hub: "network" as PlatformHubKey,
    permission: "platform.network.read",
    ka: "ქსელის დაცვა",
    en: "Network protection",
  },
  {
    key: "integrations",
    hub: "integrations" as PlatformHubKey,
    permission: "platform.integrations.read",
    ka: "ინტეგრაციები",
    en: "Integrations",
  },
  {
    key: "providers",
    hub: "integrations" as PlatformHubKey,
    permission: "platform.providers.read",
    ka: "პროვაიდერების მართვა",
    en: "Provider settings",
  },
  {
    key: "email",
    hub: "integrations" as PlatformHubKey,
    permission: "platform.providers.read",
    ka: "ელფოსტის სერვისი",
    en: "Email service",
  },
] as const;

export type PlatformSection = (typeof platformSections)[number]["key"];
export const platformPath = (key: PlatformSection) =>
  key === "overview" ? "/platform" : `/platform/${key}`;
