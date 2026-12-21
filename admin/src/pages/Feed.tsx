import { useCallback, useEffect, useRef, useState, type FormEvent } from "react";
import {
  CheckCircle2,
  Eye,
  Heart,
  ImagePlus,
  MessageSquare,
  Pin,
  PinOff,
  Send,
  ShieldAlert,
  Trash2,
  Vote,
  CheckSquare,
  X,
} from "lucide-react";
import { useLocation, useNavigate, useOutletContext } from "react-router-dom";
import type { ConsoleLayoutContext } from "../components/ConsoleSectionTabs";
import Card from "../components/ui/Card";
import Button from "../components/ui/Button";
import Input from "../components/ui/Input";
import Select from "../components/ui/Select";
import Textarea from "../components/ui/Textarea";
import { useConsolePreferences } from "../components/useConsolePreferences";
import TargetAudienceBanner from "../components/TargetAudienceBanner";
import type { TargetAudiencePayload } from "../components/memberAudience";
import { workspaceApi } from "../api/workspace";
import { REALTIME_EVENT, type RealtimeSignal } from "../api/realtime";
import {
  feedApi,
  type FeedAttachmentMeta,
  type FeedPost,
  type FeedReport,
  type FeedUnitOption,
} from "../api/feed";

const MAX_IMAGE_BYTES = 5 * 1024 * 1024;
const MAX_VIDEO_BYTES = 25 * 1024 * 1024;

function FeedAttachmentPreview({
  orgId,
  attachment,
  onZoom,
}: {
  orgId: string;
  attachment: FeedAttachmentMeta;
  onZoom: (src: string) => void;
}) {
  const [objectUrl, setObjectUrl] = useState<string | null>(null);
  const [mime, setMime] = useState(attachment.mediaType);

  useEffect(() => {
    let active = true;
    let created: string | null = null;
    if (!orgId || typeof feedApi.downloadAttachmentBlob !== "function") return;
    void feedApi
      .downloadAttachmentBlob(orgId, attachment.id)
      .then((blob) => {
        if (!active || !blob || !blob.size) return;
        const resolvedType =
          blob.type && blob.type !== "application/octet-stream"
            ? blob.type
            : attachment.mediaType;
        const typedBlob =
          blob.type === resolvedType ? blob : new Blob([blob], { type: resolvedType });
        created = URL.createObjectURL(typedBlob);
        setMime(resolvedType);
        setObjectUrl(created);
      })
      .catch(() => {});
    return () => {
      active = false;
      if (created) URL.revokeObjectURL(created);
    };
  }, [orgId, attachment.id, attachment.mediaType]);

  if (!objectUrl) return null;
  const isVideo = mime.startsWith("video/");
  if (isVideo) {
    return (
      <video
        controls
        preload="metadata"
        playsInline
        src={objectUrl}
        className="w-full max-h-[420px] rounded-xl bg-black border border-[var(--border)]"
      />
    );
  }
  const ratio =
    attachment.width && attachment.height && attachment.height > 0
      ? Math.min(1.78, Math.max(0.75, attachment.width / attachment.height))
      : undefined;
  return (
    <button
      type="button"
      onClick={() => onZoom(objectUrl)}
      className="block w-full overflow-hidden rounded-xl border border-[var(--border)] bg-[var(--elevated)] focus:outline-none focus:ring-2 focus:ring-primary-500"
      style={ratio ? { aspectRatio: String(ratio) } : undefined}
    >
      <img
        src={objectUrl}
        alt=""
        className="w-full h-full max-h-[420px] object-cover"
      />
    </button>
  );
}

const CATEGORY_LABELS: Record<FeedReport["category"], { ka: string; en: string }> = {
  spam: { ka: "სპამი", en: "Spam" },
  abuse: { ka: "შეურაცხყოფა", en: "Abuse" },
  privacy: { ka: "პირადი მონაცემები", en: "Privacy" },
  other: { ka: "სხვა", en: "Other" },
};

function createKey(): string {
  return typeof crypto !== "undefined" && typeof crypto.randomUUID === "function"
    ? crypto.randomUUID()
    : `${Date.now()}-0000-4000-8000-${Math.random().toString(16).slice(2, 14).padEnd(12, "0")}`;
}

