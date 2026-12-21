import { Users, X } from "lucide-react";
import type { TargetAudiencePayload } from "./memberAudience";

interface TargetAudienceBannerProps {
  audience: TargetAudiencePayload | null;
  language: "ka" | "en";
  onDismiss: () => void;
}

export default function TargetAudienceBanner({
  audience,
  language,
  onDismiss,
}: TargetAudienceBannerProps) {
  if (!audience) return null;
  const ka = language === "ka";
  return (
    <div
      role="status"
      className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-primary-500/40 bg-[var(--elevated)] px-4 py-2.5 text-sm text-[var(--text)]"
    >
      <div className="flex flex-wrap items-center gap-2">
        <Users size={16} className="text-primary-600" aria-hidden="true" />
        <span className="font-semibold">
          {ka ? "შერჩეული აუდიტორია:" : "Target audience:"}
        </span>
        <span className="inline-flex items-center rounded-full bg-primary-600 px-2.5 py-0.5 text-xs font-bold text-white">
          {audience.count} {ka ? "წევრი" : audience.count === 1 ? "member" : "members"}
        </span>
        {audience.label && (
          <span className="text-xs text-[var(--muted)]">{audience.label}</span>
        )}
      </div>
      <button
        type="button"
        aria-label={ka ? "აუდიტორიის ბანერის დახურვა" : "Dismiss target audience"}
        onClick={onDismiss}
        className="rounded p-1 text-[var(--muted)] hover:bg-[var(--surface)] hover:text-[var(--text)]"
      >
        <X size={15} aria-hidden="true" />
      </button>
    </div>
  );
}