export default function Feed() {
  const location = useLocation();
  const navigate = useNavigate();
  const layoutCtx = useOutletContext<ConsoleLayoutContext | null>() ?? null;
  const canCreatePoll = !layoutCtx || layoutCtx.decisionContexts.length > 0;
  const canCreateTask = !layoutCtx || layoutCtx.workContexts.length > 0;
  const { language } = useConsolePreferences();
  const langRef = useRef(language);
  useEffect(() => {
    langRef.current = language;
  }, [language]);
  const t = (ka: string, en: string) => (language === "ka" ? ka : en);

  const [targetAudience, setTargetAudience] =
    useState<TargetAudiencePayload | null>(
      () =>
        (location.state as { targetAudience?: TargetAudiencePayload } | null)
          ?.targetAudience ?? null,
    );

  const [orgs, setOrgs] = useState<{ id: string; name: string }[]>([]);
  const [orgId, setOrgId] = useState("");
  const [units, setUnits] = useState<FeedUnitOption[]>([]);
  const [posts, setPosts] = useState<FeedPost[]>([]);
  const [reports, setReports] = useState<FeedReport[]>([]);
  const [view, setView] = useState<"feed" | "reports">("feed");
  const [scopeFilter, setScopeFilter] = useState<"all" | "official" | "my_unit">("all");
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");

  // Composer state
  const [composerUnitId, setComposerUnitId] = useState(() => targetAudience?.unitId ?? "");
  const [audienceScope, setAudienceScope] = useState<"unit_only" | "unit_and_descendants">(
    "unit_and_descendants",
  );
  const [publicShareable, setPublicShareable] = useState(false);
  const [body, setBody] = useState("");
  const [tagsRaw, setTagsRaw] = useState("");
  const [photoFile, setPhotoFile] = useState<File | null>(null);
  const [zoomedSrc, setZoomedSrc] = useState<string | null>(null);
  const [confirmDeletePostId, setConfirmDeletePostId] = useState<string | null>(null);
  const [confirmRemoveReportId, setConfirmRemoveReportId] = useState<string | null>(null);

  const applyFeedSnapshot = useCallback(
    (
      unitRes: { items: FeedUnitOption[] },
      listRes: { items: { kind: string; payload: Record<string, unknown> }[] },
      reportRes: { items: FeedReport[] },
    ) => {
      setUnits(unitRes.items);
      const postable = unitRes.items.filter(
        (u) => u.canPostUnit || u.canPostDescendants,
      );
      if (postable.length > 0) {
        setComposerUnitId((prev) => {
          if (prev && postable.some((u) => u.id === prev)) return prev;
          const preferred =
            postable.find((u) => u.canPostDescendants) ?? postable[0];
          return preferred.id;
        });
      } else {
        setComposerUnitId("");
      }
      const postItems = listRes.items
        .filter((card) => card.kind === "post")
        .map((card) => card.payload as unknown as FeedPost);
      setPosts(postItems);
      setReports(reportRes.items);
      setError("");
    },
    [],
  );

  const fetchOrgFeedBundle = useCallback(
    async (selectedOrg: string) => {
      return Promise.all([
        feedApi.units(selectedOrg),
        feedApi.list({
          organizationId: selectedOrg,
          mode: "latest",
          scope: scopeFilter,
          page: 1,
          limit: 25,
        }),
        feedApi
          .reports(selectedOrg, 1)
          .catch(() => ({ items: [] as FeedReport[], total: 0, page: 1 })),
      ]);
    },
    [scopeFilter],
  );

  const loadFeedData = useCallback(
    async (selectedOrg: string) => {
      if (!selectedOrg) return;
      setLoading(true);
      setError("");
      try {
        const [unitRes, listRes, reportRes] = await fetchOrgFeedBundle(selectedOrg);
        applyFeedSnapshot(unitRes, listRes, reportRes);
      } catch {
        setError(
          langRef.current === "ka"
            ? "ფიდის ჩატვირთვა ვერ მოხერხდა."
            : "Failed to load Civic Feed.",
        );
      } finally {
        setLoading(false);
      }
    },
    [fetchOrgFeedBundle, applyFeedSnapshot],
  );

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      try {
        const boot = await workspaceApi.bootstrap();
        if (cancelled) return;
        const contexts =
          boot.channels.length > 0
            ? boot.channels
            : boot.units.map((u) => ({ id: u.id, name: u.name }));
        setOrgs(contexts);
        setError("");
        if (contexts.length > 0) {
          setOrgId((prev) =>
            contexts.some((c) => c.id === prev) ? prev : contexts[0].id,
          );
        } else {
          setLoading(false);
        }
      } catch {
        if (cancelled) return;
        setError(
          langRef.current === "ka"
            ? "ფიდის კონტექსტის ჩატვირთვა ვერ მოხერხდა."
            : "Failed to load feed context.",
        );
        setLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  useEffect(() => {
    if (!orgId) return;
    let cancelled = false;
    void (async () => {
      try {
        const [unitRes, listRes, reportRes] = await fetchOrgFeedBundle(orgId);
        if (cancelled) return;
        applyFeedSnapshot(unitRes, listRes, reportRes);
      } catch {
        if (cancelled) return;
        setError(
          langRef.current === "ka"
            ? "ფიდის ჩატვირთვა ვერ მოხერხდა."
            : "Failed to load Civic Feed.",
        );
      } finally {
        if (!cancelled) setLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [orgId, fetchOrgFeedBundle, applyFeedSnapshot]);

  useEffect(() => {
    const onSignal = (ev: Event) => {
      const detail = (ev as CustomEvent<RealtimeSignal>).detail;
      if (detail?.topic === "feed" && (!detail.organizationId || detail.organizationId === orgId)) {
        void loadFeedData(orgId);
      }
    };
    window.addEventListener(REALTIME_EVENT, onSignal);
    return () => window.removeEventListener(REALTIME_EVENT, onSignal);
  }, [orgId, loadFeedData]);

  const postableUnits = units.filter((u) => u.canPostUnit || u.canPostDescendants);
  const canModerate = units.some((u) => u.canModerate) || reports.length > 0;
  const activeView = canModerate ? view : "feed";
  const selectedUnit = postableUnits.find((u) => u.id === composerUnitId);
  const canBroadcastDescendants = Boolean(selectedUnit?.canPostDescendants);

  const parseTags = (raw: string): string[] => {
    const out: string[] = [];
    for (const token of raw
      .split(/[\s,]+/)
      .map((s) => s.trim().replace(/^#+/, "").toLowerCase())
      .filter((s) => s.length >= 2 && s.length <= 32)) {
      if (!out.includes(token) && out.length < 2) out.push(token);
    }
    return out;
  };

  const handlePublish = async (e: FormEvent) => {
    e.preventDefault();
    const trimmed = body.trim();
    if (!orgId || !composerUnitId || !trimmed || busy) return;
    setBusy(true);
    setError("");
    setNotice("");
    try {
      let attachmentId: string | undefined;
      if (photoFile) {
        const up = await feedApi.uploadAttachment(orgId, createKey(), photoFile);
        attachmentId = up.id;
      }
      const effectiveScope = canBroadcastDescendants ? audienceScope : "unit_only";
      await feedApi.createPost({
        organizationId: orgId,
        key: createKey(),
        unitId: composerUnitId,
        audienceScope: effectiveScope,
        postKind: effectiveScope === "unit_and_descendants" ? "official" : "member",
        body: trimmed,
        tags: parseTags(tagsRaw),
        attachmentId,
        publicShareable: effectiveScope === "unit_and_descendants" && publicShareable,
      });
      setBody("");
      setTagsRaw("");
      setPhotoFile(null);
      setNotice(t("პოსტი გამოქვეყნდა სამოქალაქო ფიდში.", "Post published to Civic Feed."));
      await loadFeedData(orgId);
    } catch {
      setError(t("პოსტის გამოქვეყნება ვერ მოხერხდა.", "Could not publish post."));
    } finally {
      setBusy(false);
    }
  };

  const handlePin = async (post: FeedPost) => {
    if (!orgId || busy) return;
    setBusy(true);
    setError("");
    try {
      await feedApi.pinPost({
        organizationId: orgId,
        id: post.id,
        key: createKey(),
        pinned: !post.isPinned,
      });
      setNotice(
        post.isPinned
          ? t("პინი მოიხსნა.", "Post unpinned.")
          : t("პოსტი დაიპინა ფიდის თავში.", "Post pinned to top of feed."),
      );
      await loadFeedData(orgId);
    } catch {
      setError(t("პინის განახლება ვერ მოხერხდა.", "Could not update pin state."));
    } finally {
      setBusy(false);
    }
  };

  const handleDelete = async (post: FeedPost) => {
    if (!orgId || busy) return;
    setConfirmDeletePostId(null);
    setBusy(true);
    setError("");
    try {
      await feedApi.deletePost({
        organizationId: orgId,
        id: post.id,
        key: createKey(),
      });
      setNotice(t("პოსტი წაიშალა.", "Post removed."));
      await loadFeedData(orgId);
    } catch {
      setError(t("პოსტის წაშლა ვერ მოხერხდა.", "Could not delete post."));
    } finally {
      setBusy(false);
    }
  };

  const handleResolveReport = async (report: FeedReport, outcome: "keep" | "remove") => {
    if (!orgId || busy) return;
    setConfirmRemoveReportId(null);
    setBusy(true);
    setError("");
    try {
      await feedApi.resolveReport({
        organizationId: orgId,
        reportId: report.id,
        key: createKey(),
        outcome,
      });
      setNotice(
        outcome === "remove"
          ? t("კონტენტი წაიშალა მოდერაციის შედეგად.", "Reported content removed.")
          : t("რეპორტი დაიხურა კონტენტის შენარჩუნებით.", "Report resolved without removal."),
      );
      await loadFeedData(orgId);
    } catch {
      setError(
        t(
          "მოდერაცია ვერ შესრულდა (საჭიროა დამოუკიდებელი მოდერატორი).",
          "Moderation failed (independent moderator required).",
        ),
      );
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold text-[var(--text)]">
            {t("სამოქალაქო ფიდი და მოდერაცია", "Civic Feed & Moderation")}
          </h1>
          <p className="mt-1 text-sm text-[var(--muted)]">
            {t(
              "ოფიციალური განცხადებები, დაპინული სიახლეები, კენჭისყრად გადაქცევა და რეპორტების მოდერაცია",
              "Official broadcasts, pinned updates, post-to-action promotion, and moderation queue",
            )}
          </p>
        </div>

        <div className="flex flex-wrap items-center gap-2">
          {orgs.length > 1 && (
            <Select
              aria-label={t("ორგანიზაცია", "Organization")}
              value={orgId}
              onChange={(e) => {
                const nextOrg = e.target.value;
                if (nextOrg === orgId) return;
                setPosts([]);
                setReports([]);
                setUnits([]);
                setComposerUnitId("");
                setBody("");
                setTagsRaw("");
                setPhotoFile(null);
                setZoomedSrc(null);
                setNotice("");
                setError("");
                setLoading(true);
                setOrgId(nextOrg);
              }}
              options={orgs.map((o) => ({ value: o.id, label: o.name }))}
            />
          )}
          {canModerate && (
            <>
              <Button
                type="button"
                size="sm"
                variant={activeView === "feed" ? "primary" : "secondary"}
                onClick={() => setView("feed")}
              >
                {t("ფიდი", "Feed")}
              </Button>
              <Button
                type="button"
                size="sm"
                variant={activeView === "reports" ? "primary" : "secondary"}
                onClick={() => setView("reports")}
              >
                <ShieldAlert size={14} aria-hidden="true" />
                {t("რეპორტები", "Reports")} ({reports.length})
              </Button>
            </>
          )}
        </div>
      </div>

      <TargetAudienceBanner
        audience={targetAudience}
        language={language}
        onDismiss={() => setTargetAudience(null)}
      />

      {error && (
        <div
          role="alert"
          className="rounded-xl border border-danger-500/40 bg-danger-500/10 px-4 py-3 text-sm text-danger-500"
        >
          {error}
        </div>
      )}
      {notice && (
        <div
          role="status"
          className="rounded-xl border border-success-500/40 bg-success-500/10 px-4 py-3 text-sm text-success-600 dark:text-success-400"
        >
          {notice}
        </div>
      )}

      {activeView === "feed" ? (
        <div className="grid grid-cols-1 gap-6 lg:grid-cols-12">
          {/* Official & Scoped Post Composer */}
          {postableUnits.length > 0 && (
            <Card className="p-5 lg:col-span-5 h-fit">
              <h2 className="text-base font-semibold text-[var(--text)] mb-4">
                {t("ახალი პოსტი / განცხადება", "Publish Feed Post")}
              </h2>
              <form onSubmit={handlePublish} className="space-y-4">
                <div>
                  <label className="block text-xs font-medium text-[var(--muted)] mb-1">
                    {t("ჯგუფი / ერთეული", "Target Unit")}
                  </label>
                  <Select
                    aria-label={t("ჯგუფი / ერთეული", "Target Unit")}
                    value={composerUnitId}
                    onChange={(e) => setComposerUnitId(e.target.value)}
                    options={postableUnits.map((u) => ({ value: u.id, label: u.name }))}
                  />
                </div>

              {canBroadcastDescendants && (
                <div className="space-y-2">
                  <label className="block text-xs font-medium text-[var(--muted)]">
                    {t("აუდიტორიის მასშტაბი", "Audience Scope")}
                  </label>
                  <Select
                    aria-label={t("აუდიტორიის მასშტაბი", "Audience Scope")}
                    value={audienceScope}
                    onChange={(e) =>
                      setAudienceScope(
                        e.target.value as "unit_only" | "unit_and_descendants",
                      )
                    }
                    options={[
                      {
                        value: "unit_and_descendants",
                        label: t("ოფიციალური · ერთეული და ქვეჯგუფები", "Official · Unit & descendants"),
                      },
                      {
                        value: "unit_only",
                        label: t("მხოლოდ არჩეული ჯგუფი", "Selected unit only"),
                      },
                    ]}
                  />

                  {audienceScope === "unit_and_descendants" && (
                    <label className="flex items-center gap-2 text-xs text-[var(--text)] pt-1 cursor-pointer">
                      <input
                        type="checkbox"
                        checked={publicShareable}
                        onChange={(e) => setPublicShareable(e.target.checked)}
                      />
                      {t(
                        "საჯაროდ გასაზიარებელი ოფიციალური განცხადება",
                        "Allow external sharing (public announcement)",
                      )}
                    </label>
                  )}
                </div>
              )}

              <div>
                <label className="block text-xs font-medium text-[var(--muted)] mb-1">
                  {t("ტექსტი", "Post text")}
                </label>
                <Textarea
                  aria-label={t("ტექსტი", "Post text")}
                  rows={5}
                  maxLength={2000}
                  value={body}
                  onChange={(e) => setBody(e.target.value)}
                  placeholder={t(
                    "დაწერეთ ოფიციალური განცხადება ან სამოქალაქო ინიციატივა...",
                    "Write an official announcement or civic update...",
                  )}
                />
              </div>

              <div>
                <label className="block text-xs font-medium text-[var(--muted)] mb-1">
                  {t("თეგები (მაქს. 2, მძიმით)", "Tags (max 2, comma-separated)")}
                </label>
                <Input
                  aria-label={t("თეგები", "Tags")}
                  value={tagsRaw}
                  onChange={(e) => setTagsRaw(e.target.value)}
                  placeholder="შეკრება, ინიციატივა"
                />
              </div>

              <div className="flex flex-wrap items-center justify-between gap-2 pt-1">
                <label className="inline-flex cursor-pointer items-center gap-2 rounded-lg border border-[var(--border)] bg-[var(--elevated)] px-3 py-2 text-xs font-medium text-[var(--text)] hover:bg-[var(--surface)]">
                  <ImagePlus size={14} aria-hidden="true" />
                  <span>
                    {photoFile
                      ? `${photoFile.name} (${(photoFile.size / (1024 * 1024)).toFixed(1)} MB)`
                      : t("ფოტო ან მოკლე ვიდეო", "Attach photo or short video")}
                  </span>
                  <input
                    type="file"
                    accept="image/png,image/jpeg,image/webp,video/mp4,video/webm"
                    className="sr-only"
                    onChange={(e) => {
                      const picked = e.target.files?.[0] ?? null;
                      if (!picked) {
                        setPhotoFile(null);
                        return;
                      }
                      const isVid = picked.type.startsWith("video/");
                      const maxAllowed = isVid ? MAX_VIDEO_BYTES : MAX_IMAGE_BYTES;
                      if (picked.size > maxAllowed) {
                        setError(
                          isVid
                            ? t("ვიდეოს ზომა არ უნდა აღემატებოდეს 25 MB-ს.", "Video must be 25 MB or smaller.")
                            : t("ფოტოს ზომა არ უნდა აღემატებოდეს 5 MB-ს.", "Image must be 5 MB or smaller."),
                        );
                        e.target.value = "";
                        return;
                      }
                      setError("");
                      setPhotoFile(picked);
                    }}
                  />
                </label>
                {photoFile && (
                  <button
                    type="button"
                    onClick={() => setPhotoFile(null)}
                    className="text-xs text-[var(--muted)] hover:text-[var(--text)] inline-flex items-center gap-1"
                  >
                    <X size={13} aria-hidden="true" />
                    {t("წაშლა", "Clear")}
                  </button>
                )}
              </div>

              <Button
                type="submit"
                variant="primary"
                className="w-full"
                disabled={busy || !body.trim() || !composerUnitId}
              >
                <Send size={15} aria-hidden="true" />
                {t("ფიდში გამოქვეყნება", "Publish to Feed")}
              </Button>
              </form>
            </Card>
          )}

          {/* Feed Stream & Action Promotion */}
          <div className={`space-y-4 ${postableUnits.length > 0 ? "lg:col-span-7" : "lg:col-span-12"}`}>
            <div className="flex flex-wrap items-center gap-2">
              {(
                [
                  ["all", t("ყველა პოსტი", "All posts")],
                  ["official", t("ოფიციალური", "Official")],
                  ["my_unit", t("ჩემი ერთეული", "My units")],
                ] as const
              ).map(([key, label]) => (
                <Button
                  key={key}
                  type="button"
                  size="sm"
                  variant={scopeFilter === key ? "primary" : "secondary"}
                  onClick={() => setScopeFilter(key)}
                >
                  {label}
                </Button>
              ))}
            </div>

            {loading ? (
              <Card className="p-8 text-center text-sm text-[var(--muted)]">
                {t("იტვირთება სამოქალაქო ფიდი...", "Loading Civic Feed...")}
              </Card>
            ) : posts.length === 0 ? (
              <Card className="p-8 text-center text-sm text-[var(--muted)]">
                {t("ამ ფილტრით პოსტები ჯერ არ არის.", "No posts in this scope yet.")}
              </Card>
            ) : (
              posts.map((post) => (
                <Card key={post.id} className="p-5 space-y-3">
                  <div className="flex flex-wrap items-start justify-between gap-2">
                    <div className="space-y-1">
                      <div className="flex flex-wrap items-center gap-2">
                        <span className="font-semibold text-sm text-[var(--text)]">
                          {post.author.label}
                        </span>
                        <span className="rounded-full bg-[var(--elevated)] px-2.5 py-0.5 text-xs text-[var(--muted)]">
                          {post.unitName}
                        </span>
                        {post.isPinned && (
                          <span className="inline-flex items-center gap-1 rounded-full bg-primary-600/15 px-2.5 py-0.5 text-xs font-medium text-primary-600">
                            <Pin size={12} aria-hidden="true" />
                            {t("დაპინული", "Pinned")}
                          </span>
                        )}
                        {post.isOfficial && (
                          <span className="inline-flex items-center gap-1 rounded-full bg-indigo-500/15 px-2.5 py-0.5 text-xs font-medium text-indigo-500">
                            {t("ოფიციალური", "Official")}
                          </span>
                        )}
                      </div>
                      <div className="text-xs text-[var(--muted)]">
                        {new Date(post.createdAt).toLocaleString()}
                        {post.editedAt ? ` · ${t("რედაქტირებულია", "Edited")}` : ""}
                      </div>
                    </div>

                    <div className="flex flex-wrap items-center gap-1.5">
                      {post.canManage && (
                        <Button
                          type="button"
                          size="sm"
                          variant="secondary"
                          disabled={busy}
                          onClick={() => handlePin(post)}
                        >
                          {post.isPinned ? (
                            <PinOff size={13} aria-hidden="true" />
                          ) : (
                            <Pin size={13} aria-hidden="true" />
                          )}
                          {post.isPinned ? t("მოხსნა", "Unpin") : t("დაპინვა", "Pin")}
                        </Button>
                      )}
                      {(post.mine || post.canModerate) &&
                        (confirmDeletePostId === post.id ? (
                          <>
                            <Button
                              type="button"
                              size="sm"
                              variant="danger"
                              disabled={busy}
                              onClick={() => handleDelete(post)}
                            >
                              {t("წაშლის დადასტურება", "Confirm delete")}
                            </Button>
                            <Button
                              type="button"
                              size="sm"
                              variant="ghost"
                              disabled={busy}
                              onClick={() => setConfirmDeletePostId(null)}
                            >
                              {t("გაუქმება", "Cancel")}
                            </Button>
                          </>
                        ) : (
                          <Button
                            type="button"
                            size="sm"
                            variant="ghost"
                            disabled={busy}
                            onClick={() => setConfirmDeletePostId(post.id)}
                          >
                            <Trash2 size={13} aria-hidden="true" />
                            {t("წაშლა", "Delete")}
                          </Button>
                        ))}
                    </div>
                  </div>

                  <p className="text-sm leading-relaxed text-[var(--text)] whitespace-pre-wrap">
                    {post.body}
                  </p>

                  {(() => {
                    const mediaList: FeedAttachmentMeta[] =
                      post.attachments && post.attachments.length > 0
                        ? post.attachments
                        : (post.attachmentIds ?? []).map((id) => ({
                            id,
                            mediaType: "image/png",
                          }));
                    if (mediaList.length === 0) return null;
                    return (
                      <div className="space-y-2">
                        {mediaList.map((att) => (
                          <FeedAttachmentPreview
                            key={att.id}
                            orgId={orgId}
                            attachment={att}
                            onZoom={setZoomedSrc}
                          />
                        ))}
                      </div>
                    );
                  })()}

                  {post.tags.length > 0 && (
                    <div className="flex flex-wrap gap-1.5">
                      {post.tags.map((tag) => (
                        <span
                          key={tag}
                          className="rounded-md bg-[var(--elevated)] px-2 py-0.5 text-xs text-[var(--muted)]"
                        >
                          #{tag}
                        </span>
                      ))}
                    </div>
                  )}

                  {post.quotedPost && (
                    <div className="rounded-lg border border-[var(--border)] bg-[var(--elevated)] p-3 text-xs space-y-1">
                      <div className="font-semibold text-primary-600">
                        {post.quotedPost.author.label} · {post.quotedPost.unitName}
                      </div>
                      <div className="text-[var(--muted)]">{post.quotedPost.body}</div>
                    </div>
                  )}

                  {/* K-anonymity safe engagement counters & promotion CTAs */}
                  <div className="flex flex-wrap items-center justify-between gap-3 border-t border-[var(--border)] pt-3">
                    <div className="flex flex-wrap items-center gap-4 text-xs text-[var(--muted)]">
                      <span className="inline-flex items-center gap-1">
                        <Heart size={13} aria-hidden="true" />
                        {post.reactionsCount}
                      </span>
                      <span className="inline-flex items-center gap-1">
                        <MessageSquare size={13} aria-hidden="true" />
                        {post.commentsCount}
                      </span>
                      <span className="inline-flex items-center gap-1">
                        <Eye size={13} aria-hidden="true" />
                        {post.viewsCount}
                      </span>
                      {post.isOfficial && (
                        <span className="inline-flex items-center gap-1 text-success-600 dark:text-success-400">
                          <CheckCircle2 size={13} aria-hidden="true" />
                          {t("გავეცანი:", "Ack:")} {post.acksCount}
                        </span>
                      )}
                    </div>

                    {post.canManage && (canCreatePoll || canCreateTask) && (
                      <div className="flex flex-wrap items-center gap-2">
                        {canCreatePoll && (
                          <Button
                            type="button"
                            size="sm"
                            variant="ghost"
                            onClick={() =>
                              navigate("/decisions?create=1", {
                                state: {
                                  targetAudience: {
                                    organizationId: orgId,
                                    unitId: post.unitId,
                                    unitName: post.unitName,
                                    count: Math.max(post.viewsCount, 2),
                                    memberIds: [],
                                    label: post.body.slice(0, 60),
                                  } satisfies TargetAudiencePayload,
                                },
                              })
                            }
                          >
                            <Vote size={13} aria-hidden="true" />
                            {t("კენჭისყრად", "To Poll")}
                          </Button>
                        )}
                        {canCreateTask && (
                          <Button
                            type="button"
                            size="sm"
                            variant="ghost"
                            onClick={() =>
                              navigate("/tasks", {
                                state: {
                                  targetAudience: {
                                    organizationId: orgId,
                                    unitId: post.unitId,
                                    unitName: post.unitName,
                                    count: Math.max(post.viewsCount, 2),
                                    memberIds: [],
                                    label: post.body.slice(0, 60),
                                  } satisfies TargetAudiencePayload,
                                },
                              })
                            }
                          >
                            <CheckSquare size={13} aria-hidden="true" />
                            {t("დავალებად", "To Task")}
                          </Button>
                        )}
                      </div>
                    )}
                  </div>
                </Card>
              ))
            )}
          </div>
        </div>
      ) : (
        <div className="space-y-4">
          {reports.length === 0 ? (
            <Card className="p-8 text-center text-sm text-[var(--muted)]">
              {t("განსახილველი რეპორტები არ არის.", "No pending moderation reports.")}
            </Card>
          ) : (
            reports.map((rep) => (
              <Card key={rep.id} className="p-5 flex flex-wrap items-center justify-between gap-4">
                <div className="space-y-1 max-w-2xl">
                  <div className="flex items-center gap-2">
                    <span className="rounded-full bg-warning-500/15 px-2.5 py-0.5 text-xs font-medium text-warning-600 dark:text-warning-400">
                      {t(
                        CATEGORY_LABELS[rep.category].ka,
                        CATEGORY_LABELS[rep.category].en,
                      )}
                    </span>
                    <span className="text-xs text-[var(--muted)]">
                      {new Date(rep.createdAt).toLocaleString()}
                    </span>
                  </div>
                  <p className="text-sm text-[var(--text)]">{rep.excerpt}</p>
                </div>
                <div className="flex items-center gap-2">
                  <Button
                    type="button"
                    size="sm"
                    variant="secondary"
                    disabled={busy}
                    onClick={() => handleResolveReport(rep, "keep")}
                  >
                    {t("დატოვება", "Keep")}
                  </Button>
                  {confirmRemoveReportId === rep.id ? (
                    <>
                      <Button
                        type="button"
                        size="sm"
                        variant="danger"
                        disabled={busy}
                        onClick={() => handleResolveReport(rep, "remove")}
                      >
                        {t("წაშლის დადასტურება", "Confirm remove")}
                      </Button>
                      <Button
                        type="button"
                        size="sm"
                        variant="ghost"
                        disabled={busy}
                        onClick={() => setConfirmRemoveReportId(null)}
                      >
                        {t("გაუქმება", "Cancel")}
                      </Button>
                    </>
                  ) : (
                    <Button
                      type="button"
                      size="sm"
                      variant="danger"
                      disabled={busy}
                      onClick={() => setConfirmRemoveReportId(rep.id)}
                    >
                      {t("წაშლა", "Remove")}
                    </Button>
                  )}
                </div>
              </Card>
            ))
          )}
        </div>
      )}

      {zoomedSrc && (
        <div
          role="dialog"
          aria-modal="true"
          onClick={() => setZoomedSrc(null)}
          className="fixed inset-0 z-50 flex items-center justify-center bg-black/85 p-4"
        >
          <button
            type="button"
            onClick={() => setZoomedSrc(null)}
            aria-label={t("დახურვა", "Close")}
            className="absolute top-4 right-4 rounded-full bg-white/15 p-2 text-white hover:bg-white/25"
          >
            <X size={20} />
          </button>
          <img
            src={zoomedSrc}
            alt=""
            onClick={(e) => e.stopPropagation()}
            className="max-h-[90vh] max-w-[92vw] rounded-xl object-contain"
          />
        </div>
      )}
    </div>
  );
}
